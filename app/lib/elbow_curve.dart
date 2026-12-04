import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'elbow.dart';
import 'theme.dart';

/// Elbow angle over the delivery, AH to BR shaded, the most bent frame and release marked,
/// and a dashed line 15 deg above the most bent angle: release above that line means an
/// extension over the reference.
class ElbowCurve extends StatelessWidget {
  const ElbowCurve(this.e, {super.key, this.height = 190, this.showReference = true});
  final Extension e;
  final double height;

  /// Off in visual-only mode, where coaches see the curve but no 15° line (FR-M5-08).
  final bool showReference;

  @override
  Widget build(BuildContext context) => Semantics(
        label: e.measured
            ? 'Elbow angle curve. Most bent ${e.thetaMin!.round()} degrees at frame ${e.tMin}, '
                '${e.thetaBr!.round()} degrees at release${showReference ? ', ${e.value!.toStringAsFixed(1)} degrees of extension' : ''}.'
            : 'Elbow angle curve. ${e.problem ?? ''}',
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _CurvePainter(e, showReference)),
        ),
      );
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.e, this.showReference);
  final Extension e;
  final bool showReference;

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
    if (showReference && e.thetaMin != null) hi = math.max(hi, e.thetaMin! + Elbow.reference);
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
    if (showReference && e.thetaMin != null) {
      final ry = y(e.thetaMin! + Elbow.reference);
      final dash = Paint()
        ..color = C.ink500
        ..strokeWidth = 1.2;
      for (var xx = x(e.ah); xx < x(e.br); xx += 6) {
        canvas.drawLine(Offset(xx, ry), Offset(math.min(xx + 3, x(e.br)), ry), dash);
      }
      label('+${Elbow.reference.round()}°', Offset(x(e.ah) + 3, ry - 13), color: C.ink500);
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
  bool shouldRepaint(_CurvePainter old) => old.e != e || old.showReference != showReference;
}

/// Two deliveries' elbow angle on one plot, time rescaled so 0% is AH and 100% is BR (features review), so
/// a slower or faster action still lines up phase by phase.
class CompareCurve extends StatelessWidget {
  const CompareCurve(this.older, this.newer, {super.key, this.height = 180});
  final Extension older, newer;
  final double height;

  static const olderColor = C.ink300, newerColor = C.ink900;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _ComparePainter(older, newer)),
      );
}

class _ComparePainter extends CustomPainter {
  _ComparePainter(this.a, this.b);
  final Extension a, b;
  static const _left = 34.0, _right = 8.0, _top = 10.0, _bottom = 22.0;

  List<Offset> _norm(Extension e) => [
        for (var f = e.ah; f <= e.br; f++)
          if (e.at(f) case final t?) Offset(e.br == e.ah ? 0 : (f - e.ah) / (e.br - e.ah), t),
      ];

  @override
  void paint(Canvas canvas, Size size) {
    final pa = _norm(a), pb = _norm(b);
    final all = [...pa, ...pb];
    if (all.isEmpty) return;
    var lo = all.map((p) => p.dy).reduce(math.min), hi = all.map((p) => p.dy).reduce(math.max);
    lo = (lo / 10).floor() * 10 - 5;
    hi = (hi / 10).ceil() * 10 + 5;
    final w = size.width - _left - _right, h = size.height - _top - _bottom;
    double x(double t) => _left + w * t;
    double y(double v) => _top + h * (1 - (v - lo) / (hi - lo));
    void label(String s, Offset at, {Color color = C.ink500}) {
      final tp = TextPainter(
          text: TextSpan(text: s, style: TextStyle(fontSize: 10, color: color)), textDirection: TextDirection.ltr)
        ..layout();
      tp.paint(canvas, at);
    }

    final grid = Paint()
      ..color = C.paper300
      ..strokeWidth = 1;
    for (final v in [lo, (lo + hi) / 2, hi]) {
      canvas.drawLine(Offset(_left, y(v)), Offset(_left + w, y(v)), grid);
      label('${v.round()}°', Offset(0, y(v) - 6));
    }
    for (final (t, s) in [(0.0, 'AH'), (0.5, '50%'), (1.0, 'BR')]) {
      label(s, Offset(x(t) - (t == 1.0 ? 14 : t == 0 ? 0 : 9), _top + h + 6), color: C.ink900);
    }
    void line(List<Offset> pts, Color color, double width) {
      if (pts.length < 2) return;
      final path = Path()..moveTo(x(pts.first.dx), y(pts.first.dy));
      for (final p in pts.skip(1)) {
        path.lineTo(x(p.dx), y(p.dy));
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = width);
    }

    line(pa, CompareCurve.olderColor, 2);
    line(pb, CompareCurve.newerColor, 2.2);
  }

  @override
  bool shouldRepaint(_ComparePainter old) => old.a != a || old.b != b;
}
