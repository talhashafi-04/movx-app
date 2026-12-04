import 'dart:math' as math;

import 'elbow.dart';
import 'pipeline.dart';
import 'store.dart';

/// The screening verdict on one delivery (FR-M5-06). Words, not a pass or fail: movx is a 2D screening
/// estimate, not a ruling.
enum Verdict {
  /// The whole error band is below the 15° line.
  clear('Clear', 'The whole error band is below the 15° screening line.'),

  /// The estimate is below the line but its band reaches it: worth a closer look.
  lookCloser('Look closer', 'The estimate is below the 15° screening line, but its error band reaches it.'),

  /// The estimate itself is at or over the line (Talha, 2026-12-04): still a screening estimate, not a
  /// ruling, and worth a lab test if it repeats.
  aboveLine('Above the line', 'The estimate is at or over the 15° screening line. This is a screening estimate, not a ruling.'),

  /// The arm couldn't be measured on this clip, or the error band is too wide to call.
  cantTell("Can't tell", "The bowling arm couldn't be measured on this clip, or the estimate is too uncertain.");

  const Verdict(this.label, this.meaning);
  final String label, meaning;

  /// Counted as reaching the 15° line in the screening set and on Home.
  bool get reaches => this == lookCloser || this == aboveLine;
}

/// One delivery's 2D elbow extension, stored with the delivery (FR-M4-05, A4) so lists, trends, compare,
/// uploads and the admin views all see the same number.
class Measurement {
  Measurement(this.json);
  final Map<String, dynamic> json;

  static const method2d = '2d';

  /// Bump when the measurement code changes, so stored measurements are recomputed.
  static const algorithm = 'elbow-2d-4'; // 3: band wider than maxBand -> Can't tell; 4: Above the line

  String get deliveryId => json['deliveryId'] as String;
  int get ah => json['ah'] as int;
  int get br => json['br'] as int;
  double? get value => (json['value'] as num?)?.toDouble();
  double? get bandLo => (json['bandLo'] as num?)?.toDouble();
  double? get bandHi => (json['bandHi'] as num?)?.toDouble();
  double? get thetaBr => (json['thetaBr'] as num?)?.toDouble();
  double? get thetaMin => (json['thetaMin'] as num?)?.toDouble();
  int? get tMin => json['tMin'] as int?;
  double? get jump => (json['jump'] as num?)?.toDouble();
  String? get problem => json['problem'] as String?;
  Verdict get verdict => Verdict.values.byName(json['verdict'] as String? ?? 'cantTell');
  String get poseModel => json['poseModel'] as String? ?? '';
  bool get measured => value != null;

  /// "4.9°" or "4.9° (3.1 to 6.0)".
  String get label {
    if (!measured) return 'Not measurable';
    final v = '${value!.toStringAsFixed(1)}°';
    if (bandLo == null || bandHi == null || (bandHi! - bandLo!) < 0.05) return v;
    return '$v (${bandLo!.toStringAsFixed(1)} to ${bandHi!.toStringAsFixed(1)})';
  }

  /// Still matches the delivery: same frames, the current algorithm and, on this phone's own deliveries, the
  /// current policy, since bandFrames, maxJump and maxBand set the band and verdict (architecture review).
  /// A server copy without keypoints can't be measured again here, so it keeps the server's measurement.
  bool fits(Analysis a) =>
      ah == a.ah &&
      br == a.br &&
      json['algorithm'] == algorithm &&
      (a.remote || json['policyVersion'] == Store.instance.settings.version);

  /// Measures [a] (which must carry its keypoints) at its current AH and BR, or at [ah] and [br] while the
  /// coach is still nudging them.
  static Measurement of(Analysis a, {ScreeningSettings? policy, int? ah, int? br}) {
    final p = policy ?? Store.instance.settings;
    final fah = ah ?? a.ah, fbr = br ?? a.br;
    final theta = Elbow.series(a);
    final x = Elbow.extension(theta, a.windowStart, fah, fbr, maxJump: p.maxJump);
    double? lo, hi;
    if (x.measured) {
      // The error band: the same measurement with AH and BR each moved by up to [bandFrames] frames, since the
      // event frames are typically 1 to 3 frames off on held-out clips.
      lo = hi = x.value;
      final k = p.bandFrames;
      for (var da = -k; da <= k; da++) {
        for (var db = -k; db <= k; db++) {
          final y = Elbow.extension(theta, a.windowStart, fah + da, fbr + db, maxJump: p.maxJump);
          if (!y.measured) continue;
          lo = math.min(lo!, y.value!);
          hi = math.max(hi!, y.value!);
        }
      }
    }
    // FR-M5-06: a band wider than the policy allows is too uncertain to call either way.
    final width = x.measured ? hi! - lo! : 0.0;
    final tooWide = width > p.maxBand;
    final verdict = !x.measured || tooWide
        ? Verdict.cantTell
        : x.value! >= Elbow.reference
            ? Verdict.aboveLine
            : hi! < Elbow.reference
                ? Verdict.clear
                : Verdict.lookCloser;
    final models = a.json['models'] as Map?;
    return Measurement({
      'deliveryId': a.id,
      'method': method2d,
      'algorithm': algorithm,
      'ah': fah,
      'br': fbr,
      'value': x.value,
      'bandLo': lo,
      'bandHi': hi,
      'thetaBr': x.thetaBr,
      'thetaMin': x.thetaMin,
      'tMin': x.tMin,
      'jump': x.jump,
      'problem': x.problem ??
          (tooWide
              ? 'Too uncertain: moving AH or BR by ${p.bandFrames} frame${p.bandFrames == 1 ? '' : 's'} changes the '
                  'extension by ${width.toStringAsFixed(1)}°, more than ${p.maxBand.toStringAsFixed(0)}°.'
              : null),
      'verdict': verdict.name,
      'poseModel': a.json['pass2Model'] ?? '',
      'poseModelSha': models?[a.json['pass2Model']],
      'policyVersion': p.version,
      'appVersion': appVersion,
      'computedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }
}

/// Keeps every delivery's stored measurement in step with its frames (A4). It lives in the phone database,
/// not result.json, so it never races the pipeline's own write (A3); a missing or stale one is computed on
/// load, which also fills in deliveries from before 1.13.
class MeasurementService {
  MeasurementService._();
  static final instance = MeasurementService._();

  /// Attaches the stored measurement to each row, computing the missing or stale ones.
  Future<void> attach(List<Analysis> rows) async {
    final p = Pipeline.instance;
    final stored = await p.db.measurements();
    for (final a in rows) {
      final m = stored[a.id];
      if (m != null && Measurement(m).fits(a)) {
        a.json['measurement'] = m;
      } else if (!a.remote) {
        await refresh(a);
        // An uploaded delivery measured again (new policy or algorithm): the server copy follows.
        if (m != null && a.json['sync'] == 'uploaded') await Store.instance.outbox.enqueue('measurement', a.id, flush: false);
      }
    }
  }

  /// Measures [a] again (after a correction or review) and stores it.
  Future<Measurement?> refresh(Analysis a) async {
    final full = await a.full();
    if (!full.hasKeypoints) return null;
    final m = Measurement.of(full);
    a.json['measurement'] = m.json;
    if (!a.remote) await Pipeline.instance.db.putMeasurement(m.json);
    return m;
  }
}
