import 'dart:async';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api.dart';
import 'local_db.dart';
import 'pipeline.dart';
import 'team_data.dart';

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

  /// Using movx on this phone only, with no team server: no sign-in, nothing leaves the phone.
  bool get onPhone => json['phone'] == true;
  static const phoneId = 'phone';

  static Map<String, dynamic> phone({required String name, String academy = '', String role = 'coach'}) =>
      {'id': phoneId, 'phone': true, 'name': name, 'academy': academy, 'role': role, 'email': ''};
}

enum Arm { right, left }

enum Style { pace, spin }

DateTime? _date(Object? v) => switch (v) {
      null => null,
      final int ms => DateTime.fromMillisecondsSinceEpoch(ms), // version 1.6 stored milliseconds
      _ => DateTime.parse(v as String).toLocal(),
    };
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
    this.consentBy = 'bowler',
    this.guardianName = '',
    this.childAgrees,
    this.consentResearch = false,
    this.consentReviewedAt,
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

  /// The consent record (FR-M10-02): "bowler" or "guardian" (with the guardian's name), the child's own
  /// agreement for an under-18, research use (the labels export, FR-M10-08) and the yearly review.
  String consentBy;
  String guardianName;
  bool? childAgrees;
  bool consentResearch;
  DateTime? consentReviewedAt;

  /// A year after it was given or last reviewed, the coach is asked to review consent.
  bool get consentReviewDue {
    final since = consentReviewedAt ?? consentAt;
    return consent && since != null && DateTime.now().difference(since).inDays >= 365;
  }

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
        'consentBy': consentBy,
        'guardianName': guardianName,
        'childAgrees': childAgrees,
        'consentResearch': consentResearch,
        'consentReviewedAt': _iso(consentReviewedAt),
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
        consentBy: j['consentBy'] as String? ?? 'bowler',
        guardianName: j['guardianName'] as String? ?? '',
        childAgrees: j['childAgrees'] as bool?,
        consentResearch: j['consentResearch'] as bool? ?? false,
        consentReviewedAt: _date(j['consentReviewedAt']),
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

/// The versioned screening policy an admin sets (FR-M5-07, FR-M13-01): every quality threshold the app
/// uses, in one place. Each result records the policy version it was analysed with.
class ScreeningSettings {
  /// Bumped on every save; 0 = the built-in defaults.
  int version = 0;

  /// "Check" when an event's confidence is below this ...
  double minScore = 0.5;
  // ... or the 5 event models disagree by more than this many frames. 4 frames: on the 26 held-out clips
  // (val + test) through the app pipeline, 92% of events within 1 frame of the label stay confident and the
  // gross failures (spread 39 to 87) are still flagged; 2 flagged 23 of 26.
  int maxSpread = 4;
  String pass2Model = 'yolo26x-pose_int8w.tflite';

  /// Reject gates on the phone: no delivery below this event score, the bowling arm's mean keypoint
  /// confidence, the slow-motion capture tag, and the shortest believable AH-to-BR span at 240 fps.
  double rejectScore = 0.2;
  double minArmConf = 0.4;
  int minFps = 100;
  int minSpan = 12;

  /// The measurement: a jump bigger than this between neighbouring frames is a keypoint glitch, and the
  /// error band re-measures with AH and BR moved by up to [bandFrames] frames.
  double maxJump = 30;
  int bandFrames = 1;

  /// Visual-only mode (mid report 9.1 fallback): coaches see frames and the angle curve, no number.
  bool visualOnly = false;

  /// Delivery-window frames are deleted this many days after recording; keypoints and the measurement stay
  /// (FR-M10-05). 0 keeps them.
  int frameDays = 0;

  Map<String, dynamic> toJson() => {
        'version': version,
        'minScore': minScore,
        'maxSpread': maxSpread,
        'pass2Model': pass2Model,
        'rejectScore': rejectScore,
        'minArmConf': minArmConf,
        'minFps': minFps,
        'minSpan': minSpan,
        'maxJump': maxJump,
        'bandFrames': bandFrames,
        'visualOnly': visualOnly,
        'frameDays': frameDays,
      };

  /// What the pipeline needs for its reject gates.
  Map<String, Object> get gates =>
      {'version': version, 'rejectScore': rejectScore, 'minArmConf': minArmConf, 'minFps': minFps, 'minSpan': minSpan};

  void read(Map<String, dynamic>? j) {
    if (j == null) return;
    num? n(String k) => j[k] as num?;
    version = n('version')?.toInt() ?? version;
    minScore = n('minScore')?.toDouble() ?? minScore;
    maxSpread = n('maxSpread')?.toInt() ?? maxSpread;
    final m = j['pass2Model'] as String?;
    if (m != null && Pipeline.pass2Models.containsKey(m)) pass2Model = m;
    rejectScore = n('rejectScore')?.toDouble() ?? rejectScore;
    minArmConf = n('minArmConf')?.toDouble() ?? minArmConf;
    minFps = n('minFps')?.toInt() ?? minFps;
    minSpan = n('minSpan')?.toInt() ?? minSpan;
    maxJump = n('maxJump')?.toDouble() ?? maxJump;
    bandFrames = n('bandFrames')?.toInt() ?? bandFrames;
    frameDays = n('frameDays')?.toInt() ?? frameDays;
    visualOnly = j['visualOnly'] as bool? ?? visualOnly;
  }

  ScreeningSettings copy() => ScreeningSettings()..read(toJson());
}

/// Upload state of a delivery saved on this phone.
enum SyncState { local, queued, uploaded, failed }

/// Account, squad, sessions and settings, kept in the phone's database. On this phone only, that is all.
/// With a team server they are a cache kept in step with it: changes go into an outbox that is sent in
/// order whenever the server can be reached.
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

  LocalDb get _db => Pipeline.instance.db;
  Api get _api => Api.instance;
  Timer? _retry;

  /// True when movx runs on this phone only, with no team server.
  bool get onPhone => account?.onPhone ?? false;

  Future<void> load() async {
    try {
      appVersion = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    await _api.load();
    await _db.open();
    _api.onSessionEnded = () {
      if (account != null && !onPhone) unawaited(signOut(reason: 'Your session ended. Sign in again.'));
    };
    var acc = await _db.doc('account');
    // Version 1.6 kept a profile (name and role) on the phone before there were accounts.
    if (acc != null && acc['id'] == null && acc['name'] != null) {
      acc = Account.phone(name: acc['name'] as String, academy: acc['academy'] as String? ?? '', role: acc['role'] == 'admin' ? 'admin' : 'coach');
      await _db.putDoc('account', acc);
      await _db.putDoc('owner', {'id': Account.phoneId});
    }
    account = acc == null || acc['id'] == null || (acc['phone'] != true && !_api.signedIn) ? null : Account(acc);
    bowlers
      ..clear()
      ..addAll((await _db.bowlers()).map(Bowler.fromJson));
    sessions
      ..clear()
      ..addAll((await _db.sessions()).map(NetSession.fromJson));
    settings.read(await _db.doc('settings'));
    autoUpload = (await _db.doc('prefs'))?['autoUpload'] as bool? ?? false;
    _outbox
      ..clear()
      ..addAll(await _db.outbox());
    if (onPhone) await _claimUnowned();
    unawaited(Pipeline.instance.purgeFrames(settings.frameDays));
    loaded = true;
    notifyListeners();
    if (account != null && !onPhone) unawaited(refresh());
  }

  static final _rng = Random.secure();

  /// Ids are made on the phone so records can be created offline; the time prefix keeps them in order.
  String newId(String prefix) {
    final t = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final r = List.generate(10, (_) => _rng.nextInt(36).toRadixString(36)).join();
    return '$prefix-$t$r';
  }

  // ---- account

  /// Use movx on this phone only. Brings back the squad from the last time, if there was one.
  /// Set when a coach has just started on this phone: the shell shows the first-run welcome once (UX add).
  bool welcome = false;

  Future<void> startOnPhone({required String name, String academy = ''}) async {
    welcome = true;
    await _takeOver(Account.phoneId);
    account = Account(Account.phone(name: name.trim(), academy: academy.trim()));
    await _db.putDoc('account', account!.json);
    await _claimUnowned();
    signedOutReason = null;
    notifyListeners();
  }

  /// On this phone only, one person can switch between the coach and admin views.
  Future<void> switchRole(Role role) async {
    account = Account({...account!.json, 'role': role.name});
    await _db.putDoc('account', account!.json);
    notifyListeners();
  }

  /// Signing in to a team server. A coach who used movx on this phone first takes their squad and
  /// sessions along (they upload in the background); deliveries stay on the phone until uploaded.
  Future<void> signIn(String email, String password) async {
    final user = await _api.login(email.trim(), password);
    signedOutReason = null;
    final next = Account(user);
    if (await _owner() == Account.phoneId && next.role == Role.coach) {
      for (final b in bowlers) {
        _queue('bowler', b.id);
      }
      for (final s in sessions) {
        _queue('session', s.id);
      }
      await _saveOutbox();
      for (final a in await Pipeline.instance.list()) {
        if (a.json['coachId'] != Account.phoneId) continue;
        a.json['coachId'] = next.id;
        await a.save();
      }
      await _db.putDoc('owner', {'id': next.id});
    } else {
      await _takeOver(next.id);
    }
    account = next;
    await _db.putDoc('account', user);
    await _claimUnowned();
    notifyListeners();
    await refresh();
  }

  Future<String?> _owner() async => (await _db.doc('owner'))?['id'] as String?;

  /// The squad, sessions and outbox on the phone belong to one account at a time. A different person
  /// doesn't see the last one's; the phone-only squad is put aside and comes back with phone mode.
  Future<void> _takeOver(String id) async {
    final owner = await _owner();
    if (owner == id) return;
    if (owner == Account.phoneId) {
      await _db.putDoc('phoneSquad', {
        'bowlers': bowlers.map((b) => b.toJson()).toList(),
        'sessions': sessions.map((s) => s.toJson()).toList(),
      });
    }
    bowlers.clear();
    sessions.clear();
    _outbox.clear();
    if (id == Account.phoneId) {
      final parked = await _db.doc('phoneSquad');
      bowlers.addAll(((parked?['bowlers'] as List?) ?? []).map((e) => Bowler.fromJson(e as Map<String, dynamic>)));
      sessions.addAll(((parked?['sessions'] as List?) ?? []).map((e) => NetSession.fromJson(e as Map<String, dynamic>)));
      await _db.putDoc('phoneSquad', null);
    }
    await _saveSquad();
    await _saveOutbox();
    await _db.putDoc('owner', {'id': id});
  }

  /// Deliveries from before accounts existed belong to whoever uses the phone first.
  Future<void> _claimUnowned() async {
    for (final a in await Pipeline.instance.list()) {
      if (a.json['coachId'] != null) continue;
      a.json['coachId'] = account!.id;
      await a.save();
    }
  }

  Future<void> register({required String email, required String password, required String name, String academy = ''}) =>
      _api.register(email: email.trim(), password: password, name: name.trim(), academy: academy.trim());

  Future<void> changePassword(String current, String next) async {
    await _api.changePassword(current, next);
    account = Account(await _api.me());
    await _db.putDoc('account', account!.json);
    notifyListeners();
  }

  Future<void> signOut({String? reason}) async {
    if (!onPhone) await _api.logout();
    account = null;
    signedOutReason = reason;
    await _db.putDoc('account', null);
    notifyListeners();
  }

  /// Admin: a new screening policy for every phone (FR-M5-07). Saving makes a new version.
  Future<void> saveScreening(ScreeningSettings next) async {
    next = next.copy()..version = settings.version + 1;
    if (!onPhone) next.read(await _api.putScreening(next.toJson()));
    settings.read(next.toJson());
    await _db.putDoc('settings', settings.toJson());
    unawaited(Pipeline.instance.purgeFrames(settings.frameDays));
    notifyListeners();
  }

  Future<void> setAutoUpload(bool v) async {
    autoUpload = v;
    await _db.putDoc('prefs', {'autoUpload': v});
    notifyListeners();
  }

  /// Pulls the account, squad, sessions and settings from the server, then sends anything waiting.
  Future<void> refresh() async {
    if (account == null || onPhone) return;
    try {
      account = Account(await _api.me());
      await _db.putDoc('account', account!.json);
      settings.read(await _api.screening());
      await _db.putDoc('settings', settings.toJson());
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

  Future<void> _saveSquad() =>
      _db.saveSquad(bowlers.map((b) => b.toJson()).toList(), sessions.map((s) => s.toJson()).toList());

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
    // Removing a bowler is how consent is withdrawn, so their deliveries and frames go from the phone too,
    // as the server deletes its copies (A6, FR-M10-04).
    final theirs = <String>{b.id};
    final p = Pipeline.instance;
    for (final a in await p.list()) {
      if (a.bowlerId != b.id) continue;
      theirs.add(a.id);
      await p.backend.delete(a.id);
      await p.db.deleteDelivery(a.id);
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
    if (onPhone) return;
    a.json
      ..['sync'] = 'queued'
      ..['syncError'] = null;
    await a.save();
    await _enqueue('delivery', a.id);
  }

  /// The coach changed the bowler on a delivery the server already has: send the new details (frames stay).
  Future<void> detailsChanged(Analysis a) async {
    if (syncOf(a) == SyncState.uploaded) await _enqueue('deliveryInfo', a.id);
  }

  /// A run the app declined to measure, for the admin's coverage numbers (FR-M5-04).
  Future<void> attemptLogged(String id) => _enqueue('attempt', id);

  Future<void> correctionChanged(Analysis a) async {
    if (syncOf(a) == SyncState.uploaded || syncOf(a) == SyncState.queued) await _enqueue('correction', a.id);
  }

  Future<void> deliveryDeleted(Analysis a) async {
    _outbox.removeWhere((o) => o['id'] == a.id);
    if (syncOf(a) != SyncState.local) await _enqueue('deleteDelivery', a.id);
  }

  Future<List<Analysis>>? _cached;

  /// One shared deliveries list for the tabs (kept alive in an IndexedStack), loaded once and again only
  /// after [deliveriesChanged], so switching tabs doesn't reload every list (UX code findings).
  Future<List<Analysis>> cachedDeliveries() => _cached ??= deliveries();

  /// Something added, changed or removed a delivery: the next [cachedDeliveries] loads again.
  void deliveriesChanged() {
    _cached = null;
    notifyListeners();
  }

  /// This coach's deliveries: everything saved on this phone, plus anything on the server from other
  /// phones or an earlier install. Admin reviews on the server show up on the phone's copies too.
  Future<List<Analysis>> deliveries() async {
    if (account == null) return [];
    // A shared phone keeps each coach's deliveries apart.
    final local = (await Pipeline.instance.list()).where((a) => a.json['coachId'] == account!.id).toList();
    if (onPhone) return local;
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

  // ---- team data for the admin views (A11): one interface, a phone and a server implementation

  /// Where the admin views read from: the team server, or on this phone only, the phone itself.
  TeamData get team => onPhone ? PhoneTeamData(this) : ServerTeamData(_api);

  Future<List<Analysis>> teamDeliveries({String? review}) => team.deliveries(review: review);
  Future<List<Bowler>> teamBowlers() => team.bowlers();
  Future<Map<String, dynamic>> overview() => team.overview();
  Future<List<Map<String, dynamic>>> activity({int limit = 60}) => team.activity(limit: limit);
  Future<String> labelsCsv() => team.labelsCsv();

  /// The admin confirms AH and BR and sorts the clip (UC5). The confirmed frames become its label.
  Future<void> review(Analysis a, {required int ah, required int br, required String bin}) async {
    await team.review(a, ah: ah, br: br, bin: bin);
    notifyListeners();
  }

  // ---- outbox

  Future<void> _saveOutbox() => _db.saveOutbox(_outbox);

  void _queue(String kind, String id) {
    if (!_outbox.any((o) => o['kind'] == kind && o['id'] == id)) _outbox.add({'kind': kind, 'id': id});
  }

  /// Notes a change for the team server. On this phone only there is nowhere to send it.
  Future<void> _enqueue(String kind, String id, {bool flush = true}) async {
    if (account != null && !onPhone) {
      _queue(kind, id);
      await _saveOutbox();
    }
    notifyListeners();
    if (flush) unawaited(sync());
  }

  /// Sends the outbox now. Safe to call any time; every request is an idempotent upsert or delete.
  Future<void> sync() async {
    final before = _outbox.length;
    await _flush();
    if (_outbox.length != before) _cached = null;
    notifyListeners();
  }

  Future<void> _flush() async {
    if (syncing || account == null || onPhone || account!.role != Role.coach) return;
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
            'consentBy': b.consentBy,
            'guardianName': b.guardianName,
            'childAgrees': b.childAgrees,
            'consentResearch': b.consentResearch,
            'consentReviewedAt': _iso(b.consentReviewedAt),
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
          ..['syncError'] = null;
        await a.save();
      case 'deliveryInfo':
        final a = await Pipeline.instance.load(id);
        if (a != null) await _api.putDelivery(id, deliveryBody(a));
      case 'correction':
        final a = await Pipeline.instance.load(id);
        if (a != null) {
          await _ignore404(() => _api.correct(id, a.json['correctedAh'] as int?, a.json['correctedBr'] as int?,
              measurement: a.measurement?.json));
        }
      case 'attempt':
        final at = (await Pipeline.instance.attempts()).where((x) => x['id'] == id).firstOrNull;
        if (at != null) {
          await _api.putAttempt(id, {
            for (final k in ['bowlerId', 'createdAt', 'code', 'stage', 'message', 'detail', 'pass2Model', 'policyVersion', 'appVersion'])
              k: at[k],
          });
        }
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
      // 1.13: capture, policy and model provenance (FR-M10-07, FR-M13-01, FR-M13-03); older servers ignore them.
      'captureFps', 'playFps', 'fps', 'fpsAssumed', 'durationMs', 'armVisibility', 'policyVersion', 'models',
      // 1.15: the screening set's delivery type (F1).
      'deliveryType',
    ];
    return {for (final k in keys) k: a.json[k], 'appVersion': a.json['appVersion'] ?? appVersion, 'measurement': a.measurement?.json};
  }

  Future<Uint8List> _framesZip(Analysis a) async {
    final archive = Archive();
    for (var i = 0; i <= a.windowEnd - a.windowStart; i++) {
      final bytes = await Pipeline.instance.backend.frameBytes(a.id, i);
      if (bytes == null) continue;
      // JPEGs are already compressed: store them as they are.
      archive.addFile(ArchiveFile.bytes('${i.toString().padLeft(5, '0')}.jpg', bytes)..compression = CompressionType.none);
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
  }
}

/// The app's version from pubspec, read once at start (NFR-M3). Uploads and results carry it.
String appVersion = '';
