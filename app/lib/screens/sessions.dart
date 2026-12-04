import 'package:flutter/material.dart';

import '../pipeline.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'result.dart';

String dateLabel(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hh = d.hour.toString().padLeft(2, '0'), mm = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${m[d.month - 1]} ${d.year}, $hh:$mm';
}

/// "Week of 30 Nov 2026", Monday first.
String weekLabel(DateTime d) {
  final monday = DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));
  return 'Week of ${dateLabel(monday).split(',').first}';
}

class AnalysisRow extends StatelessWidget {
  const AnalysisRow(this.a, {super.key, required this.onTap, this.dateFirst = false});
  final Analysis a;
  final VoidCallback onTap;

  /// Lead with the date instead of the bowler (inside a bowler's own profile).
  final bool dateFirst;
  Widget _title() => Text(dateFirst ? dateLabel(a.createdAt) : (a.bowler.isEmpty ? 'No bowler, tap to assign' : a.bowler),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 14, color: !dateFirst && a.bowler.isEmpty ? C.ink500 : C.ink900));

  /// The date, plus a small mark only when the frames still need checking. The verdict next to it is the
  /// one status, so "Check" never sits beside "Clear" (UX check of 1.16).
  Widget _sub() => Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (!dateFirst) Text(dateLabel(a.createdAt), style: const TextStyle(fontSize: 12, color: C.ink500)),
        if (a.unconfirmed)
          const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.flag_outlined, size: 14, color: C.ochre),
            SizedBox(width: 3),
            Flexible(child: Text('Frames to check', style: TextStyle(fontSize: 12, color: C.ochre))),
          ]),
      ]);

  Widget _inline() => Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_title(), const SizedBox(height: 2), _sub()])),
        if (_syncIcon(a) case final icon?) ...[icon, const SizedBox(width: 8)],
        ExtensionTag(a),
        const SizedBox(width: 6),
        const Icon(Icons.chevron_right, color: C.ink300),
      ]);

  Widget _stacked() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(),
        const SizedBox(height: 2),
        Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _sub(),
          ExtensionTag(a, inline: true),
          ?_syncIcon(a),
        ]),
      ]);

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        container: true,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
            // At large text sizes the extension moves under the title instead of squeezing it (UX7).
            child: MediaQuery.textScalerOf(context).scale(14) > 19 ? _stacked() : _inline(),
          ),
        ),
      );
}

/// Small upload-state mark for a coach's delivery row; nothing for one that only lives on the phone.
Widget? _syncIcon(Analysis a) {
  final state = Store.syncOf(a);
  if (state == SyncState.local) return null;
  final (IconData icon, Color color, String tip) = switch (state) {
    SyncState.local => (Icons.smartphone_outlined, C.ink300, 'On this phone'),
    SyncState.queued => (Icons.cloud_upload_outlined, C.ink300, 'Waiting to upload'),
    SyncState.uploaded => (Icons.cloud_done_outlined, C.ink300, 'On the team server'),
    SyncState.failed => (Icons.cloud_off_outlined, C.ochre, 'Upload refused'),
  };
  return Tooltip(message: tip, child: Icon(icon, size: 16, color: color));
}

class SessionsScreen extends StatefulWidget {
  const SessionsScreen({super.key});
  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  Future<List<Analysis>> get all => Store.instance.cachedDeliveries();
  void _refresh() => Store.instance.deliveriesChanged();

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Store.instance,
      builder: (context, _) => FutureBuilder<List<Analysis>>(
        future: all,
        builder: (context, snap) {
          final items = snap.data ?? [];
          final store = Store.instance;
          final open = store.openSession;
          final loose = items.where((a) => store.session(a.sessionId) == null).toList();
          // Deliveries outside a session go in one "Other" group per week (UX remove list).
          final groups = <String, List<Analysis>>{};
          for (final a in loose) {
            groups.putIfAbsent(weekLabel(a.createdAt), () => []).add(a);
          }
          return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
            const Text('History', style: TS.title),
            const SizedBox(height: 4),
            Text('${items.length} deliver${items.length == 1 ? 'y' : 'ies'}, by net session', style: TS.caption),
            const SizedBox(height: 16),
            if (open != null)
              _OpenSessionCard(open, count: items.where((a) => a.sessionId == open.id).length, onTap: () => _open(SessionDetailScreen(session: open)))
            else
              OutlinedButton.icon(
                onPressed: () => startSessionSheet(context),
                icon: const Icon(Icons.add),
                label: const Text('Start a net session'),
              ),
            for (final s in store.sessions.where((s) => !s.open)) ...[
              const SizedBox(height: 20),
              Eyebrow(dateLabel(s.startedAt).split(',').first),
              const SizedBox(height: 6),
              const Divider(),
              _SessionRow(s, items.where((a) => a.sessionId == s.id).toList(), onTap: () => _open(SessionDetailScreen(session: s))),
            ],
            if (snap.connectionState != ConnectionState.done) const SkeletonRows(4),
            if (snap.connectionState == ConnectionState.done && items.isEmpty && store.sessions.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Text('Nothing saved yet.', style: TextStyle(color: C.ink500)),
              ),
            for (final g in groups.entries) ...[
              const SizedBox(height: 20),
              Eyebrow('Other · ${g.key}'),
              const SizedBox(height: 6),
              const Divider(),
              for (final a in g.value)
                AnalysisRow(a, onTap: () async {
                  await openAnalysis(context, a);
                  _refresh();
                }),
            ],
          ]);
        },
      ),
    );
  }
}

String sessionTitle(NetSession s) => s.location.isEmpty ? 'Net session' : s.location;

class _OpenSessionCard extends StatelessWidget {
  const _OpenSessionCard(this.s, {required this.count, required this.onTap});
  final NetSession s;
  final int count;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: C.ink900, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Eyebrow('Session in progress', color: C.leather100),
                const SizedBox(height: 4),
                Text(sessionTitle(s), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: C.paper50)),
                const SizedBox(height: 2),
                Text('Started ${dateLabel(s.startedAt).split(', ').last} · $count deliver${count == 1 ? 'y' : 'ies'}',
                    style: const TextStyle(fontSize: 12, color: C.leather100)),
              ]),
            ),
            TextButton(
              onPressed: () => Store.instance.endSession(s),
              style: TextButton.styleFrom(foregroundColor: C.paper50),
              child: const Text('End'),
            ),
          ]),
        ),
      );
}

class _SessionRow extends StatelessWidget {
  const _SessionRow(this.s, this.items, {required this.onTap});
  final NetSession s;
  final List<Analysis> items;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final bowlers = items.map((a) => a.bowler).where((b) => b.isNotEmpty).toSet();
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(sessionTitle(s), style: const TextStyle(fontSize: 14, color: C.ink900)),
              const SizedBox(height: 2),
              Text(bowlers.isEmpty ? 'No bowlers' : bowlers.join(', '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.ink500)),
            ]),
          ),
          Text('${items.length}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: C.ink900)),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right, color: C.ink300),
        ]),
      ),
    );
  }
}

/// Ask where the session is and which phone records it, then start it.
Future<void> startSessionSheet(BuildContext context) {
  final loc = TextEditingController();
  final cam = TextEditingController();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: C.paper50,
    builder: (c) => Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 16 + MediaQuery.of(c).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Start a net session', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: C.ink900)),
        const SizedBox(height: 4),
        const Text('Deliveries you record until you end it are grouped together.', style: TextStyle(fontSize: 13, color: C.ink500)),
        const SizedBox(height: 16),
        TextField(controller: loc, textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Ground or nets', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: cam,
            decoration: const InputDecoration(labelText: 'Phone used (optional)', hintText: 'e.g. Galaxy S22 Ultra, 240 fps', border: OutlineInputBorder())),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () async {
            await Store.instance.startSession(location: loc.text.trim(), camera: cam.text.trim());
            if (c.mounted) Navigator.pop(c);
          },
          child: const Text('Start session'),
        ),
      ]),
    ),
  );
}

/// One session: where, when, and its deliveries grouped by bowler.
class SessionDetailScreen extends StatefulWidget {
  const SessionDetailScreen({super.key, required this.session});
  final NetSession session;
  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  NetSession get s => widget.session;
  late Future<List<Analysis>> all = _load();
  Future<List<Analysis>> _load() async => (await Store.instance.deliveries()).where((a) => a.sessionId == s.id).toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(sessionTitle(s))),
      body: FutureBuilder<List<Analysis>>(
        future: all,
        builder: (context, snap) {
          final items = snap.data ?? [];
          final byBowler = <String, List<Analysis>>{};
          for (final a in items) {
            byBowler.putIfAbsent(a.bowler.isEmpty ? 'No bowler' : a.bowler, () => []).add(a);
          }
          final end = s.endedAt;
          return ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
            Eyebrow(s.open ? 'In progress' : 'Finished'),
            const SizedBox(height: 4),
            Text('${dateLabel(s.startedAt)}${end == null ? '' : ' to ${dateLabel(end).split(', ').last}'}',
                style: const TextStyle(color: C.ink700)),
            if (s.camera.isNotEmpty) Text(s.camera, style: const TextStyle(color: C.ink500, fontSize: 13)),
            const SizedBox(height: 16),
            StatRow([
              ('${items.length}', 'deliveries'),
              ('${byBowler.length}', byBowler.length == 1 ? 'bowler' : 'bowlers'),
              ('${items.where((a) => a.needsCheck).length}', 'to check'),
            ]),
            if (s.open) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () async {
                  await Store.instance.endSession(s);
                  setState(() {});
                },
                child: const Text('End session'),
              ),
            ],
            for (final g in byBowler.entries) ...[
              const SizedBox(height: 20),
              Eyebrow(g.key),
              const SizedBox(height: 6),
              const Divider(),
              for (final a in g.value)
                AnalysisRow(a, onTap: () async {
                  await openAnalysis(context, a);
                  setState(() => all = _load());
                }),
            ],
          ]);
        },
      ),
    );
  }
}
