import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api.dart';
import 'backend.dart';
import 'backend_native.dart' if (dart.library.js_interop) 'backend_web.dart';
import 'ids.dart';
import 'local_db.dart';
import 'local_db_native.dart' if (dart.library.js_interop) 'local_db_web.dart';
import 'measurement.dart';
import 'result_json.dart';
import 'store.dart';

/// One saved analysis: result.json plus the delivery window's frames.
class Analysis {
  Analysis(Map<String, dynamic> json, {this.remote = false}) : json = ResultJson.read(json);
  final Map<String, dynamic> json;

  /// Lives on the server only (another phone's, or an admin looking at a coach's delivery).
  final bool remote;

  /// List rows come without keypoints; [full] reads them (from the server, or the delivery's folder)
  /// before the result screen opens.
  bool get hasKeypoints => json['keypoints'] != null;
  Future<Analysis> full() async {
    if (hasKeypoints) return this;
    if (remote) return Analysis(await Api.instance.delivery(id), remote: true);
    return await Pipeline.instance.load(id) ?? this;
  }

  String get id => json['id'] as String;
  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int);
  String get source => json['source'] as String? ?? 'video';
  int get frameCount => json['frameCount'] as int;
  int get width => json['width'] as int;
  int get height => json['height'] as int;
  int get windowStart => json['windowStart'] as int;
  int get windowEnd => json['windowEnd'] as int;
  int get detectedAh => json['ah'] as int;
  int get detectedBr => json['br'] as int;
  int get ah => json['correctedAh'] as int? ?? detectedAh;
  int get br => json['correctedBr'] as int? ?? detectedBr;
  /// Capture rate the frames were taken at. Results from before 1.11 (and server copies) were all 240 fps.
  double get fps => (json['fps'] as num?)?.toDouble() ?? 240;

  /// No slow-motion tag and a normal playback rate: 240 fps was assumed because the delivery span fits it.
  bool get fpsAssumed => json['fpsAssumed'] == true;

  /// Arm horizontal to release, in milliseconds of real time.
  int get ahToBrMs => ((br - ah) / fps * 1000).round();

  /// A span this short fits 120 fps footage as well as a fast 240 fps arm, so an assumed rate is worth checking.
  bool get fpsDoubtful => fpsAssumed && br - ah < 18;

  bool get corrected => json['correctedAh'] != null || json['correctedBr'] != null;

  /// The window frames were deleted by the retention period (FR-M10-05); keypoints and measurement stay.
  /// Server copies say so with framesDeleted.
  bool get framesDeleted => json['framesDeletedAt'] != null || json['framesDeleted'] == true;

  /// Check, and nobody has confirmed the frames yet: its extension can't be trusted for screening.
  bool get unconfirmed => needsCheck && !corrected && !reviewed;
  double get ahScore => (json['ahScore'] as num).toDouble();
  double get brScore => (json['brScore'] as num).toDouble();
  int get ahSpread => json['ahSpread'] as int;
  int get brSpread => json['brSpread'] as int;
  String? get bowlerId => json['bowlerId'] as String?;

  /// Delivery type the coach tagged (screening.dart), or null.
  String? get deliveryType => json['deliveryType'] as String?;
  String? get sessionId => json['sessionId'] as String?;
  String get bowler => Store.instance.bowler(bowlerId)?.alias ?? json['bowler'] as String? ?? '';

  /// Dataset bin set by an admin review (FR-M1-03): clean, degraded or reject; null = not reviewed.
  String? get bin => json['bin'] as String?;
  bool get reviewed => json['reviewedAt'] != null;

  /// The thresholds this result is judged with. An unreviewed delivery uses today's settings, so a threshold
  /// change reaches old results too (revamp Decision 7); a reviewed one keeps those it was saved with.
  /// The values stored at analysis time (json minScore / maxSpread) stay for the audit trail (FR-M5-03).
  double get minScore =>
      (reviewed ? (json['minScore'] as num?)?.toDouble() : null) ?? Store.instance.settings.minScore;
  int get maxSpread => (reviewed ? json['maxSpread'] as int? : null) ?? Store.instance.settings.maxSpread;

  /// FR12: an event is "Check" when the ensemble is unsure or its 5 models disagree by more than [maxSpread] frames.
  bool get ahConfident => ahScore >= minScore && ahSpread <= maxSpread;
  bool get brConfident => brScore >= minScore && brSpread <= maxSpread;
  bool get needsCheck => !ahConfident || !brConfident;

  /// The stored 2D elbow measurement at the current AH and BR (FR-M4-05). Rows from [Pipeline.list] and the
  /// server carry it; a full result without one is measured here.
  Measurement? get measurement {
    final m = json['measurement'];
    if (m is Map && Measurement(m.cast<String, dynamic>()).fits(this)) return Measurement(m.cast<String, dynamic>());
    if (!hasKeypoints) return null;
    final fresh = Measurement.of(this);
    json['measurement'] = fresh.json;
    return fresh;
  }

  /// The bowler's box over [frames] (default AH and BR), padded and 3:4, in original-frame pixels, for cropped
  /// stills (UX8).
  /// Null without keypoints or when nobody was found.
  Rect? bowlerBox([Set<int>? frames]) {
    double? x0, y0, x1, y1;
    for (final f in frames ?? {ah, br}) {
      final k = keypoints(f);
      if (k == null) continue;
      for (var j = 0; j < 17; j++) {
        final x = k[3 * j], y = k[3 * j + 1], c = k[3 * j + 2];
        if (x == null || y == null || (c ?? 0) < 0.2) continue;
        x0 = x0 == null ? x : (x < x0 ? x : x0);
        y0 = y0 == null ? y : (y < y0 ? y : y0);
        x1 = x1 == null ? x : (x > x1 ? x : x1);
        y1 = y1 == null ? y : (y > y1 ? y : y1);
      }
    }
    if (x0 == null || y0 == null || x1 == null || y1 == null) return null;
    final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2;
    var h = (y1 - y0) * 1.3, w = (x1 - x0) * 1.3;
    if (w / h > 3 / 4) {
      h = w * 4 / 3;
    } else {
      w = h * 3 / 4;
    }
    // Taller than the frame (the usual case for a full-height bowler): use the full height, still 3:4.
    if (h > height) {
      h = height.toDouble();
      w = h * 3 / 4;
    }
    if (w >= width) return null;
    final l = (cx - w / 2).clamp(0.0, width - w), t = (cy - h / 2).clamp(0.0, height - h);
    return Rect.fromLTWH(l, t, w, h);
  }

  /// The pose model that made the keypoints, and its file hash when known; trends only compare like with like.
  String get poseModel => json['pass2Model'] as String? ?? '';

  late final List<double?> _kp = ((json['keypoints'] as List?) ?? const []).map((v) => (v as num?)?.toDouble()).toList();

  /// 17 x (x, y, conf) for an absolute 1-based frame, in original-frame pixels; null when nobody was found.
  List<double?>? keypoints(int frame) {
    final i = frame - windowStart;
    if (i < 0 || frame > windowEnd || _kp.length < i * 51 + 51) return null;
    final k = _kp.sublist(i * 51, i * 51 + 51);
    return k.every((v) => v == null) ? null : k;
  }

  /// The still for an absolute 1-based frame inside the window.
  ImageProvider frameImage(int frame) =>
      remote ? Api.instance.frame(id, frame - windowStart) : Pipeline.instance.backend.frame(id, frame - windowStart);

  /// Writes the delivery's result.json and its row in the phone's database. A list row has no keypoints,
  /// so it is merged into the file rather than replacing it.
  Future<void> save() async {
    if (remote) return;
    final p = Pipeline.instance;
    final whole = hasKeypoints ? json : {...?await p.backend.load(id), ...json};
    // The measurement lives in its own table (MeasurementService), not in result.json.
    await p.backend.save(id, {...whole}..remove('measurement'));
    await p.db.putDelivery({...whole}..remove('measurement'));
  }

  Future<void> correct({int? ah, int? br}) async {
    if (ah != null) json['correctedAh'] = ah == detectedAh ? null : ah;
    if (br != null) json['correctedBr'] = br == detectedBr ? null : br;
    if (remote) {
      await Api.instance.correct(id, json['correctedAh'] as int?, json['correctedBr'] as int?);
    } else {
      await save();
      await MeasurementService.instance.refresh(this);
      await Store.instance.correctionChanged(this);
    }
  }

  Future<void> delete() async {
    if (remote) {
      await Api.instance.deleteDelivery(id);
    } else {
      await Pipeline.instance.backend.delete(id);
      await Pipeline.instance.db.deleteDelivery(id);
      await Store.instance.deliveryDeleted(this);
    }
  }
}

enum RunState { idle, running, done, rejected, failed, cancelled }

/// Runs analyses on the phone (Android) or the movx dev server (web) and tracks the current run.
class Pipeline extends ChangeNotifier {
  Pipeline._() {
    backend = createBackend(_onEvent);
    db = createLocalDb(backend);
  }
  static final Pipeline instance = Pipeline._();
  late final Backend backend;
  late final LocalDb db;

  static const pass2Models = {
    'yolo26x-pose_int8w.tflite': 'Accurate (recommended)',
    'yolo26n-pose.tflite': 'Quick (less accurate)',
  };

  RunState state = RunState.idle;
  String stage = '';
  double fraction = 0;
  String? runId;
  String? message;
  String? fix;
  /// Diagnostics for a rejection (frames read, people found, accelerator), shown small for testers.
  String? detail;
  DateTime? started;

  Future<String?> pickVideo() => backend.pickVideo();
  Future<String?> recordVideo() => backend.recordVideo();
  Future<void> cancel() => backend.cancel();

  Map<String, Object?> _meta = const {};

  /// Starts a run. [meta] goes into result.json with the measurement (A3): coach, bowler, session,
  /// the thresholds it is judged with (FR-M5-03) and the app version.
  Future<void> analyze(String uri, {String pass2Model = 'yolo26x-pose_int8w.tflite', Map<String, Object?> meta = const {}}) async {
    _meta = {...meta, 'appVersion': appVersion};
    _lastModel = pass2Model;
    code = null;
    state = RunState.running;
    stage = 'Starting';
    fraction = 0;
    message = null;
    fix = null;
    detail = null;
    started = DateTime.now();
    notifyListeners();
    runId = await backend.analyze(uri, pass2Model, id: uuidV7(), meta: _meta);
  }

  void _onEvent(String method, Map<String, dynamic> a) {
    if (state != RunState.running) return;
    switch (method) {
      case 'progress':
        stage = a['stage'] as String;
        fraction = (a['fraction'] as num).toDouble();
      case 'done':
        state = RunState.done;
      case 'rejected':
        state = RunState.rejected;
        code = a['code'] as String? ?? 'unknown';
        message = a['reason'] as String;
        fix = a['fix'] as String;
        detail = a['detail'] as String?;
        unawaited(_logAttempt(code!, message, detail));
      case 'failed':
        state = RunState.failed;
        code = 'failed';
        message = a['message'] as String;
        unawaited(_logAttempt('failed', message, null));
      case 'cancelled':
        state = RunState.cancelled;
    }
    notifyListeners();
  }

  /// Reason code of the last rejection, from the catalogue in reasons.dart (FR-M5-05).
  String? code;

  /// Every rejected or failed run is kept, without frames, so coverage (accepted / all) can be measured (FR-M5-04).
  Future<void> _logAttempt(String code, String? message, String? detail) async {
    final id = runId ?? uuidV7();
    await db.addAttempt({
        'id': id,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'code': code,
        'stage': stage,
        'message': message,
        'detail': detail,
        for (final k in ['coachId', 'bowlerId', 'sessionId', 'policyVersion', 'appVersion']) k: _meta[k],
        'pass2Model': _lastModel,
      });
    if (Store.instance.account?.role == Role.coach) await Store.instance.attemptLogged(id);
  }

  String? _lastModel;

  Future<List<Map<String, dynamic>>> attempts() => db.attempts();

  /// The finished run's result. The phone wrote [meta] with it; the web dev server can't, so it is added here.
  Future<Analysis?> finished() async {
    final a = runId == null ? null : await load(runId!);
    if (a == null) return null;
    final missing = {for (final e in _meta.entries) if (!a.json.containsKey(e.key)) e.key: e.value};
    if (missing.isNotEmpty) {
      a.json.addAll(missing);
      await a.save();
    } else {
      await db.putDelivery(a.json);
    }
    await MeasurementService.instance.refresh(a);
    return a;
  }

  /// Back to idle once the screen that showed a run has dealt with its outcome.
  void reset() {
    state = RunState.idle;
    runId = null;
  }

  /// Several clips from the gallery, for the batch queue (F5).
  Future<List<String>> pickVideos() => backend.pickVideos();

  /// The few-second clip check after import (frame rate, length, bowler found, arm side).
  Future<Map<String, dynamic>> quickCheck(String video) => backend.quickCheck(video);

  /// Deletes the frames of deliveries recorded more than [days] ago (FR-M10-05). The keypoints, the
  /// measurement and the curve stay; the stills say "Frame not available".
  Future<void> purgeFrames(int days) async {
    if (days <= 0) return;
    final cut = DateTime.now().subtract(Duration(days: days));
    for (final row in await db.deliveries()) {
      final a = Analysis(row);
      if (a.json['framesDeletedAt'] != null || !a.createdAt.isBefore(cut)) continue;
      final full = await load(a.id);
      if (full == null) continue;
      await backend.deleteFrames(a.id);
      full.json['framesDeletedAt'] = DateTime.now().millisecondsSinceEpoch;
      await full.save();
    }
  }

  Future<Analysis?> load(String id) async {
    final j = await backend.load(id);
    return j == null ? null : Analysis(j);
  }

  /// Every delivery saved on this phone, newest first, from the database (without keypoints).
  Future<List<Analysis>> list() async {
    final rows = (await db.deliveries()).map(Analysis.new).toList();
    await MeasurementService.instance.attach(rows);
    return rows;
  }
}
