import 'dart:math' as math;

import 'pipeline.dart';

/// Elbow angle and elbow extension of the bowling (right) arm, from the saved 2D keypoints.
///
/// Same definition as src/elbow_angle.py in the pipeline repo (report Sec. 2.8 / 5.8):
/// the elbow angle is the angle at the elbow between elbow->shoulder and elbow->wrist
/// (180 = straight arm), and
///
///     E = theta(BR) - min over AH <= t <= BR of theta(t)
class Elbow {
  static const shoulder = 6, elbow = 8, wrist = 10;

  /// Reference line drawn on the result (the ICC tolerance). movx is a screening estimate, not a ruling.
  static const reference = 15.0;

  /// A jump bigger than this between two neighbouring 240 fps frames is a keypoint glitch, not the arm.
  /// On the 84 labelled clips the median largest jump in [AH, BR] is 5.7 deg and the 90th percentile 15.6;
  /// the clips over 30 are the ones whose arm keypoints fail (e.g. p3 122402 gives 112 deg).
  static const maxJump = 30.0;

  /// Angle in degrees at the elbow for one frame's 17 x (x, y, conf); null when a point is missing.
  static double? angle(List<double?>? k) {
    if (k == null) return null;
    final sx = k[3 * shoulder], sy = k[3 * shoulder + 1];
    final ex = k[3 * elbow], ey = k[3 * elbow + 1];
    final wx = k[3 * wrist], wy = k[3 * wrist + 1];
    if (sx == null || sy == null || ex == null || ey == null || wx == null || wy == null) return null;
    return angleOf(sx - ex, sy - ey, wx - ex, wy - ey);
  }

  /// Angle between vectors u and v, in degrees; null when either has zero length.
  static double? angleOf(double ux, double uy, double vx, double vy) {
    final nu = math.sqrt(ux * ux + uy * uy), nv = math.sqrt(vx * vx + vy * vy);
    if (nu == 0 || nv == 0) return null;
    final c = ((ux * vx + uy * vy) / (nu * nv)).clamp(-1.0, 1.0);
    return math.acos(c) * 180 / math.pi;
  }

  /// theta for every frame of the delivery window, index 0 = windowStart.
  static List<double?> series(Analysis a) =>
      [for (var f = a.windowStart; f <= a.windowEnd; f++) angle(a.keypoints(f))];

  static Extension measure(Analysis a, int ah, int br, {double maxJump = maxJump}) =>
      extension(series(a), a.windowStart, ah, br, maxJump: maxJump);

  /// [theta] starts at absolute frame [start]; [ah] and [br] are absolute 1-based frames.
  static Extension extension(List<double?> theta, int start, int ah, int br, {double maxJump = maxJump}) {
    final i0 = ah - start, i1 = br - start;
    if (i0 < 0 || i1 >= theta.length || i0 > i1) {
      return Extension._(theta, start, ah, br, problem: 'AH and BR must be inside the measured frames, AH first.');
    }
    final win = theta.sublist(i0, i1 + 1);
    final missing = win.where((t) => t == null).length;
    if (missing > 0) {
      return Extension._(theta, start, ah, br,
          problem: 'The bowling arm wasn\'t found on $missing of the ${win.length} frames from AH to BR.');
    }
    final w = win.cast<double>();
    var jump = 0.0;
    for (var i = 1; i < w.length; i++) {
      jump = math.max(jump, (w[i] - w[i - 1]).abs());
    }
    if (jump > maxJump) {
      return Extension._(theta, start, ah, br,
          jump: jump,
          problem: 'The arm points jump by ${jump.round()}° between two frames, so the angle can\'t be trusted.');
    }
    var iMin = 0;
    for (var i = 1; i < w.length; i++) {
      if (w[i] < w[iMin]) iMin = i;
    }
    return Extension._(theta, start, ah, br,
        value: w.last - w[iMin], thetaBr: w.last, thetaMin: w[iMin], tMin: ah + iMin, jump: jump);
  }
}

class Extension {
  Extension._(this.theta, this.start, this.ah, this.br,
      {this.value, this.thetaBr, this.thetaMin, this.tMin, this.jump, this.problem});

  /// Elbow angle per window frame (index 0 = [start]).
  final List<double?> theta;
  final int start, ah, br;

  /// Extension in degrees; null when the clip can't be measured ([problem] says why).
  final double? value;
  final double? thetaBr, thetaMin;

  /// Absolute frame of the most bent elbow in [AH, BR].
  final int? tMin;

  /// Largest change of the angle between two neighbouring frames in [AH, BR].
  final double? jump;
  final String? problem;

  bool get measured => value != null;
  bool get overReference => (value ?? 0) > Elbow.reference;
  double? at(int frame) => frame - start >= 0 && frame - start < theta.length ? theta[frame - start] : null;
}
