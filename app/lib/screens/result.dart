import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../pipeline.dart';
import '../theme.dart';
import '../widgets.dart';
import 'replay.dart';
import 'sessions.dart';

/// V1 result: AH and BR frames side by side (FR18), confidence (FR12), one-frame nudges (FR19).
class ResultScreen extends StatefulWidget {
  const ResultScreen({super.key, required this.analysis, this.fresh = false});
  final Analysis analysis;
  final bool fresh;
  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  Analysis get a => widget.analysis;
  late int ah = a.ah, br = a.br;
  bool get dirty => ah != a.ah || br != a.br;

  Future<void> _save() async {
    await a.correct(ah: ah, br: br);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Correction saved')));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this delivery?'),
        content: const Text('The saved frames and results are removed from this phone. This can\'t be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await a.delete();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _rename() async {
    final ctl = TextEditingController(text: a.bowler);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Bowler name'),
        content: TextField(controller: ctl, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. p6 or a name')),
        actions: [TextButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Save'))],
      ),
    );
    if (name == null) return;
    a.json['bowler'] = name;
    await a.save();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Screening result'), actions: [
        IconButton(onPressed: _rename, icon: const Icon(Icons.person_outline), tooltip: 'Bowler name'),
        IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline), tooltip: 'Delete'),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Eyebrow(a.bowler.isEmpty ? a.source : a.bowler),
        const SizedBox(height: 4),
        Text(dateLabel(a.createdAt), style: const TextStyle(color: C.ink500, fontSize: 12)),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: _event('Arm horizontal', 'AH', ah, a.ahConfident, (v) => setState(() => ah = v))),
          const SizedBox(width: 12),
          Expanded(child: _event('Ball release', 'BR', br, a.brConfident, (v) => setState(() => br = v))),
        ]),
        const SizedBox(height: 12),
        Text('Arm horizontal to release took ${((br - ah) / 240 * 1000).round()} ms.', style: const TextStyle(color: C.ink700)),
        if (!a.ahConfident || !a.brConfident) ...[
          const SizedBox(height: 4),
          const Text('Marked "Check": look at the frame and nudge it with the arrows if it\'s off.',
              style: TextStyle(fontSize: 12, color: C.ink500, height: 1.4)),
        ],
        if (dirty) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: _save, child: const Text('Save correction')),
        ] else if (a.corrected) ...[
          const SizedBox(height: 8),
          const Text('You corrected these frames by hand.',
              style: TextStyle(fontSize: 12, color: C.ink500)),
        ],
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
        const Text(disclaimer, style: TextStyle(fontSize: 11, color: C.ink500, height: 1.4)),
      ]),
    );
  }

  Widget _event(String name, String short, int frame, bool confident, ValueChanged<int> set) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      GestureDetector(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FrameViewer(a: a, frame: frame, title: name))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Stack(children: [
            PoseFrame(a: a, frame: frame, tag: (f) => '$short $f'),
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
        Expanded(
            child: Text('$frame',
                textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'monospace', fontSize: 16, color: C.ink900))),
        IconButton(
            onPressed: frame < a.windowEnd ? () => set(frame + 1) : null,
            icon: const Icon(Icons.chevron_right),
            tooltip: '$short one frame later'),
      ]),
    ]);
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
        _row('AH / BR frame', '${a.ah} / ${a.br} (${a.br - a.ah} frames apart at 240 fps)'),
        if (a.corrected) _row('Detected', 'AH ${a.detectedAh}, BR ${a.detectedBr}'),
        _row('Clip', '${a.frameCount} frames'),
        _row('Delivery window', 'frames ${a.windowStart} to ${a.windowEnd}'),
        _row('Event confidence', 'AH ${(a.ahScore * 100).round()}%, BR ${(a.brScore * 100).round()}%'),
        _row('Model agreement', 'AH within ${a.ahSpread}, BR within ${a.brSpread} frames'),
        _row('Scan model', '${a.json['pass1Model']} on ${a.json['pass1Accelerator']}'),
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
