import 'measurement.dart';
import 'pipeline.dart';
import 'store.dart';

/// Delivery types a coach can tag (F1), by bowling style.
const deliveryTypes = {
  Style.pace: ['Stock', 'Bouncer', 'Yorker', 'Slower ball'],
  Style.spin: ['Stock', 'Quicker one', 'Arm ball', 'Variation'],
};

/// "Screen this bowler" (F1): a per-bowler answer from several deliveries. The answer counts deliveries,
/// "N of M measured deliveries reach the 15° line", because the ICC and ECB judge each delivery on its own
/// (ECB Reg. 3.7); the median and spread are context only. Only deliveries measured with one pose model count.
class ScreeningSet {
  ScreeningSet._(this.all, this.measured, this.model);

  /// A screening needs at least this many measured deliveries.
  static const target = 6;

  final List<Analysis> all, measured;
  final String model;

  static ScreeningSet of(List<Analysis> deliveries) {
    final model = deliveries.isEmpty ? '' : deliveries.first.poseModel;
    final same = deliveries.where((a) => a.poseModel == model).toList();
    return ScreeningSet._(same, same.where((a) => a.measurement?.measured ?? false).toList(), model);
  }

  int get reach => measured.where((a) => a.measurement!.verdict == Verdict.lookCloser).length;
  int get unmeasured => all.length - measured.length;
  bool get complete => measured.length >= target;

  /// Measured deliveries per tagged type ("Untagged" for the rest).
  Map<String, int> get byType {
    final out = <String, int>{};
    for (final a in measured) {
      final t = a.deliveryType ?? 'Untagged';
      out[t] = (out[t] ?? 0) + 1;
    }
    return out;
  }

  List<double> get _sorted => measured.map((a) => a.measurement!.value!).toList()..sort();

  double? get median {
    final v = _sorted;
    if (v.isEmpty) return null;
    return v.length.isOdd ? v[v.length ~/ 2] : (v[v.length ~/ 2 - 1] + v[v.length ~/ 2]) / 2;
  }

  /// Lowest and highest extension.
  (double, double)? get range {
    final v = _sorted;
    return v.isEmpty ? null : (v.first, v.last);
  }

  /// The bowler-level sentence.
  String get summary {
    if (measured.isEmpty) return 'No measured deliveries yet.';
    final m = measured.length;
    final s = '$reach of $m measured deliver${m == 1 ? 'y reaches' : 'ies reach'} the 15° screening line';
    return unmeasured > 0 ? '$s; $unmeasured couldn\'t be measured.' : '$s.';
  }
}
