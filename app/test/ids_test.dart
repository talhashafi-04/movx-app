import 'package:flutter_test/flutter_test.dart';
import 'package:movx/ids.dart';
import 'package:movx/pipeline.dart';
import 'package:movx/store.dart';

void main() {
  test('TC-24: delivery ids are UUIDv7, unique within the same second, and sort by time', () {
    final t = DateTime.utc(2026, 12, 4, 9, 30);
    final ids = {for (var i = 0; i < 1000; i++) uuidV7(t)};
    expect(ids.length, 1000);
    final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    expect(ids.every(re.hasMatch), isTrue);
    expect(int.parse(ids.first.replaceAll('-', '').substring(0, 12), radix: 16), t.millisecondsSinceEpoch);
    expect(uuidV7(t).compareTo(uuidV7(t.add(const Duration(milliseconds: 1)))), lessThan(0));
    expect(RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(ids.first), isTrue, reason: 'the team server accepts it');
  });

  test('Decision 7: unreviewed results are judged with today\'s thresholds, reviewed ones keep theirs', () {
    final st = Store.instance.settings
      ..minScore = 0.2
      ..maxSpread = 5;
    Map<String, dynamic> j({bool reviewed = false}) => {
          'id': 'x', 'ah': 10, 'br': 30, 'ahScore': 0.9, 'brScore': 0.9, 'ahSpread': 4, 'brSpread': 3,
          'minScore': 0.5, 'maxSpread': 2, if (reviewed) 'reviewedAt': 1,
        };
    expect(Analysis(j()).needsCheck, isFalse);
    expect(Analysis(j()).maxSpread, 5);
    expect(Analysis(j(reviewed: true)).needsCheck, isTrue);
    st.maxSpread = 3;
    expect(Analysis(j()).needsCheck, isTrue);
  });
}
