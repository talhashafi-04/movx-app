import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:movx/elbow.dart';

/// Shoulder, elbow, wrist for a given elbow angle, as one frame of 17 x (x, y, conf).
List<double?> frame(double deg) {
  final k = List<double?>.filled(51, null);
  final t = deg * math.pi / 180;
  void put(int i, double x, double y) => k
    ..[3 * i] = x
    ..[3 * i + 1] = y
    ..[3 * i + 2] = 0.9;
  put(Elbow.shoulder, 100 + 50, 200);
  put(Elbow.elbow, 100, 200);
  put(Elbow.wrist, 100 + 50 * math.cos(t), 200 + 50 * math.sin(t));
  return k;
}

void main() {
  test('angle: straight, right angle, missing point', () {
    expect(Elbow.angle(frame(180)), closeTo(180, 1e-9));
    expect(Elbow.angle(frame(90)), closeTo(90, 1e-9));
    expect(Elbow.angle(List<double?>.filled(51, null)), isNull);
  });

  // Same known answers as tests/test_elbow_angle.py (TC-10) in the pipeline repo.
  test('TC-10: BR 170, minimum 158 inside the window -> 12', () {
    final e = Elbow.extension([175, 165, 160, 158, 161, 166, 170, 178], 1, 2, 7);
    expect(e.value, closeTo(12, 1e-9));
    expect(e.tMin, 4);
    expect(e.thetaBr, 170);
  });

  test('minimum at AH gives BR minus AH', () {
    expect(Elbow.extension([150, 152, 160, 171], 1, 1, 4).value, closeTo(21, 1e-9));
  });

  test('frames outside the window are ignored; window can start mid-clip', () {
    expect(Elbow.extension([100, 160, 165, 170, 90], 1, 2, 4).value, closeTo(10, 1e-9));
    expect(Elbow.extension([100, 160, 165, 170, 90], 101, 102, 104).value, closeTo(10, 1e-9));
  });

  test('bad window, missing frame and a keypoint jump are not measured', () {
    expect(Elbow.extension([1, 2, 3], 1, 3, 2).measured, isFalse);
    expect(Elbow.extension([1, 2, 3], 1, 1, 4).measured, isFalse);
    final gap = Elbow.extension([160, null, 165], 1, 1, 3);
    expect(gap.measured, isFalse);
    expect(gap.problem, contains('1 of the 3'));
    final jump = Elbow.extension([160, 120, 165], 1, 1, 3);
    expect(jump.measured, isFalse);
    expect(jump.jump, closeTo(45, 1e-9));
    expect(Elbow.extension([160, 140, 165], 1, 1, 3).measured, isTrue);
  });

  // Same clips the Python reference measured (server/make_parity_fixtures.py): angle and extension must match.
  test('parity with the Python elbow angle on synthetic clips', () {
    final clips = jsonDecode(File('test/fixtures/elbow_parity.json').readAsStringSync()) as List;
    expect(clips, isNotEmpty);
    for (final c in clips.cast<Map<String, dynamic>>()) {
      final k = (c['keypoints'] as List).map((v) => (v as num?)?.toDouble()).toList();
      final theta = [for (var f = 0; f < k.length ~/ 51; f++) Elbow.angle(k.sublist(51 * f, 51 * f + 51))];
      final py = (c['theta'] as List).map((v) => (v as num?)?.toDouble()).toList();
      expect(theta.length, py.length);
      for (var f = 0; f < theta.length; f++) {
        if (py[f] == null) {
          expect(theta[f], isNull, reason: 'clip ${c['clip']} frame $f');
        } else {
          expect(theta[f], closeTo(py[f]!, 1e-4), reason: 'clip ${c['clip']} frame $f');
        }
      }
      final e = Elbow.extension(theta, c['start'] as int, c['ah'] as int, c['br'] as int);
      expect(e.value, closeTo((c['extension'] as num).toDouble(), 1e-4), reason: 'clip ${c['clip']}');
    }
  });
}
