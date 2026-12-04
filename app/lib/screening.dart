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
  ScreeningSet._(this.all, this.measured, this.unconfirmed, this.model, this.earlier);

  /// A screening needs at least this many measured deliveries.
  static const target = 6;

  /// Only the latest this many deliveries count, so an old delivery doesn't count forever and a change in
  /// the action shows up (features review). Older ones stay in the trend.
  static const window = 12;

  /// [all]: the deliveries in the set; [measured]: those with a trusted extension; [unconfirmed]: measured
  /// but still Check with no confirmed frames, so left out until someone confirms AH and BR.
  final List<Analysis> all, measured, unconfirmed;
  final String model;

  /// Deliveries with this model older than the latest [window], not counted.
  final int earlier;

  /// [deliveries] newest first.
  static ScreeningSet of(List<Analysis> deliveries) {
    final model = deliveries.isEmpty ? '' : deliveries.first.poseModel;
    final same = deliveries.where((a) => a.poseModel == model).toList();
    final latest = same.take(window).toList();
    final withValue = latest.where((a) => a.measurement?.measured ?? false).toList();
    return ScreeningSet._(latest, withValue.where((a) => !a.unconfirmed).toList(),
        withValue.where((a) => a.unconfirmed).toList(), model, same.length - latest.length);
  }

  int get reach => measured.where((a) => a.measurement!.verdict == Verdict.lookCloser).length;

  /// Couldn't be measured at all (Can't tell without a value), not counting [unconfirmed].
  int get unmeasured => all.length - measured.length - unconfirmed.length;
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

  String get _toConfirm =>
      unconfirmed.length == 1 ? '1 needs its frames confirmed' : '${unconfirmed.length} need their frames confirmed';

  /// The bowler-level sentence.
  String get summary {
    if (measured.isEmpty) {
      return unconfirmed.isEmpty
          ? 'No measured deliveries yet.'
          : 'No measured deliveries yet; $_toConfirm.';
    }
    final m = measured.length;
    final s = '$reach of $m measured deliver${m == 1 ? 'y reaches' : 'ies reach'} the 15° screening line';
    final extra = [
      if (unconfirmed.isNotEmpty) _toConfirm,
      if (unmeasured > 0) '$unmeasured couldn\'t be measured',
    ];
    return extra.isEmpty ? '$s.' : '$s; ${extra.join(', ')}.';
  }
}
