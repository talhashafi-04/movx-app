import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'backend.dart';

Backend createBackend(void Function(String, Map<String, dynamic>) onEvent) => NativeBackend(onEvent);

/// The on-phone pipeline, over the movx/pipeline channel. Analyses live in the app's files dir.
class NativeBackend extends Backend {
  NativeBackend(super.onEvent) {
    _ch.setMethodCallHandler((call) async => onEvent(call.method, Map<String, dynamic>.from(call.arguments as Map)));
  }
  static const _ch = MethodChannel('movx/pipeline');
  String? _root;

  Future<String> _dir(String id) async => '${_root ??= (await _ch.invokeMethod<String>('analysesDir'))!}/$id';

  @override
  bool get recordsHighSpeed => true;
  @override
  Future<String?> pickVideo() => _ch.invokeMethod<String>('pickVideo');
  @override
  Future<String?> recordVideo() => _ch.invokeMethod<String>('recordVideo');
  @override
  Future<String> analyze(String video, String pass2Model) async =>
      (await _ch.invokeMethod<String>('analyze', {
        'uri': video,
        'pass2Model': pass2Model,
        'cloudUrl': const String.fromEnvironment('MOVX_CLOUD_URL'),
        'cloudKey': const String.fromEnvironment('MOVX_CLOUD_KEY'),
      }))!;
  @override
  Future<void> cancel() => _ch.invokeMethod('cancel');

  @override
  Future<List<Map<String, dynamic>>> list() async {
    final root = Directory(await _dir(''));
    final out = <Map<String, dynamic>>[];
    if (!await root.exists()) return out;
    await for (final d in root.list()) {
      final f = File('${d.path}/result.json');
      if (d is! Directory || !await f.exists()) continue;
      try {
        out.add(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
      } catch (_) {}
    }
    return out;
  }

  @override
  Future<Map<String, dynamic>?> load(String id) async {
    final f = File('${await _dir(id)}/result.json');
    return await f.exists() ? jsonDecode(await f.readAsString()) as Map<String, dynamic> : null;
  }

  @override
  Future<void> save(String id, Map<String, dynamic> json) async =>
      File('${await _dir(id)}/result.json').writeAsString(jsonEncode(json));

  @override
  Future<void> delete(String id) async => Directory(await _dir(id)).delete(recursive: true);

  @override
  ImageProvider frame(String id, int index) =>
      FileImage(File('$_root/$id/frames/${index.toString().padLeft(5, '0')}.jpg'));
}
