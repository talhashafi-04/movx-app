import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../demo.dart';
import '../pipeline.dart';
import '../reasons.dart';
import '../role_widgets.dart';
import '../store.dart';
import '../theme.dart';
import 'result.dart';
import 'sessions.dart';

/// Capture setup: record in the app at 240 fps, or import a clip (FR1, FR2, FR4).
class AnalyzeScreen extends StatefulWidget {
  const AnalyzeScreen({super.key});
  @override
  State<AnalyzeScreen> createState() => _AnalyzeScreenState();
}

class _AnalyzeScreenState extends State<AnalyzeScreen> {
  String pass2 = Store.instance.settings.pass2Model;
  final store = Store.instance;

  Bowler? get bowler => store.bowler(store.analyzeBowler.value);

  Future<void> _pick() async {
    final b = await pickBowler(context, needConsent: true, current: bowler?.id);
    if (b != null) store.analyzeBowler.value = b.id;
  }

  Future<void> _go(Future<String?> Function() source) async {
    if (bowler == null) {
      await _pick();
      if (bowler == null || !mounted) return;
    }
    if (_leftArm(bowler)) return;
    final uri = await source();
    if (uri == null || !mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ProcessingScreen(uri: uri, pass2Model: pass2, bowlerId: bowler?.id, sessionId: store.openSession?.id)));
  }

  /// The pipeline measures the right arm only, so a left-arm bowler would get the wrong arm's number (A2).
  static bool _leftArm(Bowler? b) => b?.arm == Arm.left;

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
      FilledButton.icon(onPressed: _leftArm(b) ? null : () => _go(p.recordVideo), icon: const Icon(Icons.fiber_manual_record), label: const Text('Record')),
      const SizedBox(height: 10),
      OutlinedButton.icon(onPressed: _leftArm(b) ? null : () => _go(p.pickVideo), icon: const Icon(Icons.video_library_outlined), label: const Text('Import from gallery')),
      const SizedBox(height: 4),
      TextButton.icon(
        onPressed: () => Demo.run(context),
        icon: const Icon(Icons.movie_outlined, size: 18),
        label: const Text('Try the demo clip'),
        style: TextButton.styleFrom(foregroundColor: C.ink700, minimumSize: const Size.fromHeight(44)),
      ),
      const Text('A labelled test delivery that ships with the app, so you can see a full run and check it against the answer.',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
      const SizedBox(height: 24),
      const Eyebrow('Analysis mode'),
      const SizedBox(height: 4),
      RadioGroup<String>(
        groupValue: pass2,
        onChanged: (v) => setState(() => pass2 = v!),
        child: Column(children: [
          for (final e in Pipeline.pass2Models.entries)
            RadioListTile<String>(value: e.key, title: Text(e.value, style: const TextStyle(fontSize: 14)), contentPadding: EdgeInsets.zero, dense: true),
        ]),
      ),
      const Text('Accurate takes a few minutes on most phones. Quick is good for a first look.',
          style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
    ]);
  }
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
        text: const TextSpan(text: 'run-up  →  crease', style: TextStyle(color: C.paper100, fontSize: 11)),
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

/// Named stages while the phone works (FR6, FR14), then the result or a rejection (FR13).
class ProcessingScreen extends StatefulWidget {
  const ProcessingScreen(
      {super.key, required this.uri, required this.pass2Model, this.bowlerId, this.sessionId, this.demo = false});
  final String uri;

  /// The bundled demo clip: the result is kept out of the squad, lists and uploads.
  final bool demo;
  final String pass2Model;
  final String? bowlerId, sessionId;
  @override
  State<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends State<ProcessingScreen> {
  final p = Pipeline.instance;
  static const stages = ['Finding the bowler', 'Finding the delivery', 'Measuring the delivery', 'Finding AH and BR'];
  static const labels = ['Finding the bowler', 'Finding the delivery', 'Tracking the bowling arm', 'Marking arm horizontal and release'];

  @override
  void initState() {
    super.initState();
    p.addListener(_changed);
    final st = Store.instance.settings;
    // Everything the result belongs to is written with it, in one save on the phone (A3).
    p.analyze(widget.uri, pass2Model: widget.pass2Model, meta: widget.demo
        ? {'coachId': Demo.coachId, 'source': 'Demo clip', 'demo': Demo.tag(), ..._policy(st)}
        : {'coachId': Store.instance.account?.id, 'bowlerId': widget.bowlerId, 'sessionId': widget.sessionId, ..._policy(st)});
  }

  /// The thresholds the result is judged with (FR-M5-03) and the policy version (FR-M13-01).
  static Map<String, Object?> _policy(ScreeningSettings st) =>
      {'minScore': st.minScore, 'maxSpread': st.maxSpread, 'policyVersion': st.version, 'policy': st.gates};

  @override
  void dispose() {
    p.removeListener(_changed);
    super.dispose();
  }

  Future<void> _changed() async {
    if (!mounted) return;
    if (p.state == RunState.done && p.runId != null) {
      final a = await p.finished();
      if (!mounted || a == null) return;
      if (widget.demo) {
        await Demo.replaced(a.id);
      } else {
        // The coach chose to upload every delivery after analysis (their standing confirmation, FR-M7-02).
        final b = Store.instance.bowler(widget.bowlerId);
        if (Store.instance.autoUpload && b != null && b.consent) await Store.instance.upload(a);
      }
      if (!mounted) return;
      p.reset();
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ResultScreen(analysis: a, fresh: true)));
      return;
    }
    if (p.state == RunState.cancelled) {
      p.reset();
      Navigator.pop(context);
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final current = stages.indexOf(p.stage);
    final failed = p.state == RunState.rejected || p.state == RunState.failed;
    return PopScope(
      canPop: failed,
      child: Scaffold(
        appBar: AppBar(title: Text(failed ? 'Measurement unavailable' : 'Processing'), automaticallyImplyLeading: failed),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: failed ? _rejected() : _progress(current),
        ),
      ),
    );
  }

  Widget _progress(int current) {
    final secs = p.started == null ? 0 : DateTime.now().difference(p.started!).inSeconds;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text(kIsWeb ? 'Working on the movx dev server. Keep this tab open.' : 'Working on the phone. You can wait here; nothing is uploaded.', style: TextStyle(color: C.ink700)),
      const SizedBox(height: 20),
      for (var i = 0; i < stages.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Icon(
              i < current ? Icons.check_circle : (i == current ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              color: i < current ? C.turf : (i == current ? C.leather700 : C.ink300),
              size: 22,
            ),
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
      Text('${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')} elapsed',
          textAlign: TextAlign.center, style: const TextStyle(color: C.ink500, fontFamily: 'monospace')),
      const SizedBox(height: 12),
      OutlinedButton(onPressed: p.cancel, child: const Text('Cancel')),
    ]);
  }

  Widget _rejected() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.error_outline, size: 40, color: C.ochre),
        const SizedBox(height: 12),
        Text(p.message ?? 'Something went wrong.', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: C.ink900)),
        const SizedBox(height: 8),
        if (p.fix != null) Text(p.fix!, style: const TextStyle(color: C.ink700, height: 1.5)),
        if (p.state == RunState.rejected) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.videocam_outlined, size: 20, color: C.ink700),
              const SizedBox(width: 10),
              Expanded(child: Text('Next time: ${Reason.of(p.code).tip}', style: const TextStyle(color: C.ink700, height: 1.45))),
            ]),
          ),
        ],
        if (p.detail != null)
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Details for the team', style: TextStyle(fontSize: 13, color: C.ink500)),
              children: [SelectableText(p.detail!, style: const TextStyle(color: C.ink500, fontSize: 12, fontFamily: 'monospace'))],
            ),
          ),
        if (p.state == RunState.failed)
          const Text('This is a bug, not a problem with your clip. Please share this message with the team.',
              style: TextStyle(color: C.ink700, height: 1.5)),
        const Spacer(),
        FilledButton(
            onPressed: () {
              p.reset();
              Navigator.pop(context);
            },
            child: const Text('Try another clip')),
      ]);
}
