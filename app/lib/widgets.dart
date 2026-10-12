import 'package:flutter/material.dart';

import 'pipeline.dart';
import 'theme.dart';

const _edges = [
  [5, 7], [7, 9], [6, 8], [8, 10], [5, 6], [5, 11], [6, 12], [11, 12],
  [11, 13], [13, 15], [12, 14], [14, 16], [0, 1], [0, 2], [1, 3], [2, 4],
];
const _bowlingArm = {6, 8, 10};
const _armEdges = {'6-8', '8-10'};
const jointNames = {6: 'Shoulder', 8: 'Elbow', 10: 'Wrist'};

/// One frame of the delivery window with the bowler's skeleton drawn over it (FR15).
class PoseFrame extends StatelessWidget {
  const PoseFrame({super.key, required this.a, required this.frame, this.skeleton = true, this.labels = false, this.tag});
  final Analysis a;
  final int frame;
  final bool skeleton;
  final bool labels;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: a.width / a.height,
      child: Container(
        color: C.film,
        child: Stack(fit: StackFit.expand, children: [
          Image(image: a.frameImage(frame), fit: BoxFit.fill, gaplessPlayback: true),
          if (skeleton)
            CustomPaint(painter: SkeletonPainter(a.keypoints(frame), a.width.toDouble(), a.height.toDouble(), labels)),
          if (tag != null)
            Positioned(
              left: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                color: C.ink900.withValues(alpha: 0.75),
                child: Text(tag!, style: const TextStyle(color: C.paper50, fontSize: 12, fontFamily: 'monospace')),
              ),
            ),
        ]),
      ),
    );
  }
}

class SkeletonPainter extends CustomPainter {
  SkeletonPainter(this.k, this.w, this.h, this.labels);
  final List<double?>? k;
  final double w, h;
  final bool labels;
  static const minConf = 0.3;

  @override
  void paint(Canvas canvas, Size size) {
    final kp = k;
    if (kp == null) return;
    final sx = size.width / w, sy = size.height / h;
    Offset? pt(int i) {
      final x = kp[3 * i], y = kp[3 * i + 1], c = kp[3 * i + 2];
      if (x == null || y == null || c == null || c < minConf) return null;
      return Offset(x * sx, y * sy);
    }

    final body = Paint()
      ..color = C.paper50.withValues(alpha: 0.85)
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final arm = Paint()
      ..color = C.willow
      ..strokeWidth = 3.6
      ..strokeCap = StrokeCap.round;
    for (final e in _edges) {
      final a = pt(e[0]), b = pt(e[1]);
      if (a != null && b != null) canvas.drawLine(a, b, _armEdges.contains('${e[0]}-${e[1]}') ? arm : body);
    }
    for (var i = 0; i < 17; i++) {
      final p = pt(i);
      if (p == null) continue;
      final isArm = _bowlingArm.contains(i);
      canvas.drawCircle(p, isArm ? 4.5 : 3, Paint()..color = isArm ? C.willow : C.paper50);
      if (labels && jointNames.containsKey(i)) {
        final tp = TextPainter(
          text: TextSpan(
              text: jointNames[i],
              style: const TextStyle(color: C.paper50, fontSize: 11, backgroundColor: Color(0xAA1F1A16))),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, p + const Offset(7, -7));
      }
    }
  }

  @override
  bool shouldRepaint(SkeletonPainter old) => old.k != k || old.labels != labels;
}

/// Status word with a coloured dot, shown by word and colour (not colour alone).
class StatusPill extends StatelessWidget {
  const StatusPill(this.ok, {super.key, this.good = 'Confident', this.bad = 'Check'});
  final bool ok;
  final String good, bad;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(ok ? Icons.check_circle : Icons.error_outline, size: 15, color: ok ? C.turf : C.ochre),
        const SizedBox(width: 4),
        Text(ok ? good : bad, style: TextStyle(fontSize: 13, color: ok ? C.turf : C.ochre)),
      ]);
}

