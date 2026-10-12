import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One saved analysis: result.json plus the delivery window's frames, in the app's files dir.
class Analysis {
  Analysis(this.dir, this.json);
  final Directory dir;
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

  File frameFile(int frame) =>
      File('${dir.path}/frames/${(frame - windowStart).toString().padLeft(5, '0')}.jpg');

  Future<void> save() => File('${dir.path}/result.json').writeAsString(jsonEncode(json));

  Future<void> correct({int? ah, int? br}) async {
    if (ah != null) json['correctedAh'] = ah == detectedAh ? null : ah;
    if (br != null) json['correctedBr'] = br == detectedBr ? null : br;
    await save();
  }

  Future<void> delete() => dir.delete(recursive: true);
}

enum RunState { idle, running, done, rejected, failed, cancelled }

/// Talks to the native pipeline (MainActivity.kt) over the movx/pipeline channel.
class Pipeline extends ChangeNotifier {
  Pipeline._() {
    _ch.setMethodCallHandler(_onCall);
  }
  static final Pipeline instance = Pipeline._();
  static const _ch = MethodChannel('movx/pipeline');

  static const pass2Models = {
    'yolo26x-pose_int8w.tflite': 'Accurate (YOLO26x, int8 weights)',
    'yolo26n-pose.tflite': 'Quick (YOLO26n)',
  };

  RunState state = RunState.idle;
  String stage = '';
  double fraction = 0;
  String? runId;
  String? message;
  String? fix;
  DateTime? started;

  Future<String?> pickVideo() => _ch.invokeMethod<String>('pickVideo');
  Future<String?> recordVideo() => _ch.invokeMethod<String>('recordVideo');
  Future<void> cancel() => _ch.invokeMethod('cancel');

  Future<void> analyze(String uri, {String pass2Model = 'yolo26x-pose_int8w.tflite'}) async {
    state = RunState.running;
    stage = 'Starting';
    fraction = 0;
    message = null;
    fix = null;
    started = DateTime.now();
    notifyListeners();
    runId = await _ch.invokeMethod<String>('analyze', {'uri': uri, 'pass2Model': pass2Model});
  }

  Future<dynamic> _onCall(MethodCall call) async {
    final a = Map<String, dynamic>.from(call.arguments as Map);
    switch (call.method) {
      case 'progress':
        stage = a['stage'] as String;
        fraction = (a['fraction'] as num).toDouble();
      case 'done':
        state = RunState.done;
      case 'rejected':
        state = RunState.rejected;
        message = a['reason'] as String;
        fix = a['fix'] as String;
      case 'failed':
        state = RunState.failed;
        message = a['message'] as String;
      case 'cancelled':
        state = RunState.cancelled;
    }
    notifyListeners();
  }

  Future<Directory> _root() async => Directory((await _ch.invokeMethod<String>('analysesDir'))!);

  Future<Analysis?> load(String id) async {
    final d = Directory('${(await _root()).path}/$id');
    final f = File('${d.path}/result.json');
    if (!await f.exists()) return null;
    return Analysis(d, jsonDecode(await f.readAsString()) as Map<String, dynamic>);
  }

  Future<List<Analysis>> list() async {
    final root = await _root();
    final out = <Analysis>[];
    if (!await root.exists()) return out;
    await for (final d in root.list()) {
      if (d is! Directory) continue;
      final f = File('${d.path}/result.json');
      if (!await f.exists()) continue;
      try {
        out.add(Analysis(d, jsonDecode(await f.readAsString()) as Map<String, dynamic>));
      } catch (_) {}
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }
}
