import 'api.dart';
import 'measurement.dart';
import 'pipeline.dart';
import 'reasons.dart';
import 'store.dart';

/// The admin views' data (A11). The screens ask one interface; whether the answer comes from the team server
/// or from this phone (no server) is decided once, in [Store.team], instead of in every method.
abstract class TeamData {
  /// Every delivery the admin looks after. [review] is flagged, unreviewed or reviewed, as on the server.
  Future<List<Analysis>> deliveries({String? review});
  Future<List<Bowler>> bowlers();

  /// Counts for the admin overview, in the server's shape (OverviewOut).
  Future<Map<String, dynamic>> overview();

  /// Recent changes from the audit log.
  Future<List<Map<String, dynamic>>> activity({int limit = 60});

  /// The admin confirms AH and BR and sorts the clip (UC5). Updates [a] in place.
  Future<void> review(Analysis a, {required int ah, required int br, required String bin});

  /// Confirmed labels as CSV, the same columns everywhere (data/labels.csv's frame columns plus the measurement).
  Future<String> labelsCsv();
}

class ServerTeamData implements TeamData {
  ServerTeamData(this.api);
  final Api api;

  @override
  Future<List<Analysis>> deliveries({String? review}) async =>
      (await api.deliveries(review: review, limit: 1000)).map((j) => Analysis(j, remote: true)).toList();

  @override
  Future<List<Bowler>> bowlers() async => (await api.bowlers()).map(Bowler.fromJson).toList();

  @override
  Future<Map<String, dynamic>> overview() => api.overview();

  @override
  Future<List<Map<String, dynamic>>> activity({int limit = 60}) => api.audit(limit: limit);

  @override
  Future<void> review(Analysis a, {required int ah, required int br, required String bin}) async {
    final full = await a.full();
    final m = full.hasKeypoints ? Measurement.of(full, ah: ah, br: br).json : null;
    a.json.addAll(await api.review(a.id, ah: ah, br: br, bin: bin, measurement: m));
    if (m != null) a.json['measurement'] = m;
  }

  @override
  Future<String> labelsCsv() => api.labelsCsv();
}

/// On this phone only: the admin looks after the phone's own data, and there is no audit log.
class PhoneTeamData implements TeamData {
  PhoneTeamData(this.store);
  final Store store;

  @override
  Future<List<Analysis>> deliveries({String? review}) async {
    final all = await store.deliveries();
    return switch (review) {
      'flagged' => all.where((a) => a.needsCheck && !a.reviewed).toList(),
      'unreviewed' => all.where((a) => !a.reviewed).toList(),
      'reviewed' => all.where((a) => a.reviewed).toList(),
      _ => all,
    };
  }

  @override
  Future<List<Bowler>> bowlers() async => [...store.bowlers];

  @override
  Future<Map<String, dynamic>> overview() async {
    final all = await store.deliveries();
    final attempts = await Pipeline.instance.attempts();
    int n(bool Function(Analysis a) f) => all.where(f).length;
    final byCode = <String, int>{};
    for (final at in attempts) {
      final l = Reason.labelOf(at['code'] as String?);
      byCode[l] = (byCode[l] ?? 0) + 1;
    }
    return {
      'deliveries': all.length,
      'toReview': n((a) => a.needsCheck && !a.reviewed),
      'reviewed': n((a) => a.reviewed),
      'bowlers': store.bowlers.length,
      'bowlersWithoutConsent': store.bowlers.where((b) => !b.consent).length,
      'coachesActive': 0,
      'coachesPending': 0,
      'checkReasons': [
        {'label': 'AH confidence below threshold', 'count': n((a) => a.ahScore < a.minScore)},
        {'label': 'BR confidence below threshold', 'count': n((a) => a.brScore < a.minScore)},
        {'label': 'Pose models disagree on a frame', 'count': n((a) => a.ahSpread > a.maxSpread || a.brSpread > a.maxSpread)},
        {'label': 'Frames corrected by hand', 'count': n((a) => a.corrected)},
      ],
      'bins': [
        for (final b in ['clean', 'degraded', 'reject']) {'label': '${b[0].toUpperCase()}${b.substring(1)}', 'count': n((a) => a.bin == b)},
        {'label': 'Not reviewed', 'count': n((a) => a.bin == null)},
      ],
      'verdicts': [
        for (final v in Verdict.values) {'label': v.label, 'count': n((a) => a.measurement?.verdict == v)},
        {'label': 'Not measured yet', 'count': n((a) => a.measurement == null)},
      ],
      'attempts': attempts.length,
      'attemptReasons': [
        for (final e in byCode.entries.toList()..sort((x, y) => y.value.compareTo(x.value))) {'label': e.key, 'count': e.value},
      ],
    };
  }

  @override
  Future<List<Map<String, dynamic>>> activity({int limit = 60}) async => [];

  @override
  Future<void> review(Analysis a, {required int ah, required int br, required String bin}) async {
    a.json
      ..['correctedAh'] = ah == a.detectedAh ? null : ah
      ..['correctedBr'] = br == a.detectedBr ? null : br
      ..['bin'] = bin
      ..['reviewedAt'] = DateTime.now().millisecondsSinceEpoch
      ..['reviewedBy'] = store.account!.name;
    await a.save();
    await MeasurementService.instance.refresh(a);
  }

  @override
  Future<String> labelsCsv() async {
    String cell(Object? v) {
      final t = '${v ?? ''}';
      return RegExp(r'[",\r\n]').hasMatch(t) ? '"${t.replaceAll('"', '""')}"' : t;
    }

    // Only deliveries of bowlers who agreed to research use enter the dataset (FR-M10-08).
    final rows = (await deliveries(review: 'reviewed')).where((a) => store.bowler(a.bowlerId)?.consentResearch ?? false).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return [
      'delivery_id,coach,bowler,recorded_at,ah_frame,br_frame,detected_ah,detected_br,bin,reviewed_by,extension_2d,verdict,pose_model',
      for (final a in rows)
        [a.id, store.account!.name, a.bowler, a.createdAt.toUtc().toIso8601String(), a.ah, a.br, a.detectedAh, a.detectedBr, a.bin,
                a.json['reviewedBy'], a.measurement?.value?.toStringAsFixed(2), a.measurement?.verdict.name, a.poseModel]
            .map(cell)
            .join(','),
      '',
    ].join('\r\n');
  }
}

/// Coach accounts on the team server (admin only): list, create, approve or disable, reset a password.
class CoachAccounts {
  CoachAccounts(this.api);
  final Api api;
  Future<List<Map<String, dynamic>>> list() => api.users();
  Future<void> update(String id, Map<String, dynamic> changes) => api.updateUser(id, changes);
  Future<String> resetPassword(String id) => api.resetPassword(id);
  Future<String> create({required String email, required String name, String academy = '', String role = 'coach'}) =>
      api.createUser(email: email, name: name, academy: academy, role: role);
}
