import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';

/// The movx "Joint" mark: shoulder, elbow and wrist as pose points, with the angle at the elbow.
/// Same geometry as tool/make_brand.py (100-unit grid, 10-unit strokes, round caps).
class JointMark extends StatelessWidget {
  const JointMark({super.key, this.size = 32, this.ink = C.ink900, this.joint = C.joint, this.arc = true});
  final double size;
  final Color ink;
  final Color joint;

  /// The angle arc. Leave it off below about 40 px, where it blurs into the arms.
  final bool arc;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _JointPainter(ink, joint, arc && size >= 40));
}

class _JointPainter extends CustomPainter {
  _JointPainter(this.ink, this.joint, this.arc);
  final Color ink, joint;
  final bool arc;

  static const jx = 50.0, jy = 73.0, half = 33.0, arm = 60.0, gap = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    final a = half * math.pi / 180;
    final stroke = Paint()
      ..color = ink
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    for (final (sign, knob) in [(-1.0, 8.5), (1.0, 7.5)]) {
      final e = Offset(jx + sign * arm * math.sin(a), jy - arm * math.cos(a));
      canvas.drawLine(Offset(jx + sign * gap * math.sin(a), jy - gap * math.cos(a)), e, stroke);
      canvas.drawCircle(e, knob, Paint()..color = ink);
    }
    if (arc) {
      const r = 23.0, s = 31 * math.pi / 180;
      canvas.drawArc(Rect.fromCircle(center: const Offset(jx, jy), radius: r), -math.pi / 2 - s, 2 * s, false,
          Paint()
            ..color = joint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6
            ..strokeCap = StrokeCap.round);
    }
    canvas.drawCircle(const Offset(jx, jy), 10, Paint()..color = joint);
  }

  @override
  bool shouldRepaint(_JointPainter old) => old.ink != ink || old.joint != joint || old.arc != arc;
}

/// "movx" with the joint dot tucked under the v, plus the mark in front when [withMark].
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.height = 28, this.color = C.ink900, this.withMark = true});
  final double height;
  final Color color;
  final bool withMark;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: height, fontWeight: FontWeight.w700, color: color, height: 1, letterSpacing: -0.2);
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
      if (withMark) ...[JointMark(size: height * 1.25, ink: color, arc: height * 1.25 >= 40), SizedBox(width: height * 0.35)],
      CustomPaint(foregroundPainter: _VDot(style), child: Text('movx', style: style)),
    ]);
  }
}

class _VDot extends CustomPainter {
  _VDot(this.style);
  final TextStyle style;
  @override
  void paint(Canvas canvas, Size size) {
    final tp = TextPainter(text: TextSpan(text: 'movx', style: style), textDirection: TextDirection.ltr)..layout();
    final x0 = tp.getOffsetForCaret(const TextPosition(offset: 2), Rect.zero).dx;
    final x1 = tp.getOffsetForCaret(const TextPosition(offset: 3), Rect.zero).dx;
    final base = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    final r = style.fontSize! * 0.075;
    canvas.drawCircle(Offset((x0 + x1) / 2, base - r * 0.6), r, Paint()..color = C.joint);
  }

  @override
  bool shouldRepaint(_VDot old) => old.style != style;
}
