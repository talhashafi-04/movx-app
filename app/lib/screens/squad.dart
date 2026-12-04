import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../main.dart';
import '../elbow.dart';
import '../pipeline.dart';
import '../screening.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'compare.dart';
import 'result.dart';
import 'sessions.dart';

/// The coach's bowlers (Bowler entity), each with consent and a delivery count.
class SquadScreen extends StatefulWidget {
  const SquadScreen({super.key});
  @override
  State<SquadScreen> createState() => _SquadScreenState();
}

class _SquadScreenState extends State<SquadScreen> {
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
          final bowlers = Store.instance.bowlers;
          final noConsent = bowlers.where((b) => !b.consent).length;
          return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
            Row(children: [
              const Expanded(child: Text('Squad', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900))),
              TextButton.icon(
                onPressed: () => _open(const BowlerFormScreen()),
                icon: const Icon(Icons.person_add_alt, size: 18),
                label: const Text('Add bowler'),
              ),
            ]),
            const SizedBox(height: 4),
            Text(
                bowlers.isEmpty
                    ? 'Add the bowlers you coach, then record deliveries for each one.'
                    : '${bowlers.length} bowler${bowlers.length == 1 ? '' : 's'}${noConsent > 0 ? ' · $noConsent without consent' : ''}',
                style: const TextStyle(color: C.ink500)),
            const SizedBox(height: 16),
            const Divider(),
            for (final b in bowlers) _row(b, items.where((a) => a.bowlerId == b.id).toList()),
            if (bowlers.isEmpty) ...[
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: () => _open(const BowlerFormScreen()),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Add your first bowler'),
              ),
            ],
          ]);
        },
      ),
    );
  }

  Widget _row(Bowler b, List<Analysis> mine) {
    final check = mine.where((a) => a.unconfirmed).length;
    // The newest measured delivery, so the squad list shows where each bowler stands (UX check of 1.16).
    final latest = mine.where((a) => a.measurement?.measured ?? false).firstOrNull;
    return InkWell(
      onTap: () => _open(BowlerProfileScreen(bowler: b)),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper300))),
        child: Row(children: [
          BowlerAvatar(b),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(b.alias, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.ink900)),
              const SizedBox(height: 2),
              Text('${b.armLabel} ${b.styleLabel}', style: const TextStyle(fontSize: 12, color: C.ink500)),
              if (latest != null) ...[
                const SizedBox(height: 3),
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                  const Text('Latest ', style: TextStyle(fontSize: 12, color: C.ink500)),
                  ExtensionTag(latest, inline: true),
                ]),
              ],
              const SizedBox(height: 4),
              ConsentPill(b.consent),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${mine.length}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.ink900)),
            Text(mine.length == 1 ? 'delivery' : 'deliveries', style: const TextStyle(fontSize: 11, color: C.ink500)),
            if (check > 0) Text('$check to check', style: const TextStyle(fontSize: 11, color: C.ochre)),
          ]),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right, color: C.ink300),
        ]),
      ),
    );
  }
}

/// Add or edit a bowler. Consent must be recorded before the app will record them (UC1 precondition).
class BowlerFormScreen extends StatefulWidget {
  const BowlerFormScreen({super.key, this.bowler});
  final Bowler? bowler;
  @override
  State<BowlerFormScreen> createState() => _BowlerFormScreenState();
}

class _BowlerFormScreenState extends State<BowlerFormScreen> {
  late final alias = TextEditingController(text: widget.bowler?.alias ?? '');
  late final notes = TextEditingController(text: widget.bowler?.notes ?? '');
  late Arm arm = widget.bowler?.arm ?? Arm.right;
  late Style style = widget.bowler?.style ?? Style.pace;
  late bool consent = widget.bowler?.consent ?? false;
  late bool under18 = widget.bowler?.under18 ?? false;
  late String consentBy = widget.bowler?.consentBy ?? 'bowler';
  late final guardian = TextEditingController(text: widget.bowler?.guardianName ?? '');
  late bool childAgrees = widget.bowler?.childAgrees ?? false;
  late bool research = widget.bowler?.consentResearch ?? false;
  bool reviewed = false;

  bool get _valid =>
      alias.text.trim().isNotEmpty && (!consent || !under18 || (guardian.text.trim().isNotEmpty && childAgrees));

  Future<void> _save() async {
    final old = widget.bowler;
    // Withdrawing consent deletes the bowler's deliveries (FR-M10-04), so it goes through Remove.
    if (old != null && old.consent && !consent) return _remove(withdraw: true);
    final b = Bowler(
      id: old?.id ?? Store.instance.newId('b'),
      alias: alias.text.trim(),
      arm: arm,
      style: style,
      consent: consent,
      consentAt: consent ? (old?.consent == true ? old!.consentAt : DateTime.now()) : null,
      under18: under18,
      notes: notes.text.trim(),
      consentBy: under18 ? 'guardian' : consentBy,
      guardianName: under18 ? guardian.text.trim() : '',
      childAgrees: under18 ? childAgrees : null,
      consentResearch: consent && research,
      consentReviewedAt: reviewed ? DateTime.now() : old?.consentReviewedAt,
    );
    await Store.instance.putBowler(b);
    if (mounted) Navigator.pop(context, b);
  }

  Future<void> _remove({bool withdraw = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(withdraw ? 'Withdraw consent for ${widget.bowler!.alias}?' : 'Remove ${widget.bowler!.alias}?'),
        content: Text(Store.instance.onPhone
            ? 'All their deliveries and frames are deleted from this phone. Do this when consent is withdrawn.'
            : 'All their deliveries and frames are deleted from this phone and from the team server. '
                'Do this when consent is withdrawn.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove and delete')),
        ],
      ),
    );
    if (ok != true) return;
    await Store.instance.removeBowler(widget.bowler!);
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.bowler != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit bowler' : 'Add bowler'), actions: [
        if (editing) IconButton(onPressed: _remove, icon: const Icon(Icons.delete_outline), tooltip: 'Remove bowler'),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        TextField(
          controller: alias,
          onChanged: (_) => setState(() {}),
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
              labelText: 'Name or alias', helperText: 'An alias is fine, e.g. "p6" or initials', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 20),
        const Eyebrow('Bowling arm'),
        const SizedBox(height: 6),
        SegmentedButton<Arm>(
          segments: const [ButtonSegment(value: Arm.right, label: Text('Right-arm')), ButtonSegment(value: Arm.left, label: Text('Left-arm'))],
          selected: {arm},
          onSelectionChanged: (v) => setState(() => arm = v.first),
          showSelectedIcon: false,
        ),
        if (arm == Arm.left)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Left-arm actions are not measured yet. You can still keep their profile.',
                style: TextStyle(fontSize: 12, color: C.ochre)),
          ),
        const SizedBox(height: 20),
        const Eyebrow('Style'),
        const SizedBox(height: 6),
        SegmentedButton<Style>(
          segments: const [ButtonSegment(value: Style.pace, label: Text('Pace')), ButtonSegment(value: Style.spin, label: Text('Spin'))],
          selected: {style},
          onSelectionChanged: (v) => setState(() => style = v.first),
          showSelectedIcon: false,
        ),
        const SizedBox(height: 24),
        const SectionHeading('Consent', eyebrow: 'Required to record'),
        const SizedBox(height: 4),
        CheckboxListTile(
          value: under18,
          onChanged: (v) => setState(() => under18 = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Bowler is under 18', style: TextStyle(fontSize: 14)),
        ),
        if (under18) ...[
          const SizedBox(height: 4),
          TextField(
            controller: guardian,
            onChanged: (_) => setState(() {}),
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Parent or guardian who gave consent', border: OutlineInputBorder()),
          ),
        ],
        CheckboxListTile(
          value: consent,
          onChanged: (v) => setState(() => consent = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
              under18
                  ? 'The parent or guardian agreed to the bowler being recorded and the clips being kept'
                  : 'The bowler agreed to being recorded and the clips being kept',
              style: const TextStyle(fontSize: 14)),
          subtitle: Text(
              '${Store.instance.onPhone ? 'Deliveries stay on this phone.' : 'Deliveries stay on this phone until you upload them to the team server.'} '
              '${_retention(Store.instance.settings.frameDays)}',
              style: const TextStyle(fontSize: 12)),
        ),
        if (consent && under18)
          CheckboxListTile(
            value: childAgrees,
            onChanged: (v) => setState(() => childAgrees = v!),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('The bowler also agreed, in their own words', style: TextStyle(fontSize: 14)),
          ),
        if (consent)
          CheckboxListTile(
            value: research,
            onChanged: (v) => setState(() => research = v!),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Clips may also be used for research (the movx training data)', style: TextStyle(fontSize: 14)),
            subtitle: const Text('Optional. Without it, the deliveries never enter the labels export.', style: TextStyle(fontSize: 12)),
          ),
        if (widget.bowler?.consentReviewDue ?? false)
          CheckboxListTile(
            value: reviewed,
            onChanged: (v) => setState(() => reviewed = v!),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Consent reviewed with the bowler this year', style: TextStyle(fontSize: 14, color: C.ochre)),
            subtitle: const Text('Consent is reviewed once a year.', style: TextStyle(fontSize: 12)),
          ),
        if (consent && under18 && (guardian.text.trim().isEmpty || !childAgrees))
          const Text("An under-18 needs the guardian's name and their own agreement.", style: TextStyle(fontSize: 12, color: C.ochre)),
        const SizedBox(height: 16),
        TextField(
          controller: notes,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Notes (optional)', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _valid ? _save : null, child: Text(editing ? 'Save changes' : 'Add to squad')),
      ]),
    );
  }
}

/// One bowler over time: their deliveries, how many need checking, and a compare mode (UC4).
class BowlerProfileScreen extends StatefulWidget {
  const BowlerProfileScreen({super.key, required this.bowler});
  final Bowler bowler;
  @override
  State<BowlerProfileScreen> createState() => _BowlerProfileScreenState();
}

class _BowlerProfileScreenState extends State<BowlerProfileScreen> {
  late Bowler b = widget.bowler;
  late Future<List<Analysis>> all = _load();
  bool picking = false;
  final picked = <String>[];

  Future<List<Analysis>> _load() async => (await Store.instance.deliveries()).where((a) => a.bowlerId == b.id).toList();
  void _refresh() => setState(() => all = _load());

  void _toggle(Analysis a) => setState(() {
        if (picked.contains(a.id)) {
          picked.remove(a.id);
        } else {
          if (picked.length == 2) picked.removeAt(0);
          picked.add(a.id);
        }
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(b.alias), actions: [
        IconButton(
          tooltip: 'Edit bowler',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () async {
            final nb = await Navigator.push<Bowler>(context, MaterialPageRoute(builder: (_) => BowlerFormScreen(bowler: b)));
            if (nb != null) setState(() => b = nb);
          },
        ),
      ]),
      body: FutureBuilder<List<Analysis>>(
        future: all,
        builder: (context, snap) {
          final items = snap.data ?? [];
          final check = items.where((a) => a.needsCheck).length;
          // Trends compare like with like: only deliveries measured with the latest pose model (FR-M4-06).
          final set = ScreeningSet.of(items);
          final model = set.model;
          final measured = set.measured;
          final median = set.median;
          // Visual-only hides numbers from coaches; admins still see them (as in compare.dart and widgets.dart).
          final hidden = Store.instance.settings.visualOnly && Store.instance.account?.role != Role.admin;
          return ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
            Row(children: [
              BowlerAvatar(b, size: 52),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${b.armLabel} ${b.styleLabel}${b.under18 ? ' · under 18' : ''}',
                      style: const TextStyle(fontSize: 14, color: C.ink700)),
                  const SizedBox(height: 4),
                  ConsentPill(b.consent),
                ]),
              ),
            ]),
            if (b.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(b.notes, style: const TextStyle(fontSize: 13, color: C.ink700, height: 1.45)),
            ],
            const SizedBox(height: 16),
            StatRow([
              ('${items.length}', items.length == 1 ? 'delivery' : 'deliveries'),
              ('$check', 'to check'),
              if (!hidden) (median == null ? '–' : '${median.toStringAsFixed(1)}°', 'median extension'),
            ]),
            if (!hidden) _ScreenCard(set),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: b.canRecord
                  ? () {
                      Shell.analyzeFor(context, b);
                      Navigator.of(context).popUntil((r) => r.isFirst);
                    }
                  : null,
              icon: const Icon(Icons.fiber_manual_record),
              label: const Text('Record a delivery'),
            ),
            if (b.recordBlock != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(b.recordBlock!, style: const TextStyle(fontSize: 12, color: C.ochre)),
              ),
            if (!hidden && measured.length >= 2) ...[
              const SizedBox(height: 24),
              const SectionHeading('Elbow extension over time', eyebrow: 'Trend'),
              const SizedBox(height: 10),
              _ExtensionChart(measured.reversed.toList()),
              const SizedBox(height: 4),
              Text(
                  'Each delivery\'s 2D extension, oldest on the left; the line is 15°. Only deliveries measured with the ${_modelName(model)} model are shown, '
                  'so the trend compares like with like.',
                  style: const TextStyle(fontSize: 11.5, color: C.ink500, height: 1.4)),
            ],
            const SizedBox(height: 24),
            SectionHeading('Deliveries',
                eyebrow: picking ? 'Pick two to compare' : 'History',
                action: items.length < 2
                    ? null
                    : TextButton(
                        onPressed: () => setState(() {
                              picking = !picking;
                              picked.clear();
                            }),
                        child: Text(picking ? 'Cancel' : 'Compare'))),
            const SizedBox(height: 8),
            const Divider(),
            if (snap.connectionState == ConnectionState.done && items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('No deliveries yet for this bowler.', style: TextStyle(color: C.ink500)),
              ),
            for (final a in items)
              picking
                  ? CheckboxListTile(
                      value: picked.contains(a.id),
                      onChanged: (_) => _toggle(a),
                      contentPadding: EdgeInsets.zero,
                      title: Text(dateLabel(a.createdAt), style: const TextStyle(fontSize: 14)),
                      subtitle: Text(a.measurement?.label ?? 'Not measured', style: const TextStyle(fontSize: 12)),
                    )
                  : AnalysisRow(a, dateFirst: true, onTap: () async {
                      await openAnalysis(context, a);
                      _refresh();
                    }),
            if (picking) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: picked.length == 2
                    ? () async {
                        final List<Analysis> pair;
                        try {
                          pair = await Future.wait(picked.map((id) => items.firstWhere((a) => a.id == id).full()));
                        } on ApiException catch (e) {
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                          return;
                        }
                        pair.sort((x, y) => x.createdAt.compareTo(y.createdAt));
                        if (!context.mounted) return;
                        Navigator.push(context, MaterialPageRoute(builder: (_) => CompareScreen(first: pair[0], second: pair[1])));
                      }
                    : null,
                child: Text(picked.length == 2 ? 'Compare these two' : 'Pick ${2 - picked.length} more'),
              ),
            ],
          ]);
        },
      ),
    );
  }
}

/// Bars of AH→BR time per delivery. Deliveries that need checking are hatched and labelled, not only coloured.
/// "Screen this bowler" (F1): six or more measured deliveries, tagged by type, give one bowler-level answer
/// that counts deliveries reaching the line (ECB Reg. 3.7). Median and range are context only.
class _ScreenCard extends StatelessWidget {
  const _ScreenCard(this.set);
  final ScreeningSet set;
  @override
  Widget build(BuildContext context) {
    final n = set.measured.length;
    final r = set.range;
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.card), border: Border.all(color: C.paper300)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Eyebrow(set.complete ? 'Screening · latest ${set.all.length}' : 'Screen this bowler · $n of ${ScreeningSet.target}'),
        const SizedBox(height: 6),
        if (!set.complete) ...[
          LinearProgressIndicator(value: n / ScreeningSet.target, color: C.leather700, backgroundColor: C.paper200),
          const SizedBox(height: 8),
          Text('Record ${ScreeningSet.target - n} more measured deliver${ScreeningSet.target - n == 1 ? 'y' : 'ies'}, '
              'a mix of their stock ball and variations, and tag each one\'s type on its result.', style: TS.small),
        ],
        if (n > 0 || set.unconfirmed.isNotEmpty) ...[
          if (!set.complete) const SizedBox(height: 8),
          Text(set.summary, style: TS.body.copyWith(fontWeight: FontWeight.w600, color: set.reach > 0 ? C.ochre : C.ink900)),
          if (r != null)
            Text('Median ${set.median!.toStringAsFixed(1)}°, range ${r.$1.toStringAsFixed(1)}° to ${r.$2.toStringAsFixed(1)}°.',
                style: TS.small),
          if (set.byType.length > 1 || !set.byType.containsKey('Untagged'))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in set.byType.entries) Chip(label: Text('${e.key} ${e.value}'), visualDensity: VisualDensity.compact),
              ]),
            ),
          if (set.earlier > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  'Counts the latest ${ScreeningSet.window} deliveries; ${set.earlier} earlier one${set.earlier == 1 ? ' is' : 's are'} in the trend below.',
                  style: TS.caption),
            ),
          if (set.complete && set.reach > 0)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Deliveries reaching the line are worth a closer look and, if it keeps happening, a lab test. '
                  'movx screens; it does not rule.', style: TS.caption),
            ),
        ],
      ]),
    );
  }
}

/// One bar per delivery, the 15° screening line drawn across (FR-M4-06).
class _ExtensionChart extends StatelessWidget {
  const _ExtensionChart(this.items);
  final List<Analysis> items;
  @override
  Widget build(BuildContext context) {
    final shown = items.length > 16 ? items.sublist(items.length - 16) : items;
    final v = shown.map((a) => a.measurement!.value!).toList();
    final top = [...v, Elbow.reference * 1.3].reduce((a, b) => a > b ? a : b);
    const h = 80.0;
    return SizedBox(
      height: 110,
      child: Stack(children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: 14 + h * Elbow.reference / top,
          child: Row(children: [
            Expanded(child: Container(height: 1, color: C.ochre)),
            const Text(' 15°', style: TextStyle(fontSize: 9.5, color: C.ochre)),
          ]),
        ),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < shown.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  Text(v[i].toStringAsFixed(1), style: const TextStyle(fontSize: 9.5, color: C.ink500)),
                  const SizedBox(height: 2),
                  Container(
                    height: math.max(1, h * v[i] / top),
                    constraints: const BoxConstraints(maxWidth: 28),
                    decoration: BoxDecoration(
                      color: shown[i].unconfirmed ? C.paper50 : C.ink700,
                      border: Border.all(color: shown[i].unconfirmed ? C.ochre : C.ink700, width: 1.2),
                    ),
                  ),
                  const SizedBox(height: 4),
                  // Short date under each bar; frames still to check are marked, not only coloured.
                  Text(shown[i].unconfirmed ? '!' : '${shown[i].createdAt.day}/${shown[i].createdAt.month}',
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: TextStyle(fontSize: 8.5, color: shown[i].unconfirmed ? C.ochre : C.ink500)),
                ]),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// What the family is told about how long frames are kept (FR-M10-05, NSPCC guidance).
String _retention(int days) => days <= 0
    ? 'Video frames are kept until the bowler or the delivery is removed.'
    : 'Video frames are deleted after ${days % 365 == 0 ? '${days ~/ 365} year${days == 365 ? '' : 's'}' : '$days days'}; '
        'the skeleton and measurements are kept.';

/// "Accurate" rather than the model's file name.
String _modelName(String file) => (Pipeline.pass2Models[file] ?? file).split(' (').first;
