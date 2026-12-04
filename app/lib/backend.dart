import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// Where analyses run and live. On Android it is the on-phone pipeline (MainActivity.kt);
/// on the web it is the movx dev server (server/).
abstract class Backend {
  /// Calls back with the same events the native pipeline sends: progress, done, rejected, failed, cancelled.
  Backend(this.onEvent);
  final void Function(String method, Map<String, dynamic> args) onEvent;

  bool get recordsHighSpeed;
  Future<String?> pickVideo();
  Future<String?> recordVideo();

  /// Makes the bundled demo clip's bytes analysable and returns the handle to pass to [analyze].
  Future<String> putDemoVideo(Uint8List bytes);
  /// Starts an analysis with the app-made [id]. [meta] (owner, bowler, session, thresholds, app version)
  /// is written into the result together with the measurement. Returns the run's id.
  Future<String> analyze(String video, String pass2Model, {required String id, Map<String, Object?> meta = const {}});
  Future<void> cancel();

  Future<List<Map<String, dynamic>>> list();

  /// Ids of the saved analyses, without reading them.
  Future<List<String>> ids();
  Future<Map<String, dynamic>?> load(String id);
  Future<void> save(String id, Map<String, dynamic> json);
  Future<void> delete(String id);

  /// Small JSON documents kept next to the analyses: the account, the squad, sessions and settings.
  Future<Map<String, dynamic>?> readStore(String name);
  Future<void> writeStore(String name, Map<String, dynamic> json);

  /// The JPEG bytes of frame [index], for uploading; null if missing.
  Future<Uint8List?> frameBytes(String id, int index);

  /// The JPEG of frame [index] inside the analysis' delivery window (0 = windowStart).
  ImageProvider frame(String id, int index);
}
