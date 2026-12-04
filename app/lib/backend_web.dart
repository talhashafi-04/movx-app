import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'backend.dart';

Backend createBackend(void Function(String, Map<String, dynamic>) onEvent) => WebBackend(onEvent);

/// The movx dev server. Same origin by default; `--dart-define=MOVX_SERVER=http://host:7860` for local dev.
class WebBackend extends Backend {
  WebBackend(super.onEvent);
  static const _server = String.fromEnvironment('MOVX_SERVER');
  final _files = <String, web.File>{};
  String? _run;
  Timer? _poll;

  Uri _u(String path) => Uri.parse('$_server$path');

  @override
  bool get recordsHighSpeed => false;

  Future<String?> _choose({bool camera = false}) {
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..accept = 'video/*';
    if (camera) input.setAttribute('capture', 'environment');
    final done = Completer<String?>();
    input.onchange = ((web.Event _) {
      final f = input.files?.item(0);
      if (f == null) return done.complete(null);
      final key = 'file:${_files.length}';
      _files[key] = f;
      done.complete(key);
    }).toJS;
    input.oncancel = ((web.Event _) => done.complete(null)).toJS;
    input.click();
    return done.future;
  }

  @override
  Future<String?> pickVideo() => _choose();
  @override
  Future<String?> recordVideo() => _choose(camera: true);

  @override
  Future<String> putDemoVideo(Uint8List bytes) async {
    const key = 'file:demo';
    _files[key] = web.File([bytes.toJS].toJS, 'movx-demo.mp4', web.FilePropertyBag(type: 'video/mp4'));
    return key;
  }

  @override
  Future<String> analyze(String video, String pass2Model, {required String id, Map<String, Object?> meta = const {}}) {
    // The dev server makes its own run id; Pipeline merges [meta] into the result when it is done.
    final f = _files.remove(video)!;
    final form = web.FormData()
      ..append('video', f, f.name)
      ..append('pass2Model', pass2Model.toJS);
    final xhr = web.XMLHttpRequest()..open('POST', _u('/api/analyze').toString());
    final id = Completer<String>();
    xhr.upload.onprogress = ((web.ProgressEvent e) {
      if (e.lengthComputable) onEvent('progress', {'stage': 'Uploading the video', 'fraction': e.loaded / e.total});
    }).toJS;
    xhr.onload = ((web.Event _) {
      if (xhr.status != 200) {
        onEvent('failed', {'message': 'Upload failed (${xhr.status}): ${xhr.responseText}'});
        return id.complete('');
      }
      final rid = (jsonDecode(xhr.responseText) as Map)['id'] as String;
      _run = rid;
      id.complete(rid);
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 1), (_) => _check(rid));
    }).toJS;
    xhr.onerror = ((web.Event _) {
      onEvent('failed', {'message': "Couldn't reach the movx server."});
      id.complete('');
    }).toJS;
    xhr.send(form);
    return id.future;
  }

  Future<void> _check(String rid) async {
    final r = await http.get(_u('/api/runs/$rid'));
    if (r.statusCode != 200) return;
    final s = jsonDecode(r.body) as Map<String, dynamic>;
    final state = s['state'] as String;
    if (state == 'queued' || state == 'running') {
      onEvent('progress', {'id': rid, 'stage': s['stage'], 'fraction': s['fraction']});
      return;
    }
    _poll?.cancel();
    switch (state) {
      case 'done':
        onEvent('done', {'id': rid});
      case 'rejected':
        onEvent('rejected', {'id': rid, 'reason': s['message'], 'fix': s['fix']});
      case 'cancelled':
        onEvent('cancelled', {'id': rid});
      default:
        onEvent('failed', {'id': rid, 'message': s['message'] ?? 'The server failed.'});
    }
  }

  @override
  Future<void> cancel() async {
    if (_run != null) await http.post(_u('/api/runs/$_run/cancel'));
  }

  @override
  Future<List<Map<String, dynamic>>> list() async =>
      (jsonDecode((await http.get(_u('/api/analyses'))).body) as List).cast<Map<String, dynamic>>();

  @override
  Future<List<String>> ids() async => [for (final a in await list()) a['id'] as String];

  @override
  Future<Map<String, dynamic>?> load(String id) async {
    final r = await http.get(_u('/api/analyses/$id'));
    return r.statusCode == 200 ? jsonDecode(r.body) as Map<String, dynamic> : null;
  }

  @override
  Future<void> save(String id, Map<String, dynamic> json) =>
      http.put(_u('/api/analyses/$id'), headers: {'content-type': 'application/json'}, body: jsonEncode(json));

  @override
  Future<void> delete(String id) => http.delete(_u('/api/analyses/$id'));

  // The web build keeps the account, squad and settings in this browser only.
  @override
  Future<Map<String, dynamic>?> readStore(String name) async {
    final v = web.window.localStorage.getItem('movx.$name');
    if (v == null) return null;
    try {
      return jsonDecode(v) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeStore(String name, Map<String, dynamic> json) async =>
      web.window.localStorage.setItem('movx.$name', jsonEncode(json));

  @override
  Future<Uint8List?> frameBytes(String id, int index) async {
    final r = await http.get(_u('/api/analyses/$id/frames/${index.toString().padLeft(5, '0')}.jpg'));
    return r.statusCode == 200 ? r.bodyBytes : null;
  }

  @override
  ImageProvider frame(String id, int index) =>
      NetworkImage(_u('/api/analyses/$id/frames/${index.toString().padLeft(5, '0')}.jpg').toString());
}
