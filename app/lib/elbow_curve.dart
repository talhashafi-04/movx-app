import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'elbow.dart';
import 'theme.dart';

/// Elbow angle over the delivery, AH to BR shaded, the most bent frame and release marked,
/// and a dashed line 15 deg above the most bent angle: release above that line means an
/// extension over the reference.
class ElbowCurve extends StatelessWidget {
  const ElbowCurve(this.e, {super.key, this.height = 190});
  final Extension e;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _CurvePainter(e)),
      );
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.e);
  final Extension e;

  static const _left = 34.0, _right = 8.0, _top = 10.0, _bottom = 22.0;

  @override
  void paint(Canvas canvas, Size size) {
    // Show AH - 20 .. BR + 20, inside the measured window.
    final last = e.start + e.theta.length - 1;
    final f0 = math.max(e.start, e.ah - 20), f1 = math.min(last, e.br + 20);
    if (f1 <= f0) return;
    final pts = <int, double>{};
    for (var f = f0; f <= f1; f++) {
      final t = e.at(f);
      if (t != null) pts[f] = t;
    }
    if (pts.isEmpty) return;
    var lo = pts.values.reduce(math.min), hi = pts.values.reduce(math.max);
    if (e.thetaMin != null) hi = math.max(hi, e.thetaMin! + Elbow.reference);
    lo = (lo / 10).floorToDouble() * 10 - 5;
    hi = math.min(185, (hi / 10).ceilToDouble() * 10 + 5);
    final w = size.width - _left - _right, h = size.height - _top - _bottom;
    double x(num f) => _left + (f - f0) / (f1 - f0) * w;
    double y(double t) => _top + (hi - t) / (hi - lo) * h;

    final text = TextStyle(fontSize: 10, color: C.ink500, fontFamily: 'monospace');
    void label(String s, Offset at, {bool right = false, Color? color}) {
      final tp = TextPainter(text: TextSpan(text: s, style: text.copyWith(color: color)), textDirection: TextDirection.ltr)
        ..layout();
      tp.paint(canvas, right ? at - Offset(tp.width, 0) : at);
    }

    // AH..BR band
    canvas.drawRect(Rect.fromLTRB(x(e.ah), _top, x(e.br), _top + h), Paint()..color = C.paper200);
    // gridlines every 10 deg
    final grid = Paint()
      ..color = C.paper300
      ..strokeWidth = 0.6;
    final step = hi - lo > 60 ? 20.0 : 10.0;
    for (var t = (lo / step).ceilToDouble() * step; t <= hi; t += step) {
      canvas.drawLine(Offset(_left, y(t)), Offset(_left + w, y(t)), grid);
      label('${t.round()}°', Offset(_left - 4, y(t) - 6), right: true);
    }
    // AH / BR markers
    final mark = Paint()
      ..color = C.ink500
      ..strokeWidth = 1;
    for (final (f, s) in [(e.ah, 'AH'), (e.br, 'BR')]) {
      canvas.drawLine(Offset(x(f), _top), Offset(x(f), _top + h), mark);
      label(s, Offset(x(f) - 7, _top + h + 6), color: C.ink900);
    }
    // the reference line: most bent angle + 15
    if (e.thetaMin != null) {
      final ry = y(e.thetaMin! + Elbow.reference);
      final dash = Paint()
        ..color = C.ochre
        ..strokeWidth = 1.2;
      for (var xx = x(e.ah); xx < x(e.br); xx += 6) {
        canvas.drawLine(Offset(xx, ry), Offset(math.min(xx + 3, x(e.br)), ry), dash);
      }
      label('+${Elbow.reference.round()}°', Offset(x(e.ah) + 3, ry - 13), color: C.ochre);
    }
    // the curve, broken where the arm is missing
    final line = Paint()
      ..color = C.ink900
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    var open = false;
    for (var f = f0; f <= f1; f++) {
      final t = pts[f];
      if (t == null) {
        open = false;
        continue;
      }
      if (open) {
        path.lineTo(x(f), y(t));
      } else {
        path.moveTo(x(f), y(t));
        open = true;
      }
    }
    canvas.drawPath(path, line);
    // most bent frame and release
    if (e.tMin != null && e.thetaMin != null) {
      canvas.drawCircle(Offset(x(e.tMin!), y(e.thetaMin!)), 4, Paint()..color = C.willow);
      label('${e.thetaMin!.round()}°', Offset(x(e.tMin!) - 10, y(e.thetaMin!) + 6), color: C.ink900);
    }
    if (e.thetaBr != null) {
      canvas.drawCircle(Offset(x(e.br), y(e.thetaBr!)), 4, Paint()..color = C.ink900);
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) => old.e != e;
}
