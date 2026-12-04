import 'package:flutter/material.dart';

import '../elbow.dart';
import '../elbow_curve.dart';
import '../pipeline.dart';
import '../store.dart';
import '../role_widgets.dart';
import '../theme.dart';
import '../widgets.dart';

/// Two deliveries of one bowler side by side: AH stills, BR stills, and the numbers (UC4).
class CompareScreen extends StatelessWidget {
  const CompareScreen({super.key, required this.first, required this.second});
  final Analysis first, second;

  @override
  Widget build(BuildContext context) {
    final pair = [first, second];
    Widget stills(String name, String short, int Function(Analysis) frame, bool Function(Analysis) ok) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeading(name, eyebrow: short),
            const SizedBox(height: 8),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var i = 0; i < 2; i++) ...[
                if (i == 1) const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    GestureDetector(
                      onTap: () => Navigator.push(context,
                          MaterialPageRoute(builder: (_) => FrameViewer(a: pair[i], frame: frame(pair[i]), title: name))),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: PoseFrame(a: pair[i], frame: frame(pair[i]), tag: (f) => '$short $f'),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(shortDate(pair[i].createdAt), style: const TextStyle(fontSize: 12, color: C.ink500)),
                    StatusPill(ok(pair[i])),
                  ]),
                ),
              ],
            ]),
          ],
        );

    String ms(Analysis a) => '${a.ahToBrMs} ms';
    String ext(Analysis a) => a.measurement?.label ?? 'Not measured';
    // Extension from two pose models isn't comparable, so only like with like is plotted (FR-M4-06).
    final sameModel = first.poseModel == second.poseModel;
    final hidden = Store.instance.settings.visualOnly && Store.instance.account?.role != Role.admin;
    final maxJump = Store.instance.settings.maxJump;
    final xa = Elbow.measure(first, first.ah, first.br, maxJump: maxJump),
        xb = Elbow.measure(second, second.ah, second.br, maxJump: maxJump);
    return Scaffold(
      appBar: AppBar(title: const Text('Compare deliveries')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Eyebrow(first.bowler),
        const SizedBox(height: 12),
        stills('Arm horizontal', 'AH', (a) => a.ah, (a) => a.ahConfident),
        const SizedBox(height: 24),
        stills('Ball release', 'BR', (a) => a.br, (a) => a.brConfident),
        const SizedBox(height: 24),
        const SectionHeading('Elbow angle, AH to BR', eyebrow: 'Curves'),
        const SizedBox(height: 8),
        if (sameModel) ...[
          CompareCurve(xa, xb),
          const SizedBox(height: 4),
          Row(children: [
            for (final (c, d) in [(CompareCurve.olderColor, first.createdAt), (CompareCurve.newerColor, second.createdAt)]) ...[
              Container(width: 14, height: 3, color: c),
              const SizedBox(width: 6),
              Text(shortDate(d), style: const TextStyle(fontSize: 12, color: C.ink700)),
              const SizedBox(width: 16),
            ],
          ]),
          const SizedBox(height: 4),
          const Text('Time is stretched so both deliveries run from AH (0%) to BR (100%).',
              style: TextStyle(fontSize: 11, color: C.ink500, height: 1.35)),
        ] else
          Text('These deliveries were measured with different pose models (${first.poseModel} and ${second.poseModel}), so their angles '
              'aren\'t compared.', style: const TextStyle(fontSize: 12.5, color: C.ink700, height: 1.4)),
        const SizedBox(height: 24),
        const SectionHeading('Side by side', eyebrow: 'Numbers'),
        const SizedBox(height: 8),
        _table([
          ('', shortDate(first.createdAt), shortDate(second.createdAt)),
          if (!hidden && sameModel) ('Elbow extension', ext(first), ext(second)),
          if (!hidden && sameModel) ('Verdict', first.measurement?.verdict.label ?? '–', second.measurement?.verdict.label ?? '–'),
          ('AH to BR', '${first.br - first.ah} frames', '${second.br - second.ah} frames'),
          ('Time', ms(first), ms(second)),
          ('AH confidence', '${(first.ahScore * 100).round()}%', '${(second.ahScore * 100).round()}%'),
          ('BR confidence', '${(first.brScore * 100).round()}%', '${(second.brScore * 100).round()}%'),
          ('Corrected', first.corrected ? 'Yes' : 'No', second.corrected ? 'Yes' : 'No'),
        ]),
        const SizedBox(height: 20),
        const Text(disclaimer, style: TextStyle(fontSize: 11, color: C.ink500, height: 1.4)),
      ]),
    );
  }

  Widget _table(List<(String, String, String)> rows) => Column(children: [
        for (final (i, r) in rows.indexed)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.paper200))),
            child: Row(children: [
              Expanded(flex: 4, child: Text(r.$1, style: const TextStyle(fontSize: 13, color: C.ink700))),
              for (final v in [r.$2, r.$3])
                Expanded(
                    flex: 3,
                    child: Text(v,
                        style: TextStyle(
                            fontSize: 13,
                            color: i == 0 ? C.ink500 : C.ink900,
                            fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w400))),
            ]),
          ),
      ]);
}
