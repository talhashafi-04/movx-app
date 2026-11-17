import 'dart:async';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'backend.dart';
import 'pipeline.dart';

/// Coaches record and review their bowlers; admins look after the data, review queue and settings.
enum Role { coach, admin }

/// The signed-in account, as the server returns it.
class Account {
  Account(this.json);
  final Map<String, dynamic> json;
  String get id => json['id'] as String;
  String get email => json['email'] as String;
  String get name => json['name'] as String;
  String get academy => json['academy'] as String? ?? '';
  Role get role => json['role'] == 'admin' ? Role.admin : Role.coach;
  bool get mustChangePassword => json['mustChangePassword'] as bool? ?? false;
}

enum Arm { right, left }

enum Style { pace, spin }

DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();
String? _iso(DateTime? d) => d?.toUtc().toIso8601String();

/// A bowler in the coach's squad (Bowler entity, report Sec. 5.7).
class Bowler {
  Bowler({
    required this.id,
    required this.alias,
    this.arm = Arm.right,
    this.style = Style.pace,
    this.consent = false,
    this.consentAt,
    this.under18 = false,
    this.notes = '',
    this.coachName = '',
  });
  final String id;
  String alias;
  Arm arm;
  Style style;
  bool consent;
  DateTime? consentAt;
  bool under18;
  String notes;

  /// Filled in for admins, who see every coach's bowlers.
  String coachName;

  String get armLabel => arm == Arm.right ? 'Right-arm' : 'Left-arm';
  String get styleLabel => style == Style.pace ? 'pace' : 'spin';
  String get initials {
    final parts = alias.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return parts.length == 1
        ? parts.first.substring(0, parts.first.length.clamp(0, 2)).toUpperCase()
        : '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'alias': alias,
        'arm': arm.name,
        'style': style.name,
        'consent': consent,
        'consentAt': _iso(consentAt),
        'under18': under18,
        'notes': notes,
        'coachName': coachName,
      };
  static Bowler fromJson(Map<String, dynamic> j) => Bowler(
        id: j['id'] as String,
        alias: j['alias'] as String,
        arm: Arm.values.byName(j['arm'] as String? ?? 'right'),
        style: Style.values.byName(j['style'] as String? ?? 'pace'),
        consent: j['consent'] as bool? ?? false,
        consentAt: _date(j['consentAt']),
        under18: j['under18'] as bool? ?? false,
        notes: j['notes'] as String? ?? '',
        coachName: j['coachName'] as String? ?? '',
      );
}

/// A practice session: where and when a set of deliveries was recorded (Session entity, Sec. 5.7).
class NetSession {
  NetSession({required this.id, required this.startedAt, this.location = '', this.camera = '', this.endedAt});
  final String id;
  final DateTime startedAt;
  String location;
  String camera;
  DateTime? endedAt;
  bool get open => endedAt == null;

  Map<String, dynamic> toJson() =>
      {'id': id, 'startedAt': _iso(startedAt), 'endedAt': _iso(endedAt), 'location': location, 'camera': camera};
  static NetSession fromJson(Map<String, dynamic> j) => NetSession(
        id: j['id'] as String,
        startedAt: _date(j['startedAt'])!,
        endedAt: _date(j['endedAt']),
        location: j['location'] as String? ?? '',
        camera: j['camera'] as String? ?? '',
      );
}

/// Screening settings an admin sets on the server (FR-M5-03). Each new result records the values it was judged with.
class ScreeningSettings {
  double minScore = 0.5;
  int maxSpread = 2;
  String pass2Model = 'yolo26x-pose_int8w.tflite';

  Map<String, dynamic> toJson() => {'minScore': minScore, 'maxSpread': maxSpread, 'pass2Model': pass2Model};
  void read(Map<String, dynamic>? j) {
    if (j == null) return;
    minScore = (j['minScore'] as num? ?? minScore).toDouble();
    maxSpread = j['maxSpread'] as int? ?? maxSpread;
    final m = j['pass2Model'] as String?;
    if (m != null && Pipeline.pass2Models.containsKey(m)) pass2Model = m;
  }
}

/// Upload state of a delivery saved on this phone.
enum SyncState { local, queued, uploaded, failed }

/// Account, squad, sessions and settings: cached on the phone so the app works offline, and kept in step
/// with the server. Changes go into an outbox that is sent in order whenever the server can be reached.
class Store extends ChangeNotifier {
  Store._();
  static final Store instance = Store._();

  bool loaded = false;
  Account? account;
  final bowlers = <Bowler>[];
  final sessions = <NetSession>[];
  final settings = ScreeningSettings();

  /// Coach preference: upload each delivery as soon as it is analysed (counts as the user's confirmation, FR-M7-02).
  bool autoUpload = false;

  final _outbox = <Map<String, dynamic>>[];
  bool syncing = false;
  String? syncProblem;
  DateTime? lastSync;
  int get pending => _outbox.length;

  /// Shown on the sign-in screen after the session ended by itself (e.g. the account was disabled).
  String? signedOutReason;

  /// The bowler the Analyze tab records next; set from a bowler's profile.
  final analyzeBowler = ValueNotifier<String?>(null);

  Backend get _b => Pipeline.instance.backend;
  Api get _api => Api.instance;
  Timer? _retry;

  Future<void> load() async {
    await _api.load();
    _api.onSessionEnded = () {
      if (account != null) unawaited(signOut(reason: 'Your session ended. Sign in again.'));
    };
    final acc = await _b.readStore('account');
    account = acc == null || acc['id'] == null || !_api.signedIn ? null : Account(acc);
    final squad = await _b.readStore('squad');
    bowlers
      ..clear()
      ..addAll(((squad?['bowlers'] as List?) ?? []).map((e) => Bowler.fromJson(e as Map<String, dynamic>)));
    sessions
      ..clear()
      ..addAll(((squad?['sessions'] as List?) ?? []).map((e) => NetSession.fromJson(e as Map<String, dynamic>)));
    settings.read(await _b.readStore('settings'));
    final prefs = await _b.readStore('prefs');
    autoUpload = prefs?['autoUpload'] as bool? ?? false;
    final ob = await _b.readStore('outbox');
    _outbox
      ..clear()
      ..addAll(((ob?['ops'] as List?) ?? []).cast<Map<String, dynamic>>());
    loaded = true;
    notifyListeners();
    if (account != null) unawaited(refresh());
  }

  static final _rng = Random.secure();

  /// Ids are made on the phone so records can be created offline; the time prefix keeps them in order.
  String newId(String prefix) {
    final t = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final r = List.generate(10, (_) => _rng.nextInt(36).toRadixString(36)).join();
    return '$prefix-$t$r';
  }

  // ---- account

  Future<void> signIn(String email, String password) async {
    final user = await _api.login(email.trim(), password);
    signedOutReason = null;
    final previous = (await _b.readStore('account'))?['id'];
    if (previous != null && previous != user['id']) {
      // A different person on this phone: don't show them the last account's squad.
      bowlers.clear();
      sessions.clear();
      _outbox.clear();
      await _saveSquad();
      await _saveOutbox();
    }
    account = Account(user);
    await _b.writeStore('account', user);
    // Deliveries from before accounts existed belong to whoever signs in first.
    for (final a in await Pipeline.instance.list()) {
      if (a.json['coachId'] != null) continue;
      a.json['coachId'] = account!.id;
      await a.save();
    }
    notifyListeners();
    await refresh();
  }

  Future<void> register({required String email, required String password, required String name, String academy = ''}) =>
      _api.register(email: email.trim(), password: password, name: name.trim(), academy: academy.trim());

  Future<void> changePassword(String current, String next) async {
    await _api.changePassword(current, next);
    account = Account(await _api.me());
    await _b.writeStore('account', account!.json);
    notifyListeners();
  }

  Future<void> signOut({String? reason}) async {
    await _api.logout();
    account = null;
    signedOutReason = reason;
    await _b.writeStore('account', {'id': null});
    notifyListeners();
  }

  /// Admin: new thresholds and default model for every phone (FR-M5-03).
  Future<void> saveScreening({required double minScore, required int maxSpread, required String pass2Model}) async {
    final next = ScreeningSettings()
      ..minScore = minScore
      ..maxSpread = maxSpread
      ..pass2Model = pass2Model;
    await _api.putScreening(next.toJson());
    settings.read(next.toJson());
    await _b.writeStore('settings', settings.toJson());
    notifyListeners();
  }

  Future<void> setAutoUpload(bool v) async {
    autoUpload = v;
    await _b.writeStore('prefs', {'autoUpload': v});
    notifyListeners();
  }

  /// Pulls the account, squad, sessions and settings from the server, then sends anything waiting.
  Future<void> refresh() async {
    if (account == null) return;
    try {
      account = Account(await _api.me());
      await _b.writeStore('account', account!.json);
      settings.read(await _api.screening());
      await _b.writeStore('settings', settings.toJson());
      if (account!.role == Role.coach) await _flush();
      final waiting = _outbox.map((o) => o['id']).toSet();
      final serverBowlers = (await _api.bowlers()).map(Bowler.fromJson).toList();
      final serverSessions = (await _api.sessions()).map(NetSession.fromJson).toList();
      // Server copy wins, except for records with changes still waiting to be sent.
      _merge(bowlers, serverBowlers, (b) => b.id, waiting);
      _merge(sessions, serverSessions, (s) => s.id, waiting);
      bowlers.sort((a, b) => a.alias.toLowerCase().compareTo(b.alias.toLowerCase()));
      sessions.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      await _saveSquad();
      lastSync = DateTime.now();
      syncProblem = null;
    } on ApiException catch (e) {
      await _handle(e);
    }
    notifyListeners();
  }

  void _merge<T>(List<T> local, List<T> server, String Function(T) id, Set<Object?> waiting) {
    final keep = local.where((x) => waiting.contains(id(x))).toList();
    final keepIds = keep.map(id).toSet();
    local
      ..clear()
      ..addAll(server.where((x) => !keepIds.contains(id(x))))
      ..addAll(keep);
  }

  Future<void> _handle(ApiException e) async {
    if (e.status == 401 && !_api.signedIn) {
      if (account != null) await signOut(reason: 'Your session ended. Sign in again.');
    } else {
      syncProblem = e.offline ? 'Offline. Changes will upload when the server can be reached.' : e.message;
    }
  }

  // ---- squad and sessions

  Future<void> _saveSquad() => _b.writeStore('squad', {
        'bowlers': bowlers.map((b) => b.toJson()).toList(),
        'sessions': sessions.map((s) => s.toJson()).toList(),
      });

  Bowler? bowler(String? id) => id == null ? null : bowlers.where((b) => b.id == id).firstOrNull;
  NetSession? session(String? id) => id == null ? null : sessions.where((s) => s.id == id).firstOrNull;
  NetSession? get openSession => sessions.where((s) => s.open).firstOrNull;

  Future<void> putBowler(Bowler b) async {
    final i = bowlers.indexWhere((x) => x.id == b.id);
    if (i < 0) {
      bowlers.add(b);
    } else {
      bowlers[i] = b;
    }
    bowlers.sort((a, b) => a.alias.toLowerCase().compareTo(b.alias.toLowerCase()));
    await _saveSquad();
    await _enqueue('bowler', b.id);
  }

  /// The server deletes the bowler's deliveries with them; the phone keeps its copies, unlinked and not uploaded.
  Future<void> removeBowler(Bowler b) async {
    bowlers.removeWhere((x) => x.id == b.id);
    await _saveSquad();
    final theirs = <String>{b.id};
    for (final a in await Pipeline.instance.list()) {
      if (a.bowlerId != b.id) continue;
      theirs.add(a.id);
      a.json
        ..['bowlerId'] = null
        ..['bowler'] = null
        ..remove('sync')
        ..remove('syncError');
      await a.save();
    }
    _outbox.removeWhere((o) => theirs.contains(o['id']));
    await _enqueue('deleteBowler', b.id);
  }

  Future<NetSession> startSession({required String location, required String camera}) async {
    for (final s in sessions.where((s) => s.open).toList()) {
      s.endedAt = DateTime.now();
      await _enqueue('session', s.id, flush: false);
    }
    final s = NetSession(id: newId('s'), startedAt: DateTime.now(), location: location, camera: camera);
    sessions.insert(0, s);
    await _saveSquad();
    await _enqueue('session', s.id);
    return s;
  }

  Future<void> endSession(NetSession s) async {
    s.endedAt = DateTime.now();
    await _saveSquad();
    await _enqueue('session', s.id);
  }

  // ---- deliveries

  static SyncState syncOf(Analysis a) => switch (a.json['sync']) {
        'queued' => SyncState.queued,
        'uploaded' => SyncState.uploaded,
        'failed' => SyncState.failed,
        _ => a.remote ? SyncState.uploaded : SyncState.local,
      };

  /// The coach confirmed the upload (FR-M7-02): result, keypoints and the delivery-window frames.
  Future<void> upload(Analysis a) async {
    a.json
      ..['sync'] = 'queued'
      ..remove('syncError');
    await a.save();
    await _enqueue('delivery', a.id);
  }

  /// The coach changed the bowler on a delivery the server already has: send the new details (frames stay).
  Future<void> detailsChanged(Analysis a) async {
    if (syncOf(a) == SyncState.uploaded) await _enqueue('deliveryInfo', a.id);
  }

  Future<void> correctionChanged(Analysis a) async {
    if (syncOf(a) == SyncState.uploaded || syncOf(a) == SyncState.queued) await _enqueue('correction', a.id);
  }

  Future<void> deliveryDeleted(Analysis a) async {
    _outbox.removeWhere((o) => o['id'] == a.id);
    if (syncOf(a) != SyncState.local) await _enqueue('deleteDelivery', a.id);
  }

  /// This coach's deliveries: everything saved on this phone, plus anything on the server from other
  /// phones or an earlier install. Admin reviews on the server show up on the phone's copies too.
  Future<List<Analysis>> deliveries() async {
    if (account == null) return [];
    // A shared phone keeps each coach's deliveries apart.
    final local = (await Pipeline.instance.list()).where((a) => a.json['coachId'] == account!.id).toList();
    try {
      final remote = await _api.deliveries(limit: 1000);
      final byId = {for (final r in remote) r['id'] as String: r};
      for (final a in local) {
        final r = byId.remove(a.id);
        if (r == null) continue;
        var changed = false;
        for (final k in ['bin', 'reviewedAt', 'reviewedBy']) {
          if (a.json[k] != r[k]) {
            a.json[k] = r[k];
            changed = true;
          }
        }
        if (r['reviewedAt'] != null) {
          for (final k in ['correctedAh', 'correctedBr']) {
            if (a.json[k] != r[k]) {
              a.json[k] = r[k];
              changed = true;
            }
          }
        }
        if (a.json['sync'] != 'uploaded' && (r['framesUploaded'] as int? ?? 0) > 0) {
          a.json['sync'] = 'uploaded';
          changed = true;
        }
        if (changed) await a.save();
      }
      final all = [...local, ...byId.values.map((j) => Analysis(j, remote: true))];
      all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return all;
    } on ApiException {
      return local;
    }
  }

  // ---- outbox

  Future<void> _saveOutbox() => _b.writeStore('outbox', {'ops': _outbox});

  Future<void> _enqueue(String kind, String id, {bool flush = true}) async {
    if (!_outbox.any((o) => o['kind'] == kind && o['id'] == id)) _outbox.add({'kind': kind, 'id': id});
    await _saveOutbox();
    notifyListeners();
    if (flush) unawaited(sync());
  }

  /// Sends the outbox now. Safe to call any time; every request is an idempotent upsert or delete.
  Future<void> sync() async {
    await _flush();
    notifyListeners();
  }

  Future<void> _flush() async {
    if (syncing || account == null || account!.role != Role.coach) return;
    syncing = true;
    String? refused;
    notifyListeners();
    try {
      while (_outbox.isNotEmpty) {
        final op = _outbox.first;
        try {
          await _send(op['kind'] as String, op['id'] as String);
        } on ApiException catch (e) {
          if (e.offline || e.status == 401 || e.status == 429 || e.status >= 500) {
            await _handle(e);
            _retry?.cancel();
            _retry = Timer(const Duration(minutes: 1), () => unawaited(sync()));
            return;
          }
          // The server refused this change for good (e.g. no consent): keep the reason on the delivery and move on.
          if (op['kind'] == 'delivery' || op['kind'] == 'deliveryInfo') {
            final a = await Pipeline.instance.load(op['id'] as String);
            if (a != null) {
              a.json
                ..['sync'] = 'failed'
                ..['syncError'] = e.message;
              await a.save();
            }
          }
          refused = e.message;
        }
        _outbox.removeAt(0);
        await _saveOutbox();
      }
      syncProblem = refused;
      lastSync = DateTime.now();
    } finally {
      syncing = false;
    }
  }

  Future<void> _send(String kind, String id) async {
    switch (kind) {
      case 'bowler':
        final b = bowler(id);
        if (b != null) {
          await _api.putBowler(id, {
            'alias': b.alias,
            'arm': b.arm.name,
            'style': b.style.name,
            'under18': b.under18,
            'consent': b.consent,
            'consentAt': _iso(b.consentAt),
            'notes': b.notes,
          });
        }
      case 'deleteBowler':
        await _ignore404(() => _api.deleteBowler(id));
      case 'session':
        final s = session(id);
        if (s != null) {
          await _api.putSession(id, {
            'startedAt': _iso(s.startedAt),
            'endedAt': _iso(s.endedAt),
            'location': s.location,
            'camera': s.camera,
          });
        }
      case 'delivery':
        final a = await Pipeline.instance.load(id);
        if (a == null) return;
        await _api.putDelivery(id, deliveryBody(a));
        await _api.putFrames(id, await _framesZip(a));
        a.json
          ..['sync'] = 'uploaded'
          ..remove('syncError');
        await a.save();
      case 'deliveryInfo':
        final a = await Pipeline.instance.load(id);
        if (a != null) await _api.putDelivery(id, deliveryBody(a));
      case 'correction':
        final a = await Pipeline.instance.load(id);
        if (a != null) await _ignore404(() => _api.correct(id, a.json['correctedAh'] as int?, a.json['correctedBr'] as int?));
      case 'deleteDelivery':
        await _ignore404(() => _api.deleteDelivery(id));
    }
  }

  Future<void> _ignore404(Future<void> Function() f) async {
    try {
      await f();
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
  }

  static Map<String, dynamic> deliveryBody(Analysis a) {
    const keys = [
      'bowlerId', 'sessionId', 'createdAt', 'source', 'frameCount', 'width', 'height', 'windowStart', 'windowEnd', 'ah', 'br',
      'correctedAh', 'correctedBr', 'ahScore', 'brScore', 'ahSpread', 'brSpread', 'minScore', 'maxSpread', 'pass2Model',
      'pass2Accelerator', 'pass1Ms', 'pass2Ms', 'keypoints',
    ];
    return {for (final k in keys) k: a.json[k], 'appVersion': appVersion};
  }

  Future<Uint8List> _framesZip(Analysis a) async {
    final archive = Archive();
    for (var i = 0; i <= a.windowEnd - a.windowStart; i++) {
      final bytes = await _b.frameBytes(a.id, i);
      if (bytes == null) continue;
      // JPEGs are already compressed: store them as they are.
      archive.addFile(ArchiveFile.bytes('${i.toString().padLeft(5, '0')}.jpg', bytes)..compression = CompressionType.none);
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
  }
}

const appVersion = '1.7.0';
