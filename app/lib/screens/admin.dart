import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../pipeline.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import 'result.dart';
import 'sessions.dart';

/// Admin side: the project and data owner (UC5 dataset preparation, FR-M5-03 thresholds, coach accounts).
class AdminShell extends StatefulWidget {
  const AdminShell({super.key});
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int tab = 0;
  int version = 0;
  void go(int i) => setState(() {
        tab = i;
        version++;
      });

  @override
  Widget build(BuildContext context) {
    final pages = [
      AdminOverview(key: ValueKey('o$version'), go: go),
      ReviewQueueScreen(key: ValueKey('r$version')),
      const CoachesScreen(),
      ScreeningSettingsScreen(key: ValueKey('s$version')),
    ];
    return Scaffold(
      body: SafeArea(child: IndexedStack(index: tab, children: pages)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: go,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.space_dashboard_outlined), selectedIcon: Icon(Icons.space_dashboard), label: 'Overview'),
          NavigationDestination(icon: Icon(Icons.fact_check_outlined), selectedIcon: Icon(Icons.fact_check), label: 'Review'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Coaches'),
          NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'Settings'),
        ],
      ),
    );
  }
}

/// Counts, why deliveries get flagged, how the dataset bins fill up, and consent gaps.
class AdminOverview extends StatefulWidget {
  const AdminOverview({super.key, required this.go});
  final ValueChanged<int> go;
  @override
  State<AdminOverview> createState() => _AdminOverviewState();
}

class _AdminOverviewState extends State<AdminOverview> {
  late Future<List<Analysis>> all = Pipeline.instance.list();

  @override
  Widget build(BuildContext context) {
    final store = Store.instance;
    return FutureBuilder<List<Analysis>>(
      future: all,
      builder: (context, snap) {
        final items = snap.data ?? [];
        final toReview = items.where((a) => a.needsCheck && !a.reviewed).length;
        final reviewed = items.where((a) => a.reviewed).length;
        final ahLow = items.where((a) => a.ahScore < a.minScore).length;
        final brLow = items.where((a) => a.brScore < a.minScore).length;
        final spread = items.where((a) => a.ahSpread > a.maxSpread || a.brSpread > a.maxSpread).length;
        final corrected = items.where((a) => a.corrected).length;
        final bins = {
          for (final b in ['clean', 'degraded', 'reject']) b: items.where((a) => a.bin == b).length,
          'not reviewed': items.where((a) => a.bin == null).length,
        };
        final noConsent = store.bowlers.where((b) => !b.consent).toList();
        final pending = store.coaches.where((c) => c.status == 'pending').length;
        return ListView(padding: EdgeInsets.zero, children: [
          RoleHeader(
            eyebrow: 'Admin · ${store.account?.name ?? ''}',
            title: 'Project data',
            body: 'Deliveries saved on this phone, what needs a second look, and how the labelled set is growing.',
            trailing: const AccountButton(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              StatRow([
                ('${items.length}', 'deliveries'),
                ('$toReview', 'to review'),
                ('$reviewed', reviewed == 1 ? 'label confirmed' : 'labels confirmed'),
              ]),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => widget.go(1),
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(toReview == 0 ? 'Open review queue' : 'Review $toReview flagged deliver${toReview == 1 ? 'y' : 'ies'}'),
              ),
              const SizedBox(height: 28),
              const SectionHeading('Why deliveries are flagged', eyebrow: 'Check reasons'),
              const SizedBox(height: 10),
              _Bar('AH confidence below threshold', ahLow, items.length),
              _Bar('BR confidence below threshold', brLow, items.length),
              _Bar('Pose models disagree on a frame', spread, items.length),
              _Bar('Corrected by the coach', corrected, items.length),
              const SizedBox(height: 28),
              const SectionHeading('Dataset bins', eyebrow: 'Labelled set'),
              const SizedBox(height: 10),
              for (final e in bins.entries) _Bar(e.key[0].toUpperCase() + e.key.substring(1), e.value, items.length),
              const SizedBox(height: 28),
              SectionHeading('Consent and accounts', eyebrow: 'People',
                  action: TextButton(onPressed: () => widget.go(2), child: const Text('Coaches'))),
              const SizedBox(height: 8),
              const Divider(),
              _Line(Icons.gpp_maybe_outlined, noConsent.isEmpty ? 'Every bowler has consent recorded' : '${noConsent.length} bowler${noConsent.length == 1 ? '' : 's'} without consent',
                  noConsent.isEmpty ? null : noConsent.map((b) => b.alias).join(', '), warn: noConsent.isNotEmpty),
              _Line(Icons.how_to_reg_outlined, pending == 0 ? 'No coach requests waiting' : '$pending coach request${pending == 1 ? '' : 's'} waiting', null,
                  warn: pending > 0),
              const SizedBox(height: 16),
              const Text(disclaimer, style: TextStyle(fontSize: 11, color: C.ink500, height: 1.4)),
            ]),
          ),
        ]);
      },
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.label, this.n, this.total);
  final String label;
  final int n, total;
  @override
  Widget build(BuildContext context) {
    final f = total == 0 ? 0.0 : n / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13, color: C.ink700))),
          Text('$n', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.ink900)),
        ]),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: f, minHeight: 6, color: C.ink700, backgroundColor: C.paper200),
        ),
      ]),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.title, this.body, {this.warn = false});
  final IconData icon;
  final String title;
  final String? body;
  final bool warn;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: warn ? C.ochre : C.turf),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 14, color: C.ink900)),
              if (body != null) Text(body!, style: const TextStyle(fontSize: 12, color: C.ink500)),
            ]),
          ),
        ]),
      );
}

/// Flagged and unreviewed deliveries. Opening one lets the admin confirm AH/BR and set the bin.
class ReviewQueueScreen extends StatefulWidget {
  const ReviewQueueScreen({super.key});
  @override
  State<ReviewQueueScreen> createState() => _ReviewQueueScreenState();
}

class _ReviewQueueScreenState extends State<ReviewQueueScreen> {
  late Future<List<Analysis>> all = Pipeline.instance.list();
  String filter = 'flagged';

  static const filters = {'flagged': 'Flagged', 'unreviewed': 'Not reviewed', 'reviewed': 'Confirmed'};

  bool _keep(Analysis a) => _keepFor(filter, a);
  static bool _keepFor(String f, Analysis a) => switch (f) {
        'flagged' => a.needsCheck && !a.reviewed,
        'unreviewed' => !a.reviewed,
        _ => a.reviewed,
      };

  /// Confirmed labels as CSV, in the same columns as data/labels.csv plus the bin.
  Future<void> _export(List<Analysis> items) async {
    final rows = ['clip,bowler,ah_frame,br_frame,bin,reviewed_by'];
    for (final a in items.where((a) => a.reviewed)) {
      rows.add([a.id, a.bowler, a.ah, a.br, a.bin ?? '', a.json['reviewedBy'] ?? ''].join(','));
    }
    await Clipboard.setData(ClipboardData(text: rows.join('\n')));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${rows.length - 1} confirmed label${rows.length == 2 ? '' : 's'} copied as CSV')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Analysis>>(
      future: all,
      builder: (context, snap) {
        final items = snap.data ?? [];
        final shown = items.where(_keep).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
          Row(children: [
            const Expanded(child: Text('Review queue', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900))),
            TextButton.icon(onPressed: () => _export(items), icon: const Icon(Icons.copy_all_outlined, size: 18), label: const Text('Export')),
          ]),
          const SizedBox(height: 4),
          const Text('Confirm the AH and BR frames and sort each clip into clean, degraded or reject.', style: TextStyle(color: C.ink500)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, children: [
            for (final e in filters.entries)
              ChoiceChip(
                label: Text('${e.value} (${items.where((a) => _keepFor(e.key, a)).length})'),
                selected: filter == e.key,
                showCheckmark: false,
                onSelected: (_) => setState(() => filter = e.key),
              ),
          ]),
          const SizedBox(height: 12),
          const Divider(),
          if (snap.connectionState == ConnectionState.done && shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(filter == 'flagged' ? 'Nothing flagged. Every delivery passed its checks or has been confirmed.' : 'Nothing here.',
                  style: const TextStyle(color: C.ink500)),
            ),
          for (final a in shown) _row(a),
        ]);
      },
    );
  }

  Widget _row(Analysis a) {
    final why = [
      if (!a.ahConfident) 'AH',
      if (!a.brConfident) 'BR',
    ];
    return InkWell(
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ResultScreen(analysis: a, review: true)));
        setState(() => all = Pipeline.instance.list());
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
        child: Row(children: [
          Icon(a.reviewed ? Icons.check_circle : (why.isEmpty ? Icons.radio_button_unchecked : Icons.error_outline),
              size: 20, color: a.reviewed ? C.turf : (why.isEmpty ? C.ink300 : C.ochre)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a.bowler.isEmpty ? 'No bowler' : a.bowler, style: const TextStyle(fontSize: 14, color: C.ink900)),
              const SizedBox(height: 2),
              Text(
                  a.reviewed
                      ? 'Confirmed · ${a.bin}'
                      : why.isEmpty
                          ? dateLabel(a.createdAt)
                          : 'Check ${why.join(' and ')} · ${dateLabel(a.createdAt)}',
                  style: TextStyle(fontSize: 12, color: why.isNotEmpty && !a.reviewed ? C.ochre : C.ink500)),
            ]),
          ),
          Text('AH ${a.ah} · BR ${a.br}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: C.ink900)),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right, color: C.ink300),
        ]),
      ),
    );
  }
}

/// Coach accounts: approve requests and disable access. Bowlers without consent are listed too.
class CoachesScreen extends StatelessWidget {
  const CoachesScreen({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Store.instance,
        builder: (context, _) {
          final store = Store.instance;
          final anySample = store.coaches.any((c) => c.sample);
          return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
            const Text('Coaches', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900)),
            const SizedBox(height: 4),
            Text('${store.coaches.where((c) => c.status == 'active').length} active · ${store.coaches.where((c) => c.status == 'pending').length} waiting',
                style: const TextStyle(color: C.ink500)),
            if (anySample) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8), border: Border.all(color: C.paper300)),
                child: const Text('Rows marked Sample are placeholders until coach accounts live on the server.',
                    style: TextStyle(fontSize: 12, color: C.ink700, height: 1.4)),
              ),
            ],
            const SizedBox(height: 14),
            const Divider(),
            for (final c in store.coaches) _CoachRow(c),
            const SizedBox(height: 28),
            const SectionHeading('Bowlers without consent', eyebrow: 'Consent'),
            const SizedBox(height: 4),
            const Text('Coaches can\'t record these bowlers until consent is ticked in the bowler\'s profile.',
                style: TextStyle(fontSize: 12.5, color: C.ink500)),
            const SizedBox(height: 8),
            const Divider(),
            if (store.bowlers.every((b) => b.consent))
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('None. Every bowler on this phone has consent recorded.', style: TextStyle(color: C.ink500)),
              ),
            for (final b in store.bowlers.where((b) => !b.consent))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: BowlerAvatar(b, size: 36),
                title: Text(b.alias),
                subtitle: Text('${b.armLabel} ${b.styleLabel}${b.under18 ? ' · under 18, needs guardian' : ''}',
                    style: const TextStyle(fontSize: 12)),
                trailing: const ConsentPill(false),
              ),
          ]);
        },
      );
}

class _CoachRow extends StatelessWidget {
  const _CoachRow(this.c);
  final CoachEntry c;

  Future<void> _set(String status) async {
    c.status = status;
    await Store.instance.saveCoaches();
  }

  @override
  Widget build(BuildContext context) {
    final (icon, color, word) = switch (c.status) {
      'pending' => (Icons.hourglass_empty, C.ochre, 'Waiting for approval'),
      'disabled' => (Icons.block, C.ink500, 'Disabled'),
      _ => (Icons.check_circle_outline, C.turf, 'Active'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: C.paper100, border: Border.all(color: C.paper300)),
          child: Text(c.name.isEmpty ? '?' : c.name[0].toUpperCase(),
              style: const TextStyle(fontWeight: FontWeight.w700, color: C.ink900)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(c.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.ink900))),
              if (c.sample) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(border: Border.all(color: C.paper300), borderRadius: BorderRadius.circular(4)),
                  child: const Text('Sample', style: TextStyle(fontSize: 10, color: C.ink500)),
                ),
              ],
            ]),
            if (c.academy.isNotEmpty) Text(c.academy, style: const TextStyle(fontSize: 12, color: C.ink500)),
            const SizedBox(height: 2),
            Row(children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Text(word, style: TextStyle(fontSize: 12, color: color)),
            ]),
          ]),
        ),
        if (c.status == 'pending')
          TextButton(onPressed: () => _set('active'), child: const Text('Approve'))
        else
          PopupMenuButton<String>(
            tooltip: 'Coach actions',
            onSelected: _set,
            itemBuilder: (_) => [
              if (c.status == 'active') const PopupMenuItem(value: 'disabled', child: Text('Disable access')),
              if (c.status == 'disabled') const PopupMenuItem(value: 'active', child: Text('Enable access')),
            ],
          ),
      ]),
    );
  }
}

/// Screening thresholds (FR-M5-03) and the default pose model, with a live preview of their effect.
class ScreeningSettingsScreen extends StatefulWidget {
  const ScreeningSettingsScreen({super.key});
  @override
  State<ScreeningSettingsScreen> createState() => _ScreeningSettingsScreenState();
}

class _ScreeningSettingsScreenState extends State<ScreeningSettingsScreen> {
  final st = Store.instance.settings;
  late double minScore = st.minScore;
  late int maxSpread = st.maxSpread;
  late String model = st.pass2Model;
  late Future<List<Analysis>> all = Pipeline.instance.list();

  bool get dirty => minScore != st.minScore || maxSpread != st.maxSpread || model != st.pass2Model;

  bool _flag(Analysis a) =>
      a.ahScore < minScore || a.brScore < minScore || a.ahSpread > maxSpread || a.brSpread > maxSpread;

  Future<void> _save() async {
    st
      ..minScore = minScore
      ..maxSpread = maxSpread
      ..pass2Model = model;
    await Store.instance.saveSettings();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Settings saved. New results will use them.')));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
      const Text('Screening settings', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900)),
      const SizedBox(height: 4),
      const Text('Each new result stores the values it was judged with, so older results keep their meaning.',
          style: TextStyle(color: C.ink500, height: 1.4)),
      const SizedBox(height: 20),
      const SectionHeading('Event confidence', eyebrow: 'Threshold'),
      const SizedBox(height: 4),
      Text('AH or BR below ${(minScore * 100).round()}% shows Check.', style: const TextStyle(fontSize: 13, color: C.ink700)),
      Slider(
        value: minScore,
        min: 0.3,
        max: 0.9,
        divisions: 12,
        label: '${(minScore * 100).round()}%',
        activeColor: C.ink900,
        inactiveColor: C.paper300,
        onChanged: (v) => setState(() => minScore = v),
      ),
      const SizedBox(height: 12),
      const SectionHeading('Model agreement', eyebrow: 'Threshold'),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
          child: Text('The five event models may disagree by up to $maxSpread frame${maxSpread == 1 ? '' : 's'}.',
              style: const TextStyle(fontSize: 13, color: C.ink700)),
        ),
        IconButton(onPressed: maxSpread > 0 ? () => setState(() => maxSpread--) : null, icon: const Icon(Icons.remove_circle_outline)),
        Text('$maxSpread', style: const TextStyle(fontFamily: 'monospace', fontSize: 16)),
        IconButton(onPressed: maxSpread < 6 ? () => setState(() => maxSpread++) : null, icon: const Icon(Icons.add_circle_outline)),
      ]),
      const SizedBox(height: 12),
      FutureBuilder<List<Analysis>>(
        future: all,
        builder: (context, snap) {
          final items = snap.data ?? [];
          if (items.isEmpty) return const SizedBox.shrink();
          final n = items.where(_flag).length;
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8), border: Border.all(color: C.paper300)),
            child: Row(children: [
              const Icon(Icons.insights_outlined, size: 20, color: C.ink700),
              const SizedBox(width: 10),
              Expanded(
                child: Text('With these values, $n of ${items.length} saved deliveries would show Check.',
                    style: const TextStyle(fontSize: 13, color: C.ink900)),
              ),
            ]),
          );
        },
      ),
      const SizedBox(height: 24),
      const SectionHeading('Pose model for the delivery', eyebrow: 'Default'),
      const SizedBox(height: 4),
      RadioGroup<String>(
        groupValue: model,
        onChanged: (v) => setState(() => model = v!),
        child: Column(children: [
          for (final e in Pipeline.pass2Models.entries)
            RadioListTile<String>(value: e.key, title: Text(e.value, style: const TextStyle(fontSize: 14)), contentPadding: EdgeInsets.zero, dense: true),
        ]),
      ),
      const Text('Coaches start with this model and can still switch on the Analyze tab.',
          style: TextStyle(fontSize: 12, color: C.ink500)),
      const SizedBox(height: 24),
      FilledButton(onPressed: dirty ? _save : null, child: const Text('Save settings')),
      const SizedBox(height: 8),
      TextButton(
        onPressed: () => setState(() {
          minScore = 0.5;
          maxSpread = 2;
          model = Pipeline.pass2Models.keys.first;
        }),
        child: const Text('Back to defaults'),
      ),
    ]);
  }
}
