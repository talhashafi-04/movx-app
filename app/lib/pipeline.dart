import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'backend.dart';
import 'backend_native.dart' if (dart.library.js_interop) 'backend_web.dart';

/// One saved analysis: result.json plus the delivery window's frames.
class Analysis {
  Analysis(this.json);
  final Map<String, dynamic> json;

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
  bool get corrected => json['correctedAh'] != null || json['correctedBr'] != null;
  double get ahScore => (json['ahScore'] as num).toDouble();
  double get brScore => (json['brScore'] as num).toDouble();
  int get ahSpread => json['ahSpread'] as int;
  int get brSpread => json['brSpread'] as int;
  String get bowler => json['bowler'] as String? ?? '';

  /// FR12: an event is "Check" when the ensemble is unsure or its 5 models disagree by more than 2 frames.
  bool get ahConfident => ahScore >= 0.5 && ahSpread <= 2;
  bool get brConfident => brScore >= 0.5 && brSpread <= 2;

  late final List<double?> _kp = (json['keypoints'] as List).map((v) => (v as num?)?.toDouble()).toList();

  /// 17 x (x, y, conf) for an absolute 1-based frame, in original-frame pixels; null when nobody was found.
  List<double?>? keypoints(int frame) {
    final i = frame - windowStart;
    if (i < 0 || frame > windowEnd) return null;
    final k = _kp.sublist(i * 51, i * 51 + 51);
    return k.every((v) => v == null) ? null : k;
  }

  /// The still for an absolute 1-based frame inside the window.
  ImageProvider frameImage(int frame) => Pipeline.instance.backend.frame(id, frame - windowStart);

  Future<void> save() => Pipeline.instance.backend.save(id, json);

  Future<void> correct({int? ah, int? br}) async {
    if (ah != null) json['correctedAh'] = ah == detectedAh ? null : ah;
    if (br != null) json['correctedBr'] = br == detectedBr ? null : br;
    await save();
  }

  Future<void> delete() => Pipeline.instance.backend.delete(id);
}

enum RunState { idle, running, done, rejected, failed, cancelled }

/// Runs analyses on the phone (Android) or the movx dev server (web) and tracks the current run.
class Pipeline extends ChangeNotifier {
  Pipeline._() {
    backend = createBackend(_onEvent);
  }
  static final Pipeline instance = Pipeline._();
  late final Backend backend;

  /// Set at build time with --dart-define=MOVX_CLOUD_URL=... (and MOVX_CLOUD_KEY); empty hides the cloud option.
  static const cloudUrl = String.fromEnvironment('MOVX_CLOUD_URL');

  static Map<String, String> get pass2Models => {
        if (cloudUrl.isNotEmpty && !kIsWeb) 'cloud': 'Cloud GPU (YOLO26x, 1280 px)',
        'yolo26x-pose_int8w.tflite': 'Accurate (YOLO26x, int8 weights)',
        'yolo26n-pose.tflite': 'Quick (YOLO26n)',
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

  Future<void> analyze(String uri, {String pass2Model = 'yolo26x-pose_int8w.tflite'}) async {
    state = RunState.running;
    stage = 'Starting';
    fraction = 0;
    message = null;
    fix = null;
    detail = null;
    started = DateTime.now();
    notifyListeners();
    runId = await backend.analyze(uri, pass2Model);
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
        message = a['reason'] as String;
        fix = a['fix'] as String;
        detail = a['detail'] as String?;
      case 'failed':
        state = RunState.failed;
        message = a['message'] as String;
      case 'cancelled':
        state = RunState.cancelled;
    }
    notifyListeners();
  }

  Future<Analysis?> load(String id) async {
    final j = await backend.load(id);
    return j == null ? null : Analysis(j);
  }

  Future<List<Analysis>> list() async {
    final out = (await backend.list()).map(Analysis.new).toList();
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }
}
