import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../demo.dart';
import '../pipeline.dart';
import '../queue.dart';
import '../reasons.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import 'learn.dart';
import 'result.dart';
import 'sessions.dart';

/// Capture setup: record in the app at 240 fps, or import a clip (FR1, FR2, FR4).
class AnalyzeScreen extends StatefulWidget {
  const AnalyzeScreen({super.key});
  @override
  State<AnalyzeScreen> createState() => _AnalyzeScreenState();
}

class _AnalyzeScreenState extends State<AnalyzeScreen> {
  final store = Store.instance;

  Bowler? get bowler => store.bowler(store.analyzeBowler.value);

  Future<void> _pick() async {
    final b = await pickBowler(context, needConsent: true, current: bowler?.id);
    if (b != null) store.analyzeBowler.value = b.id;
  }

  Future<bool> _ready() async {
    if (bowler == null) {
      await _pick();
      if (bowler == null || !mounted) return false;
    }
    return !_blocked(bowler);
  }

  Future<void> _go(Future<String?> Function() source) async {
    if (!await _ready()) return;
    final uri = await source();
    if (uri == null || !mounted) return;
    if (!await _quickCheck(uri) || !mounted) return;
    final j = AnalysisQueue.instance.add(uri, bowlerId: bowler?.id, sessionId: store.openSession?.id, label: bowler?.alias ?? '');
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ProcessingScreen(job: j)));
  }

  /// Several clips of the same bowler, analysed one after another (F5). They wait in the queue card.
  Future<void> _batch() async {
    if (!await _ready()) return;
    final uris = await Pipeline.instance.pickVideos();
    if (uris.isEmpty || !mounted) return;
    for (final u in uris) {
      AnalysisQueue.instance.add(u, bowlerId: bowler?.id, sessionId: store.openSession?.id, label: bowler?.alias ?? '');
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${uris.length} clip${uris.length == 1 ? '' : 's'} queued. Results appear in History as each one finishes.')));
  }

  /// The quick clip check, a few seconds after import (UX add, F arm check, TC-16, TC-17). A clip that would
  /// be rejected anyway stops here; a doubtful one can still be analysed.
  Future<bool> _quickCheck(String uri) async {
    final st = store.settings;
    showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
            content: Row(children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 16),
          Expanded(child: Text('Checking the clip…')),
        ])));
    Map<String, dynamic> c;
    try {
      c = await Pipeline.instance.quickCheck(uri);
    } catch (_) {
      c = {'ok': true};
    }
    if (!mounted) return false;
    Navigator.pop(context);
    final problems = clipProblems(c, st, rightArm: bowler?.arm != Arm.left);
    if (problems.isEmpty) return true;
    final blocking = problems.any((p) => p.$1);
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(blocking ? "This clip can't be measured" : 'Check this clip'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final p in problems)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(p.$2, style: const TextStyle(height: 1.4)),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Choose another clip')),
          if (!blocking) TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Analyse anyway')),
        ],
      ),
    );
    return go ?? false;
  }

  /// The pipeline measures the right arm only, so a left-arm bowler would get the wrong arm's number (A2).
  static bool _leftArm(Bowler? b) => b?.arm == Arm.left;

  /// Left-arm (not measurable yet), or consent missing or overdue for its yearly review.
  static bool _blocked(Bowler? b) => _leftArm(b) || (b != null && !b.canRecord);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([store, store.analyzeBowler]), builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final p = Pipeline.instance;
    final b = bowler;
    final open = store.openSession;
    return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 24), children: [
      const Text('Analyze a delivery', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.ink900)),
      const SizedBox(height: 16),
      const Eyebrow('Bowler'),
      const SizedBox(height: 6),
      InkWell(
        onTap: _pick,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: C.paper300)),
          child: Row(children: [
            if (b != null) BowlerAvatar(b, size: 34) else const Icon(Icons.person_add_alt, color: C.ink500),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(b?.alias ?? 'Choose a bowler', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.ink900)),
                Text(b == null ? 'Only bowlers with consent can be recorded' : '${b.armLabel} ${b.styleLabel}',
                    style: const TextStyle(fontSize: 12, color: C.ink500)),
              ]),
            ),
            Text(b == null ? 'Choose' : 'Change', style: const TextStyle(fontSize: 13, color: C.ink700)),
          ]),
        ),
      ),
      if (_leftArm(b))
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.block, size: 16, color: C.ochre),
            SizedBox(width: 6),
            Expanded(
              child: Text(
                  "movx can't measure left-arm bowlers yet: it would measure the wrong arm. Choose a right-arm bowler.",
                  style: TextStyle(fontSize: 12.5, color: C.ochre, height: 1.4)),
            ),
          ]),
        ),
      if (b != null && b.recordBlock != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.block, size: 16, color: C.ochre),
            const SizedBox(width: 6),
            Expanded(child: Text(b.recordBlock!, style: const TextStyle(fontSize: 12.5, color: C.ochre, height: 1.4))),
          ]),
        ),
      const SizedBox(height: 8),
      Row(children: [
        const Icon(Icons.event_note_outlined, size: 16, color: C.ink500),
        const SizedBox(width: 6),
        Expanded(
          child: Text(open == null ? 'Not in a session' : 'Session: ${sessionTitle(open)}',
              style: const TextStyle(fontSize: 12.5, color: C.ink700)),
        ),
        if (open == null)
          TextButton(onPressed: () => startSessionSheet(context), child: const Text('Start session')),
      ]),
      const SizedBox(height: 12),
      const _FramingGuide(),
      const SizedBox(height: 16),
      const _Check(Icons.swap_horiz, 'Side-on', 'Phone square to the run-up, on the bowling-arm side'),
      const _Check(Icons.accessibility_new, 'Whole bowler in frame', 'From arm horizontal to well after release'),
      const _Check(Icons.speed, '240 fps', 'Recorded in the app or the phone\'s slow-motion mode. Import the original file, not a WhatsApp copy'),
      const _Check(Icons.back_hand_outlined, 'Right-arm bowlers', 'Left-arm actions are not supported yet'),
      const SizedBox(height: 20),
      FilledButton.icon(onPressed: _blocked(b) ? null : () => _go(p.recordVideo), icon: const Icon(Icons.fiber_manual_record), label: const Text('Record')),
      const SizedBox(height: 10),
      OutlinedButton.icon(onPressed: _blocked(b) ? null : () => _go(p.pickVideo), icon: const Icon(Icons.video_library_outlined), label: const Text('Import from gallery')),
      if (!kIsWeb)
        TextButton.icon(
            onPressed: _blocked(b) ? null : _batch, icon: const Icon(Icons.library_add_outlined, size: 18), label: const Text('Import several clips')),
      const QueueCard(),
      const SizedBox(height: 4),
      TextButton.icon(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LearnScreen())),
        icon: const Icon(Icons.photo_camera_outlined, size: 18),
        label: const Text('How to film'),
        style: TextButton.styleFrom(foregroundColor: C.ink700, minimumSize: const Size.fromHeight(44)),
      ),
      const DemoButton(),
    ]);
  }
}

/// What the quick check found, worded for the coach: (blocks the clip, text). Blocking ones would be rejected
/// by the full analysis anyway; the rest are worth a second look.
List<(bool, String)> clipProblems(Map<String, dynamic> c, ScreeningSettings st, {bool rightArm = true}) {
  if (c['ok'] == false) {
    return [(true, c['code'] == 'cant_open' ? "This video can't be opened. ${Reason.of('cant_open').tip}" : 'The clip could not be checked.')];
  }
  final out = <(bool, String)>[];
  final fps = (c['captureFps'] as num?)?.toDouble();
  if (fps != null && fps < st.minFps) {
    out.add((true, 'It was filmed at ${fps.round()} fps; movx needs slow motion. ${Reason.of('low_capture_fps').tip}'));
  }
  final ms = (c['durationMs'] as num?)?.toInt();
  final play = (c['playFps'] as num?)?.toDouble();
  if (ms != null && play != null && ms * play / 1000 < 60) {
    out.add((true, 'It is only ${(ms * play / 1000).round()} frames long. ${Reason.of('too_short').tip}'));
  }
  if (c['bowlerFound'] == false) out.add((false, 'No bowler was seen in the frames checked. ${Reason.of('no_bowler').tip}'));
  final near = c['nearArm'] as String?;
  if (near != null && near != 'unsure' && (near == 'right') != rightArm) {
    out.add((false, 'The bowling arm looks like the far arm: film from the bowling-arm side so the elbow is not hidden.'));
  }
  return out;
}

/// Clips in the queue: the one running with its progress, waiting ones, and ones that couldn't be measured.
class QueueCard extends StatelessWidget {
  const QueueCard({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AnalysisQueue.instance,
        builder: (context, _) {
          final q = AnalysisQueue.instance;
          final jobs = q.visible;
          if (jobs.isEmpty) return const SizedBox.shrink();
          final p = Pipeline.instance;
          return Container(
            margin: const EdgeInsets.only(top: 16),
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.card), border: Border.all(color: C.paper300)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Eyebrow('Analysis queue · ${q.waiting} waiting'),
              for (final j in jobs)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProcessingScreen(job: j))),
                  leading: switch (j.state) {
                    JobState.running => SizedBox(
                        width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, value: p.fraction > 0 ? p.fraction : null)),
                    JobState.waiting => const Icon(Icons.schedule, size: 20, color: C.ink500),
                    JobState.done => const Icon(Icons.check_circle_outline, size: 20, color: C.turf),
                    _ => const Icon(Icons.error_outline, size: 20, color: C.ochre),
                  },
                  title: Text(j.label.isEmpty ? 'Clip' : j.label, style: TS.small.copyWith(color: C.ink900)),
                  subtitle: Text(
                      switch (j.state) {
                        JobState.running => p.stage,
                        JobState.waiting => 'Waiting',
                        JobState.done => 'Done, in History',
                        _ => Reason.labelOf(j.code),
                      },
                      style: TS.caption),
                  trailing: j.finished
                      ? IconButton(tooltip: 'Clear', icon: const Icon(Icons.close, size: 18), onPressed: () => q.dismiss(j))
                      : null,
                ),
            ]),
          );
        },
      );
}

class _Check extends StatelessWidget {
  const _Check(this.icon, this.title, this.body);
  final IconData icon;
  final String title, body;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper200))),
        child: Row(children: [
          Icon(icon, size: 20, color: C.leather700),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 14, color: C.ink900, fontWeight: FontWeight.w600)),
              Text(body, style: const TextStyle(fontSize: 12, color: C.ink500)),
            ]),
          ),
        ]),
      );
}

/// A small side-on framing sketch: camera perpendicular to the run-up.
class _FramingGuide extends StatelessWidget {
  const _FramingGuide();
  @override
  Widget build(BuildContext context) => Container(
        height: 120,
        decoration: BoxDecoration(color: C.film, borderRadius: BorderRadius.circular(4)),
        child: CustomPaint(painter: _GuidePainter(), size: const Size(double.infinity, 120)),
      );
}

class _GuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final line = Paint()
      ..color = C.paper300.withValues(alpha: 0.5)
      ..strokeWidth = 1.5;
    final y = s.height * 0.35;
    canvas.drawLine(Offset(24, y), Offset(s.width - 24, y), line);
    final tp = TextPainter(
        text: const TextSpan(text: 'run-up to crease', style: TextStyle(color: C.paper100, fontSize: 11)),
        textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(canvas, Offset(24, y - 18));
    final cam = Offset(s.width / 2, s.height * 0.82);
    canvas.drawLine(cam, Offset(s.width / 2, y + 6), Paint()
      ..color = C.ink300
      ..strokeWidth = 1.5);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: cam, width: 30, height: 16), const Radius.circular(3)),
        Paint()..color = C.ink300);
    final t2 = TextPainter(
        text: const TextSpan(text: 'phone, 90° to the run-up', style: TextStyle(color: C.ink300, fontSize: 11)),
        textDirection: TextDirection.ltr)
      ..layout();
    t2.paint(canvas, Offset(s.width / 2 + 24, cam.dy - 7));
  }

  @override
  bool shouldRepaint(_GuidePainter old) => false;
}

/// Named stages while the phone works (FR6, FR14), then the result or a rejection (FR13). The coach can
/// leave at any time: the clip keeps going in the queue and its result lands in History.
class ProcessingScreen extends StatefulWidget {
  const ProcessingScreen({super.key, required this.job});
  final Job job;
  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen> {
  final q = AnalysisQueue.instance;
  final p = Pipeline.instance;
  Job get j => widget.job;
  static const stages = ['Finding the bowler', 'Finding the delivery', 'Measuring the delivery', 'Finding AH and BR'];
  static const labels = ['Finding the bowler', 'Finding the delivery', 'Tracking the bowling arm', 'Marking arm horizontal and release'];
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    q.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void dispose() {
    q.removeListener(_changed);
    super.dispose();
  }

  Future<void> _changed() async {
    if (!mounted) return;
    if (j.state == JobState.done && j.resultId != null && !_opening) {
      _opening = true;
      final a = await p.load(j.resultId!);
      if (!mounted) return;
      if (a == null) return Navigator.pop(context);
      if (!j.demo) q.dismiss(j);
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ResultScreen(analysis: a, fresh: true)));
      return;
    }
    if (!q.jobs.contains(j)) {
      Navigator.pop(context); // cancelled
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final failed = j.state == JobState.rejected || j.state == JobState.failed;
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped && failed) q.dismiss(j);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(failed ? 'Measurement unavailable' : 'Processing')),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: failed ? _rejected() : _progress(),
        ),
      ),
    );
  }

  Widget _progress() {
    final running = j.state == JobState.running;
    final current = running ? stages.indexOf(p.stage) : -1;
    final ahead = q.jobs.takeWhile((x) => x != j).where((x) => !x.finished).length;
    final secs = !running || p.started == null ? 0 : DateTime.now().difference(p.started!).inSeconds;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          running
              ? (kIsWeb
                  ? 'Working on the movx dev server. Keep this tab open.'
                  : 'Working on the phone, nothing is uploaded. You can record the next delivery meanwhile.')
              : 'Waiting: $ahead clip${ahead == 1 ? '' : 's'} ahead of this one.',
          style: const TextStyle(color: C.ink700)),
      const SizedBox(height: 20),
      for (var i = 0; i < labels.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i < current ? Icons.check_circle : (i == current ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                size: 20, color: i < current ? C.turf : (i == current ? C.leather700 : C.ink300)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(labels[i], style: TextStyle(fontSize: 15, color: i <= current ? C.ink900 : C.ink500)),
                if (i == current && p.fraction > 0 && p.fraction < 1) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: p.fraction, color: C.leather700, backgroundColor: C.paper200),
                ],
              ]),
            ),
          ]),
        ),
      const Spacer(),
      if (running)
        Text('${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')} elapsed',
            textAlign: TextAlign.center, style: const TextStyle(color: C.ink500, fontFamily: 'monospace')),
      const SizedBox(height: 12),
      if (!j.demo && !kIsWeb) ...[
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Record the next delivery')),
        const SizedBox(height: 8),
      ],
      OutlinedButton(onPressed: () => q.cancel(j), child: Text(running ? 'Cancel' : 'Remove from queue')),
    ]);
  }

  Widget _rejected() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.error_outline, size: 40, color: C.ochre),
        const SizedBox(height: 12),
        Text(j.message ?? 'Something went wrong.', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: C.ink900)),
        const SizedBox(height: 8),
        if (j.fix != null) Text(j.fix!, style: const TextStyle(color: C.ink700, height: 1.5)),
        if (j.state == JobState.rejected) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.videocam_outlined, size: 20, color: C.ink700),
              const SizedBox(width: 10),
              Expanded(child: Text('Next time: ${Reason.of(j.code).tip}', style: const TextStyle(color: C.ink700, height: 1.45))),
            ]),
          ),
        ],
        if (j.detail != null)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Details for the team', style: TextStyle(fontSize: 13, color: C.ink500)),
              children: [SelectableText(j.detail!, style: const TextStyle(color: C.ink500, fontSize: 12, fontFamily: 'monospace'))],
            ),
          ),
        if (j.state == JobState.failed)
          const Text('This is a bug, not a problem with your clip. Please share this message with the team.',
              style: TextStyle(color: C.ink700, height: 1.5)),
        const Spacer(),
        FilledButton(
            onPressed: () {
              q.dismiss(j);
              Navigator.pop(context);
            },
            child: const Text('Try another clip')),
      ]);
}
