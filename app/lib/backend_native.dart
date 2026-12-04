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
  Future<List<String>> pickVideos() async => ((await _ch.invokeMethod<List>('pickVideos')) ?? const []).cast<String>();
  @override
  Future<Map<String, dynamic>> quickCheck(String video) async =>
      Map<String, dynamic>.from((await _ch.invokeMethod<Map>('quickCheck', {'uri': video}))!);
  @override
  Future<String> putDemoVideo(Uint8List bytes) async {
    // A file next to the analyses (not a folder, so it is never listed as one).
    final f = File(await _dir('.demo.mp4'));
    if (!await f.exists() || await f.length() != bytes.length) await f.writeAsBytes(bytes, flush: true);
    return Uri.file(f.path).toString();
  }

  @override
  Future<String> analyze(String video, String pass2Model, {required String id, Map<String, Object?> meta = const {}}) async =>
      (await _ch.invokeMethod<String>('analyze', {'uri': video, 'pass2Model': pass2Model, 'id': id, 'meta': meta}))!;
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
  Future<List<String>> ids() async {
    final root = Directory(await _dir(''));
    if (!await root.exists()) return [];
    return [
      await for (final d in root.list())
        if (d is Directory && await File('${d.path}/result.json').exists()) d.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
    ];
  }

  @override
  Future<Map<String, dynamic>?> load(String id) async {
    final f = File('${await _dir(id)}/result.json');
    return await f.exists() ? jsonDecode(await f.readAsString()) as Map<String, dynamic> : null;
  }

  @override
  Future<void> save(String id, Map<String, dynamic> json) async => _writeAtomic(File('${await _dir(id)}/result.json'), jsonEncode(json));

  /// Temp file, flush, rename: a kill mid-save never leaves a half-written file (A7, NFR-R4).
  static Future<void> _writeAtomic(File f, String text) async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> delete(String id) async => Directory(await _dir(id)).delete(recursive: true);
  @override
  Future<void> deleteFrames(String id) async {
    final d = Directory('${await _dir(id)}/frames');
    if (await d.exists()) await d.delete(recursive: true);
  }

  Future<File> _store(String name) async {
    final root = Directory(await _dir(''));
    if (!await root.exists()) await root.create(recursive: true);
    return File('${root.path}/.store-$name.json');
  }

  @override
  Future<Map<String, dynamic>?> readStore(String name) async {
    final f = await _store(name);
    if (!await f.exists()) return null;
    try {
      return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeStore(String name, Map<String, dynamic> json) async => _writeAtomic(await _store(name), jsonEncode(json));

  @override
  Future<Uint8List?> frameBytes(String id, int index) async {
    final f = File('${await _dir(id)}/frames/${index.toString().padLeft(5, '0')}.jpg');
    return await f.exists() ? f.readAsBytes() : null;
  }

  @override
  ImageProvider frame(String id, int index) =>
      FileImage(File('$_root/$id/frames/${index.toString().padLeft(5, '0')}.jpg'));
}
