import 'package:flutter_test/flutter_test.dart';
import 'package:movx/measurement.dart';
import 'package:movx/pipeline.dart';
import 'package:movx/reasons.dart';
import 'package:movx/result_json.dart';
import 'package:movx/store.dart';

import 'elbow_test.dart' show frame;

/// A delivery whose elbow angle per frame is [theta], window starting at frame 1.
Analysis withAngles(List<double> theta, {required int ah, required int br}) => Analysis({
      'id': 'd1',
      'version': 2,
      'createdAt': 0,
      'frameCount': theta.length,
      'width': 640,
      'height': 480,
      'windowStart': 1,
      'windowEnd': theta.length,
      'ah': ah,
      'br': br,
      'ahScore': 0.9,
      'brScore': 0.9,
      'ahSpread': 0,
      'brSpread': 0,
      'pass2Model': 'm.tflite',
      'models': {'m.tflite': 'abc'},
      'keypoints': [for (final t in theta) ...frame(t)],
    });

void main() {
  final policy = ScreeningSettings()..maxBand = 15;

  test('measurement: value, error band from AH and BR one frame off, verdict', () {
    // Minimum 158 at frame 4, release 170 at frame 7 -> 12. The band moves BR to 6 (166) or 8 (178).
    final a = withAngles([175, 165, 160, 158, 161, 166, 170, 178, 179], ah: 2, br: 7);
    final m = Measurement.of(a, policy: policy);
    expect(m.value, closeTo(12, 1e-6));
    expect(m.bandLo, closeTo(8, 1e-6));
    expect(m.bandHi, closeTo(20, 1e-6));
    // 12 is below 15, but the band reaches it, so this is a closer look, not clear.
    expect(m.verdict, Verdict.lookCloser);
    expect(m.json['poseModelSha'], 'abc');
    expect(m.json['algorithm'], Measurement.algorithm);
    expect(m.fits(a), isTrue);
  });

  test('an estimate at or over 15 is Above the line, not Look closer', () {
    final a = withAngles([175, 165, 160, 150, 155, 160, 168, 170, 171], ah: 2, br: 7);
    final m = Measurement.of(a, policy: policy);
    expect(m.value, closeTo(18, 1e-6));
    expect(m.verdict, Verdict.aboveLine);
    expect(m.verdict.reaches, isTrue);
    expect(Verdict.clear.reaches, isFalse);
  });

  test('FR-M5-06: a band wider than maxBand is cant tell, too uncertain', () {
    final a = withAngles([175, 165, 160, 158, 161, 166, 170, 178, 179], ah: 2, br: 7);
    final m = Measurement.of(a, policy: ScreeningSettings()..maxBand = 10); // the band is 12 wide
    expect(m.value, closeTo(12, 1e-6));
    expect(m.verdict, Verdict.cantTell);
    expect(m.problem, contains('Too uncertain'));
  });

  test('a band wholly below 15 is clear; an unmeasurable arm is cant tell', () {
    final flat = withAngles([160, 160, 161, 162, 163, 164, 165, 166, 166], ah: 2, br: 7);
    expect(Measurement.of(flat, policy: policy).verdict, Verdict.clear);
    final none = withAngles([160, 160, 161, 162, 163, 164, 165, 166, 166], ah: 7, br: 2);
    final m = Measurement.of(none, policy: policy);
    expect(m.verdict, Verdict.cantTell);
    expect(m.label, 'Not measurable');
  });

  test('a stored measurement goes stale when AH or BR is corrected', () {
    final a = withAngles([175, 165, 160, 158, 161, 166, 170, 178, 179], ah: 2, br: 7);
    final m = Measurement.of(a, policy: policy);
    a.json['correctedBr'] = 8;
    expect(m.fits(a), isFalse);
    expect(Measurement.of(a, policy: policy).value, closeTo(20, 1e-6));
  });

  test('band frames 0 gives no band', () {
    final a = withAngles([175, 165, 160, 158, 161, 166, 170, 178, 179], ah: 2, br: 7);
    final m = Measurement.of(a, policy: ScreeningSettings()..bandFrames = 0);
    expect(m.bandLo, m.bandHi);
    expect(m.label, '12.0°');
  });

  test('A13: a v1 result.json reads as v2 with the old defaults', () {
    final j = ResultJson.read({'id': 'x', 'createdAt': 0, 'ah': 1, 'br': 2});
    expect(j['version'], ResultJson.current);
    expect(j['fps'], 240.0);
    expect(j['fpsAssumed'], false);
    expect(j['models'], isEmpty);
    // A v2 file is left alone.
    final v2 = {'version': 2, 'fps': 120.0};
    expect(ResultJson.read(v2), {'version': 2, 'fps': 120.0});
  });

  test('every reason code the phone sends has its own label and tip', () {
    const codes = ['cant_open', 'low_capture_fps', 'too_short', 'no_bowler', 'no_delivery', 'bowler_lost', 'arm_not_visible',
        'not_slow_motion', 'failed'];
    for (final c in codes) {
      expect(Reason.of(c).label, isNot('Other'), reason: c);
    }
    expect(Reason.of('something_new').label, 'Other');
  });
}
