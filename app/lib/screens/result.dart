import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../demo.dart';
import '../elbow.dart';
import '../elbow_curve.dart';
import '../measurement.dart';
import '../pipeline.dart';
import '../screening.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'replay.dart';
import 'sessions.dart';

/// Opens a delivery. A server copy is fetched in full (keypoints) first.
Future<void> openAnalysis(BuildContext context, Analysis a, {bool review = false}) async {
  final Analysis full;
  try {
    full = await a.full();
  } on ApiException catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    return;
  }
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => ResultScreen(analysis: full, review: review)));
  Store.instance.deliveriesChanged();
}

/// V1 result: AH and BR frames side by side (FR18), confidence (FR12), one-frame nudges (FR19).
class ResultScreen extends StatefulWidget {
  const ResultScreen({super.key, required this.analysis, this.fresh = false, this.review = false});
  final Analysis analysis;
  final bool fresh;

  /// Admin review: confirm AH/BR as dataset labels and sort the clip into a bin (UC5, FR-M1-03).
  final bool review;
  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  Analysis get a => widget.analysis;
  late int ah = a.ah, br = a.br;
  bool busy = false;
  bool get dirty => ah != a.ah || br != a.br;
  bool get demo => Demo.isDemo(a);
  bool get coach => Store.instance.account?.role == Role.coach && !widget.review && !demo;

  @override
  void initState() {
    super.initState();
    if (coach && !a.remote) Store.instance.addListener(_storeChanged);
  }

  @override
  void dispose() {
    Store.instance.removeListener(_storeChanged);
    super.dispose();
  }

  /// The outbox saves upload progress on the phone's copy of the delivery: pick it up here.
  Future<void> _storeChanged() async {
    final fresh = await Pipeline.instance.load(a.id);
    if (fresh == null || !mounted) return;
    for (final k in ['sync', 'syncError', 'bin', 'reviewedAt', 'reviewedBy']) {
      a.json[k] = fresh.json[k];
    }
    setState(() {});
  }

  void _toast(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    try {
      await a.correct(ah: ah, br: br);
      if (!mounted) return;
      setState(() {});
      _toast('Correction saved');
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  Future<void> _delete() async {
    final onServer = a.remote || Store.syncOf(a) != SyncState.local;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this delivery?'),
        content: Text(a.remote
            ? 'The frames, results and any confirmed labels are removed from the team server. This can\'t be undone.'
            : 'The saved frames and results are removed from this phone${onServer ? ' and from the team server' : ''}. This can\'t be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await a.delete();
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  Future<void> _assign() async {
    final b = await pickBowler(context, current: a.bowlerId);
    if (b == null || !mounted) return;
    a.json
      ..['bowlerId'] = b.id
      ..['bowler'] = b.alias;
    await a.save();
    await Store.instance.detailsChanged(a);
    if (mounted) setState(() {});
  }

  late String? bin = a.bin;

  Future<void> _confirm() async {
    setState(() => busy = true);
    try {
      await Store.instance.review(a, ah: ah, br: br, bin: bin!);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _reviewPanel() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 24),
        const SectionHeading('Dataset review', eyebrow: 'Admin'),
        const SizedBox(height: 6),
        Text(
            '${a.json['coachName'] == null ? '' : 'Recorded by ${a.json['coachName']}. '}Step AH and BR above to the right frames, then sort the clip. '
            'Confirmed frames become the label for this clip.',
            style: const TextStyle(fontSize: 13, color: C.ink700, height: 1.45)),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'clean', label: Text('Clean')),
            ButtonSegment(value: 'degraded', label: Text('Degraded')),
            ButtonSegment(value: 'reject', label: Text('Reject')),
          ],
          selected: {?bin},
          emptySelectionAllowed: true,
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => bin = v.firstOrNull),
        ),
        const SizedBox(height: 6),
        const Text('Clean: arm sharp and visible throughout. Degraded: usable, with blur or partial occlusion. Reject: AH or BR not captured, out of focus or too grainy.',
            style: TextStyle(fontSize: 11.5, color: C.ink500, height: 1.4)),
        const SizedBox(height: 12),
        FilledButton(onPressed: bin == null || busy ? null : _confirm, child: const Text('Confirm labels')),
        if (a.reviewed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Last confirmed by ${a.json['reviewedBy'] ?? 'an admin'} as ${a.bin}.',
                style: const TextStyle(fontSize: 12, color: C.ink500)),
          ),
      ]);

  /// Where this delivery lives, and the coach's upload button (FR-M7-02: nothing leaves the phone unasked).
  Widget _syncCard() => ListenableBuilder(
        listenable: Store.instance,
        builder: (context, _) {
          final store = Store.instance;
          final state = Store.syncOf(a);
          final b = store.bowler(a.bowlerId);
          final frames = a.windowEnd - a.windowStart + 1;
          final reviewed = a.reviewed ? 'An admin confirmed the labels${a.bin == null ? '' : ' (${a.bin})'}.' : null;
          final (IconData icon, Color color, String title, String? body) = switch (state) {
            SyncState.local => (
                Icons.smartphone_outlined,
                C.ink700,
                'Saved on this phone only',
                'Upload it so it\'s backed up and an admin can confirm the labels. Only the result, the pose points and '
                    'the $frames frames around the delivery are sent, not the video.'
              ),
            SyncState.queued => (
                Icons.cloud_upload_outlined,
                C.ink700,
                store.syncing ? 'Uploading' : 'Waiting to upload',
                store.syncing ? null : store.syncProblem ?? 'It goes up as soon as the server can be reached.'
              ),
            SyncState.uploaded => (
                Icons.cloud_done_outlined,
                C.turf,
                a.remote ? 'On the team server' : 'Uploaded to the team server',
                reviewed
              ),
            SyncState.failed => (Icons.cloud_off_outlined, C.ochre, 'The server refused this upload', a.json['syncError'] as String?),
          };
          final blocker = b == null
              ? 'Assign a bowler to upload it.'
              : !b.consent
                  ? 'Record ${b.alias}\'s consent in their profile to upload it.'
                  : null;
          return Container(
            margin: const EdgeInsets.only(top: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8), border: Border.all(color: C.paper300)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: state == SyncState.queued && store.syncing
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(icon, size: 19, color: color),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.ink900)),
                    if (body != null) ...[
                      const SizedBox(height: 2),
                      Text(body, style: const TextStyle(fontSize: 12.5, color: C.ink700, height: 1.4)),
                    ],
                  ]),
                ),
              ]),
              if (state == SyncState.local || state == SyncState.failed) ...[
                const SizedBox(height: 10),
                if (blocker != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(blocker, style: const TextStyle(fontSize: 12.5, color: C.ochre)),
                  ),
                OutlinedButton.icon(
                  onPressed: blocker == null ? () => store.upload(a) : null,
                  icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                  label: Text(state == SyncState.failed ? 'Try again' : 'Upload to team server'),
                ),
                if (state == SyncState.local)
                  CheckboxListTile(
                    value: store.autoUpload,
                    onChanged: (v) => store.setAutoUpload(v ?? false),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('Upload new deliveries straight after analysis', style: TextStyle(fontSize: 13)),
                  ),
              ],
              if (state == SyncState.queued && !store.syncing)
                Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: store.sync, child: const Text('Try now'))),
            ]),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final canAssign = coach && !a.remote;
    return Scaffold(
      appBar: AppBar(title: Text(widget.review ? 'Review delivery' : 'Screening result'), actions: [
        if (canAssign) IconButton(onPressed: _assign, icon: const Icon(Icons.person_outline), tooltip: 'Assign to bowler'),
        IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline), tooltip: 'Delete'),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Row(children: [
          Expanded(child: Eyebrow(a.bowler.isEmpty ? a.source : a.bowler)),
          if (a.bowler.isEmpty && canAssign) TextButton(onPressed: _assign, child: const Text('Assign to bowler')),
        ]),
        const SizedBox(height: 4),
        Text(dateLabel(a.createdAt), style: const TextStyle(color: C.ink500, fontSize: 12)),
        _ExtensionCard(a, Elbow.measure(a, ah, br, maxJump: Store.instance.settings.maxJump),
            Measurement.of(a, ah: ah, br: br), coach: coach),
        if (a.framesDeleted) ...[
          const SizedBox(height: 12),
          Text(
              'The video frames were deleted after ${Store.instance.settings.frameDays} days, as the consent record says. '
              'The skeleton and the measurement are kept.',
              style: TS.small),
        ],
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: _event('Arm horizontal', 'AH', ah, a.ahConfident, (v) => setState(() => ah = v))),
          const SizedBox(width: 12),
          Expanded(child: _event('Ball release', 'BR', br, a.brConfident, (v) => setState(() => br = v))),
        ]),
        if (a.fpsDoubtful) ...[
          const SizedBox(height: 4),
          Text(
              'This file has no slow-motion tag, so movx assumed 240 fps. AH to BR is only ${br - ah} frames, which also '
              'fits 120 fps footage: if the clip was filmed at 120 fps, the times are half and AH/BR less exact.',
              style: const TextStyle(fontSize: 12, color: C.ochre, height: 1.4)),
        ],
        if ((!a.ahConfident || !a.brConfident) && !a.reviewed) ...[
          const SizedBox(height: 4),
          const Text('Marked "Check": look at the frame and nudge it with the arrows if it\'s off.',
              style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
        ],
        if (coach && !a.remote && !demo) _typeChips(),
        if (demo) _DemoCard(a),
        if (widget.review) _reviewPanel() else if (dirty && !demo) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: _save, child: const Text('Save correction')),
        ] else if (a.corrected) ...[
          const SizedBox(height: 8),
          Text(a.reviewed ? 'Frames confirmed by an admin.' : 'You corrected these frames by hand.',
              style: const TextStyle(fontSize: 12, color: C.ink500)),
        ],
        if (coach && !Store.instance.onPhone) _syncCard(),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ReplayScreen(analysis: a, ah: ah, br: br))),
          icon: const Icon(Icons.play_circle_outline),
          label: const Text('Open annotated replay'),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DetailsScreen(analysis: a))),
          style: TextButton.styleFrom(foregroundColor: C.ink500),
          child: const Text('Technical details'),
        ),
        const SizedBox(height: 12),
      ]),
    );
  }

  /// Tag the delivery type, for the bowler's screening set (F1).
  Widget _typeChips() {
    final style = Store.instance.bowler(a.bowlerId)?.style ?? Style.pace;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('Delivery type'),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final t in deliveryTypes[style]!)
            ChoiceChip(
              label: Text(t),
              selected: a.deliveryType == t,
              onSelected: (on) async {
                setState(() => a.json['deliveryType'] = on ? t : null);
                await a.save();
                await Store.instance.detailsChanged(a);
              },
            ),
        ]),
      ]),
    );
  }

  /// Each still is cropped to the bowler in its own frame (one box over both rarely fits the frame).
  final _crops = <int, Rect?>{};
  Rect? _crop(int frame) => _crops.putIfAbsent(frame, () => a.bowlerBox({frame}));

  static String _offset(int d) => d == 0 ? 'As found' : '${d > 0 ? '+' : '−'}${d.abs()} frame${d.abs() == 1 ? '' : 's'}';

  Widget _event(String name, String short, int frame, bool confident, ValueChanged<int> set) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      GestureDetector(
        onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => FrameViewer(a: a, frame: frame, title: short, onUse: demo ? null : set))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(R.small),
          child: Stack(children: [
            PoseFrame(a: a, frame: frame, tag: (f) => '$short $f', elbow: true, crop: _crop(frame)),
            const Positioned(right: 6, bottom: 6, child: Icon(Icons.open_in_full, size: 18, color: C.paper50)),
          ]),
        ),
      ),
      const SizedBox(height: 6),
      Text(name, style: const TextStyle(fontWeight: FontWeight.w600, color: C.ink900)),
      StatusPill(confident),
      Row(children: [
        IconButton(
            onPressed: frame > a.windowStart ? () => set(frame - 1) : null,
            icon: const Icon(Icons.chevron_left),
            tooltip: '$short one frame earlier'),
        // The offset from the frame movx found, not the bare frame number (UX review addition).
        Expanded(
            child: Column(children: [
          Text(_offset(frame - (short == 'AH' ? a.detectedAh : a.detectedBr)),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.ink900)),
          Text('frame $frame', style: TS.caption),
        ])),
        IconButton(
            onPressed: frame < a.windowEnd ? () => set(frame + 1) : null,
            icon: const Icon(Icons.chevron_right),
            tooltip: '$short one frame later'),
      ]),
    ]);
  }
}

class _ExtensionCard extends StatelessWidget {
  const _ExtensionCard(this.a, this.x, this.m, {required this.coach});
  final Analysis a;
  final Extension x;
  final Measurement m;
  final bool coach;

  /// The headline: the stored 2D measurement with its error band and verdict words (FR-M4-02, FR-M5-06).
  /// Neutral words and no tick: this is a screening estimate, not a legality pass (UX4).
  @override
  Widget build(BuildContext context) {
    final visualOnly = Store.instance.settings.visualOnly && coach;
    final tone = switch (m.verdict) { Verdict.clear => C.ink900, Verdict.lookCloser || Verdict.aboveLine => C.ochre, Verdict.cantTell => C.ink700 };
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: C.paper300)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('Elbow extension'),
        const SizedBox(height: 4),
        if (visualOnly) ...[
          const Text('Look at the frames and the angle curve below. Your academy shows no number or verdict on the phone.',
              style: TextStyle(fontSize: 12.5, color: C.ink700, height: 1.4)),
        ] else if (m.measured) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${m.value!.toStringAsFixed(1)}°',
                style: const TextStyle(fontSize: 40, height: 1.0, fontWeight: FontWeight.w800, color: C.ink900)),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(m.verdict.label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tone)),
              ),
            ),
          ]),
          if (m.bandLo != null && m.bandHi != null && m.bandHi! - m.bandLo! >= 0.05)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Likely between ${m.bandLo!.toStringAsFixed(1)}° and ${m.bandHi!.toStringAsFixed(1)}° if AH or BR is a frame off.',
                  style: const TextStyle(fontSize: 12.5, color: C.ink900, height: 1.4)),
            ),
          const SizedBox(height: 6),
          Text(
              '${m.verdict.meaning} The elbow was most bent at ${x.thetaMin!.round()}° and straightened to ${x.thetaBr!.round()}° '
              'at release. A 2D estimate from one side-on camera, for screening only: not an ICC ruling.',
              style: const TextStyle(fontSize: 12.5, color: C.ink700, height: 1.4)),
          if (a.needsCheck && !a.corrected && !a.reviewed)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('AH or BR is marked "Check", so confirm those frames before trusting this number.',
                  style: TextStyle(fontSize: 12.5, color: C.ochre, height: 1.4)),
            ),
        ] else ...[
          Text(Verdict.cantTell.label, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: C.ochre)),
          const SizedBox(height: 4),
          Text('${m.problem ?? x.problem} Check AH and BR below, or record the delivery again.',
              style: const TextStyle(fontSize: 12.5, color: C.ink700, height: 1.4)),
        ],
        const SizedBox(height: 10),
        ElbowCurve(x, showReference: !visualOnly),
        Text(
            visualOnly
                ? 'Elbow angle per frame (180° = straight). Shaded: AH to BR.'
                : 'Elbow angle per frame (180° = straight). Shaded: AH to BR. Dashed: 15° above the most bent point.',
            style: const TextStyle(fontSize: 11, color: C.ink500, height: 1.35)),
      ]),
    );
  }

}

class _DemoCard extends StatelessWidget {
  const _DemoCard(this.a);
  final Analysis a;

  /// The demo clip's hand labels next to what the pipeline found, so the run can be checked on the spot.
  @override
  Widget build(BuildContext context) {
    final d = a.json['demo'] as Map<String, dynamic>;
    final lah = d['ah'] as int, lbr = d['br'] as int;
    String off(int found, int label) {
      final n = found - label;
      return n == 0 ? 'exact' : '${n.abs()} frame${n.abs() == 1 ? '' : 's'} ${n > 0 ? 'late' : 'early'}';
    }

    Widget row(String k, int found, int label) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 120, child: Text(k, style: const TextStyle(fontSize: 13, color: C.ink700))),
            Expanded(
                child: Text('labelled $label, found $found (${off(found, label)})',
                    style: const TextStyle(fontSize: 13, color: C.ink900, fontFamily: 'monospace'))),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: C.paper300)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Demo clip, known answer', style: TextStyle(fontWeight: FontWeight.w600, color: C.ink900)),
        const SizedBox(height: 4),
        Text('Test-set delivery (${d['clip']}), never used in training. Frames labelled by hand at 240 fps.',
            style: const TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
        const SizedBox(height: 8),
        row('Arm horizontal', a.detectedAh, lah),
        row('Ball release', a.detectedBr, lbr),
        Builder(builder: (_) {
          final atLabels = Elbow.measure(a, lah, lbr), atFound = Elbow.measure(a, a.detectedAh, a.detectedBr);
          String v(Extension x) => x.measured ? '${x.value!.toStringAsFixed(1)}°' : 'n/a';
          return Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Extension at the labelled frames ${v(atLabels)}, at the frames found ${v(atFound)}.',
                style: const TextStyle(fontSize: 12.5, color: C.ink700, height: 1.4)),
          );
        }),
        const SizedBox(height: 4),
        const Text('At 240 fps one frame is about 4 ms. Not saved to your squad or sessions.',
            style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
      ]),
    );
  }

}

/// The numbers behind one result, for the team and testers. Kept off the result page.
class DetailsScreen extends StatelessWidget {
  const DetailsScreen({super.key, required this.analysis});
  final Analysis analysis;

  @override
  Widget build(BuildContext context) {
    final a = analysis;
    String secs(Object? ms) => ms is int ? '${(ms / 1000).toStringAsFixed(1)} s' : '-';
    final p1 = a.json['pass1Ms'], p2 = a.json['pass2Ms'];
    return Scaffold(
      appBar: AppBar(title: const Text('Technical details')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        _row('AH / BR frame', '${a.ah} / ${a.br} (${a.br - a.ah} frames apart at ${a.fps.round()} fps)'),
        _row('AH to release', '${((a.br - a.ah) / a.fps * 1000).round()} ms'),
        _row('Frame rate',
            '${a.fps.round()} fps${a.fpsAssumed ? ' (assumed: plays at ${(a.json['playFps'] as num?)?.round() ?? '?'} fps, no slow-motion tag)' : ''}'),
        if (a.corrected) _row('Detected', 'AH ${a.detectedAh}, BR ${a.detectedBr}'),
        _row('Clip', '${a.frameCount} frames'),
        _row('Delivery window', 'frames ${a.windowStart} to ${a.windowEnd}'),
        Builder(builder: (_) {
          final m = a.measurement;
          if (m == null) return _row('Elbow extension', 'not stored');
          return _row('Elbow extension',
              m.measured ? '${m.label}, ${m.verdict.label} (min ${m.thetaMin!.toStringAsFixed(1)}° at ${m.tMin}, BR ${m.thetaBr!.toStringAsFixed(1)}°, largest jump ${m.jump!.toStringAsFixed(1)}°)' : 'not measurable: ${m.problem}');
        }),
        if (a.measurement != null)
          _row('Measured with', '${a.measurement!.json['algorithm']}, policy v${a.measurement!.json['policyVersion'] ?? '-'}, app ${a.measurement!.json['appVersion'] ?? '-'}'),
        _row('Event confidence', 'AH ${(a.ahScore * 100).round()}%, BR ${(a.brScore * 100).round()}%'),
        _row('Model agreement', 'AH within ${a.ahSpread}, BR within ${a.brSpread} frames'),
        _row('Thresholds', 'confidence ${(a.minScore * 100).round()}%, model spread ${a.maxSpread} frames'),
        if (a.bin != null) _row('Dataset bin', a.bin!),
        if (a.json['pass1Model'] != null) _row('Scan model', '${a.json['pass1Model']} on ${a.json['pass1Accelerator']}'),
        if (a.json['coachName'] != null) _row('Recorded by', '${a.json['coachName']}'),
        _row('Pose model', '${a.json['pass2Model']} on ${a.json['pass2Accelerator']}'),
        _row(kIsWeb ? 'Processing time' : 'Time on phone',
            p1 is int && p2 is int ? '${secs(p1 + p2)} (scan ${secs(p1)}, measure ${secs(p2)})' : '-'),
      ]),
    );
  }

  Widget _row(String k, String v) => Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper200))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(k, style: const TextStyle(fontSize: 13, color: C.ink700))),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 13, color: C.ink900))),
        ]),
      );
}
