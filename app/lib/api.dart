import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'errors.dart';

export 'errors.dart';

/// A request the server refused, with its plain-language reason.

/// The movx API (backend/): accounts, squad, sessions, synced deliveries, review and settings.
/// Tokens live in the phone's secure storage (Android Keystore). Access tokens refresh themselves.
class Api {
  Api._();
  static final Api instance = Api._();

  /// Set at build time with --dart-define=MOVX_API=https://api.example.org, or changed on the sign-in screen.
  static const defaultServer = String.fromEnvironment('MOVX_API', defaultValue: '');

  final _secure = const FlutterSecureStorage();
  final _client = http.Client();
  String server = defaultServer;

  /// Sent as X-Movx-App on every request, so a team server can ask old phones to update (426, FR-M6-09).
  String appVersion = '';
  String? _access, _refresh;
  Future<bool>? _refreshing;

  /// Called when the server ended the session (account disabled, password reset, refresh token revoked).
  void Function()? onSessionEnded;

  bool get signedIn => _refresh != null;
  Map<String, String> get authHeaders => {if (_access != null) 'Authorization': 'Bearer $_access'};

  Future<void> load() async {
    try {
      server = await _secure.read(key: 'server') ?? defaultServer;
      _refresh = await _secure.read(key: 'refresh');
      _access = await _secure.read(key: 'access');
    } catch (_) {
      // A corrupted keystore (e.g. after a backup restore) means signing in again.
      await _secure.deleteAll();
    }
  }

  Future<void> setServer(String url) async {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (u.isNotEmpty && !u.startsWith('http')) u = 'https://$u';
    server = u;
    await _secure.write(key: 'server', value: u);
  }

  Future<void> _saveTokens(Map<String, dynamic> j) async {
    _access = j['accessToken'] as String;
    _refresh = j['refreshToken'] as String;
    await _secure.write(key: 'access', value: _access);
    await _secure.write(key: 'refresh', value: _refresh);
  }

  Future<void> clearTokens() async {
    _access = _refresh = null;
    await _secure.delete(key: 'access');
    await _secure.delete(key: 'refresh');
  }

  Uri _u(String path, [Map<String, String>? q]) {
    if (server.isEmpty) throw ApiException(0, 'Set the server address first.');
    return Uri.parse('$server/api/v1$path').replace(queryParameters: q);
  }

  static ApiException _error(http.Response r) {
    String? code;
    try {
      final d = (jsonDecode(r.body) as Map)['detail'];
      if (d is Map) code = d['code'] as String?;
    } catch (_) {}
    return ApiException(r.statusCode, _reason(r), code: code);
  }

  static String _reason(http.Response r) {
    try {
      final d = (jsonDecode(r.body) as Map)['detail'];
      if (d is String) return d;
      if (d is Map && d['message'] is String) return d['message'] as String;
      if (d is List && d.isNotEmpty) {
        final first = d.first as Map;
        final field = (first['loc'] as List?)?.last;
        return field == null ? '${first['msg']}' : '$field: ${first['msg']}';
      }
    } catch (_) {}
    return 'The server answered ${r.statusCode}.';
  }

  Future<http.Response> _send(String method, String path,
      {Object? json,
      Uint8List? bytes,
      String? contentType,
      Map<String, String>? query,
      int? ifMatch,
      bool auth = true,
      bool retried = false}) async {
    final req = http.Request(method, _u(path, query));
    if (auth) req.headers.addAll(authHeaders);
    if (appVersion.isNotEmpty) req.headers['x-movx-app'] = appVersion;
    // The row version this phone last saw: the server answers 409 if another phone changed it since (A17).
    if (ifMatch != null) req.headers['if-match'] = '"$ifMatch"';
    if (json != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(json);
    } else if (bytes != null) {
      req.headers['content-type'] = contentType ?? 'application/octet-stream';
      req.bodyBytes = bytes;
    }
    http.Response r;
    try {
      r = await http.Response.fromStream(await _client.send(req)).timeout(const Duration(minutes: 3));
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(
          0,
          server.startsWith('http://') && !kIsWeb
              ? "Can't reach the movx server. Phones only connect to an https:// address."
              : "Can't reach the movx server. Check the connection.");
    }
    if (r.statusCode == 401 && auth && !retried && _refresh != null && await _refreshTokens()) {
      return _send(method, path,
          json: json, bytes: bytes, contentType: contentType, query: query, ifMatch: ifMatch, auth: auth, retried: true);
    }
    if (r.statusCode >= 400) throw _error(r);
    return r;
  }

  /// One refresh at a time, even if several requests hit an expired token together.
  Future<bool> _refreshTokens() => _refreshing ??= () async {
        try {
          final r = await _client.post(_u('/auth/refresh'),
              headers: {'content-type': 'application/json'}, body: jsonEncode({'refreshToken': _refresh}));
          if (r.statusCode != 200) {
            if (r.statusCode == 401) {
              await clearTokens();
              onSessionEnded?.call();
            }
            return false;
          }
          await _saveTokens(jsonDecode(r.body) as Map<String, dynamic>);
          return true;
        } catch (_) {
          return false;
        } finally {
          _refreshing = null;
        }
      }();

  Future<dynamic> _json(String method, String path,
      {Object? json, Map<String, String>? query, int? ifMatch, bool auth = true}) async {
    final r = await _send(method, path, json: json, query: query, ifMatch: ifMatch, auth: auth);
    return r.body.isEmpty ? null : jsonDecode(r.body);
  }

  // ---- accounts

  Future<Map<String, dynamic>> login(String email, String password) async {
    final j = await _json('POST', '/auth/login', json: {'email': email, 'password': password}, auth: false) as Map<String, dynamic>;
    await _saveTokens(j);
    return j['user'] as Map<String, dynamic>;
  }

  Future<void> register({required String email, required String password, required String name, String academy = ''}) =>
      _json('POST', '/auth/register', json: {'email': email, 'password': password, 'name': name, 'academy': academy}, auth: false);

  Future<void> logout() async {
    final t = _refresh;
    await clearTokens();
    if (t != null) {
      try {
        await _json('POST', '/auth/logout', json: {'refreshToken': t}, auth: false);
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> me() async => await _json('GET', '/auth/me') as Map<String, dynamic>;
  Future<void> changePassword(String current, String next) =>
      _json('POST', '/auth/password', json: {'currentPassword': current, 'newPassword': next});

  // ---- squad and sessions

  /// [since]: only rows changed after this server time (ms), for a delta pull (FR-M11-08).
  Future<List<Map<String, dynamic>>> bowlers({int? since}) async =>
      (await _json('GET', '/bowlers', query: {'updatedSince': ?since?.toString()}) as List).cast<Map<String, dynamic>>();

  /// Returns the saved row, whose `version` the next change sends back as [ifMatch].
  Future<Map<String, dynamic>> putBowler(String id, Map<String, dynamic> body, {int? ifMatch}) async =>
      await _json('PUT', '/bowlers/$id', json: body, ifMatch: ifMatch) as Map<String, dynamic>;
  Future<void> deleteBowler(String id) => _json('DELETE', '/bowlers/$id');
  Future<List<Map<String, dynamic>>> sessions({int? since}) async =>
      (await _json('GET', '/sessions', query: {'updatedSince': ?since?.toString()}) as List).cast<Map<String, dynamic>>();
  Future<Map<String, dynamic>> putSession(String id, Map<String, dynamic> body, {int? ifMatch}) async =>
      await _json('PUT', '/sessions/$id', json: body, ifMatch: ifMatch) as Map<String, dynamic>;
  Future<void> deleteSession(String id) => _json('DELETE', '/sessions/$id');

  /// Rows this coach deleted since [since] (ms), on any device: {table, id, deletedAt}.
  Future<List<Map<String, dynamic>>> deleted({int? since}) async =>
      (await _json('GET', '/deleted', query: {'updatedSince': ?since?.toString()}) as List).cast<Map<String, dynamic>>();

  // ---- deliveries

  Future<List<Map<String, dynamic>>> deliveries(
          {String? review, String? bowlerId, String? coachId, int limit = 300, int? since}) async =>
      (await _json('GET', '/deliveries', query: {
        'review': ?review,
        'bowlerId': ?bowlerId,
        'coachId': ?coachId,
        'limit': '$limit',
        'updatedSince': ?since?.toString(),
      }) as List)
          .cast<Map<String, dynamic>>();
  Future<Map<String, dynamic>> delivery(String id) async => await _json('GET', '/deliveries/$id') as Map<String, dynamic>;
  Future<Map<String, dynamic>> putDelivery(String id, Map<String, dynamic> body, {int? ifMatch}) async =>
      await _json('PUT', '/deliveries/$id', json: body, ifMatch: ifMatch) as Map<String, dynamic>;
  Future<void> putFrames(String id, Uint8List zip) => _send('PUT', '/deliveries/$id/frames', bytes: zip, contentType: 'application/zip');
  Future<Map<String, dynamic>> correct(String id, int? ah, int? br, {Map<String, dynamic>? measurement, int? ifMatch}) async =>
      await _json('PATCH', '/deliveries/$id/correction',
          json: {'correctedAh': ah, 'correctedBr': br, 'measurement': ?measurement}, ifMatch: ifMatch) as Map<String, dynamic>;

  /// A re-measurement after a policy or algorithm change: only the measurement changes on the server.
  Future<void> putMeasurement(String id, Map<String, dynamic> m) => _json('PUT', '/deliveries/$id/measurement', json: m);

  /// A rejected or failed run, without frames (FR-M5-04). Safe to retry.
  Future<void> putAttempt(String id, Map<String, dynamic> body) => _json('PUT', '/attempts/$id', json: body);
  Future<Map<String, dynamic>> review(String id,
          {required int ah, required int br, required String bin, Map<String, dynamic>? measurement}) async =>
      await _json('POST', '/deliveries/$id/review', json: {'ah': ah, 'br': br, 'bin': bin, 'measurement': ?measurement})
          as Map<String, dynamic>;
  Future<void> deleteDelivery(String id) => _json('DELETE', '/deliveries/$id');

  /// A delivery-window still. Fetched through [_send] so an expired access token is refreshed first.
  ImageProvider frame(String id, int index) => _ApiFrame(id, index);
  Future<Uint8List> frameBytes(String id, int index) async =>
      (await _send('GET', '/deliveries/$id/frames/${index.toString().padLeft(5, '0')}.jpg')).bodyBytes;

  // ---- settings and admin

  Future<Map<String, dynamic>> screening() async => await _json('GET', '/settings/screening') as Map<String, dynamic>;
  Future<Map<String, dynamic>> putScreening(Map<String, dynamic> s) async =>
      await _json('PUT', '/settings/screening', json: s) as Map<String, dynamic>;
  Future<Map<String, dynamic>> overview() async => await _json('GET', '/admin/overview') as Map<String, dynamic>;
  Future<String> labelsCsv() async => (await _send('GET', '/admin/labels.csv')).body;
  Future<List<Map<String, dynamic>>> audit({int limit = 30}) async =>
      (await _json('GET', '/admin/audit', query: {'limit': '$limit'}) as List).cast<Map<String, dynamic>>();
  Future<List<Map<String, dynamic>>> users() async => (await _json('GET', '/users') as List).cast<Map<String, dynamic>>();
  Future<void> updateUser(String id, Map<String, dynamic> changes) => _json('PATCH', '/users/$id', json: changes);
  Future<String> resetPassword(String id) async =>
      (await _json('POST', '/users/$id/reset-password') as Map)['temporaryPassword'] as String;
  Future<String> createUser({required String email, required String name, String academy = '', String role = 'coach'}) async =>
      (await _json('POST', '/users', json: {'email': email, 'name': name, 'academy': academy, 'role': role}) as Map)['temporaryPassword']
          as String;
}

class _ApiFrame extends ImageProvider<_ApiFrame> {
  const _ApiFrame(this.id, this.index);
  final String id;
  final int index;

  @override
  Future<_ApiFrame> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_ApiFrame key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1, debugLabel: 'delivery $id frame $index');

  Future<ui.Codec> _load(ImageDecoderCallback decode) async =>
      decode(await ui.ImmutableBuffer.fromUint8List(await Api.instance.frameBytes(id, index)));

  @override
  bool operator ==(Object other) => other is _ApiFrame && other.id == id && other.index == index;
  @override
  int get hashCode => Object.hash(id, index);
}
