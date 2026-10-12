import 'package:flutter/widgets.dart';

/// Where analyses run and live. On Android it is the on-phone pipeline (MainActivity.kt);
/// on the web it is the movx dev server (apps/movx_server).
abstract class Backend {
  /// Calls back with the same events the native pipeline sends: progress, done, rejected, failed, cancelled.
  Backend(this.onEvent);
  final void Function(String method, Map<String, dynamic> args) onEvent;

  bool get recordsHighSpeed;
  Future<String?> pickVideo();
  Future<String?> recordVideo();
  Future<String> analyze(String video, String pass2Model);
  Future<void> cancel();

  Future<List<Map<String, dynamic>>> list();
  Future<Map<String, dynamic>?> load(String id);
  Future<void> save(String id, Map<String, dynamic> json);
  Future<void> delete(String id);

  /// The JPEG of frame [index] inside the analysis' delivery window (0 = windowStart).
  ImageProvider frame(String id, int index);
}
