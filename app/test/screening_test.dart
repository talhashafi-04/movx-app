import 'package:flutter_test/flutter_test.dart';
import 'package:movx/pipeline.dart';
import 'package:movx/screening.dart';
import 'package:movx/screens/analyze.dart';
import 'package:movx/store.dart';

Analysis d(String id, double? value, {String verdict = 'clear', String model = 'x', String? type}) => Analysis({
      'id': id, 'version': 2, 'createdAt': 0, 'ah': 10, 'br': 20, 'pass2Model': model, 'deliveryType': ?type,
      'ahScore': 0.9, 'brScore': 0.9, 'ahSpread': 0, 'brSpread': 0,
      'measurement': {'deliveryId': id, 'ah': 10, 'br': 20, 'algorithm': 'elbow-2d-2', 'value': value,
          'verdict': value == null ? 'cantTell' : verdict},
    });

void main() {
  test('F1: the bowler-level answer counts deliveries reaching the line, same pose model only', () {
    final set = ScreeningSet.of([
      d('a', 6, type: 'Stock'), d('b', 9, type: 'Stock'), d('c', 14, verdict: 'lookCloser', type: 'Bouncer'),
      d('d', 18, verdict: 'lookCloser'), d('e', null), d('f', 5), d('g', 7), d('old', 30, verdict: 'lookCloser', model: 'other'),
    ]);
    expect(set.measured.length, 6);
    expect(set.complete, isTrue);
    expect(set.reach, 2);
    expect(set.unmeasured, 1);
    expect(set.median, closeTo(8, 1e-9));
    expect(set.range, (5.0, 18.0));
    expect(set.byType, {'Stock': 2, 'Bouncer': 1, 'Untagged': 3});
    expect(set.summary, "2 of 6 measured deliveries reach the 15° screening line; 1 couldn't be measured.");
    expect(ScreeningSet.of([]).summary, 'No measured deliveries yet.');
  });

  test('TC-16/17: the quick check blocks what would be rejected and warns on the rest', () {
    final st = ScreeningSettings();
    expect(clipProblems({'ok': true}, st), isEmpty);
    expect(clipProblems({'ok': true, 'captureFps': 240.0, 'durationMs': 4000, 'playFps': 30.0, 'bowlerFound': true, 'nearArm': 'right'}, st),
        isEmpty);
    final slow = clipProblems({'ok': true, 'captureFps': 30.0}, st);
    expect(slow.single.$1, isTrue);
    expect(clipProblems({'ok': true, 'durationMs': 1000, 'playFps': 30.0}, st).single.$1, isTrue); // 30 frames
    final far = clipProblems({'ok': true, 'bowlerFound': false, 'nearArm': 'left'}, st);
    expect(far.length, 2);
    expect(far.every((p) => !p.$1), isTrue);
    expect(clipProblems({'ok': false, 'code': 'cant_open'}, st).single.$1, isTrue);
  });

  test('FR-M10-02: the consent record round-trips and the yearly review comes due', () {
    final b = Bowler(id: 'b', alias: 'J', under18: true, consent: true, consentAt: DateTime.now().subtract(const Duration(days: 400)),
        consentBy: 'guardian', guardianName: 'P', childAgrees: true, consentResearch: true);
    final c = Bowler.fromJson(b.toJson());
    expect([c.consentBy, c.guardianName, c.childAgrees, c.consentResearch], ['guardian', 'P', true, true]);
    expect(c.consentReviewDue, isTrue);
    c.consentReviewedAt = DateTime.now();
    expect(c.consentReviewDue, isFalse);
  });
}
