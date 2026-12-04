import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api.dart';
import 'local_db.dart';
import 'models.dart';
import 'pipeline.dart';
import 'deliveries.dart';
import 'squad_repository.dart';
import 'sync_engine.dart';
import 'team_data.dart';

export 'errors.dart';
export 'models.dart';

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

  /// Changes waiting for the team server, and sending them (A15).
  late final SyncEngine outbox = SyncEngine(this);
  late final SquadRepository squad = SquadRepository(this, _api);
  late final DeliveryRepository deliveryRepo = DeliveryRepository(this, _api);
  bool get syncing => outbox.syncing;
  String? syncProblem;
  DateTime? lastSync;
  int get pending => outbox.pending;

  /// Shown on the sign-in screen after the session ended by itself (e.g. the account was disabled).
  String? signedOutReason;

  /// The bowler the Analyze tab records next; set from a bowler's profile.
  final analyzeBowler = ValueNotifier<String?>(null);

  LocalDb get _db => Pipeline.instance.db;
  Api get _api => Api.instance;

  /// The team server's address ('' when none is set), for the sign-in and account screens.
  String get server => _api.server;
  Future<void> setServer(String url) => _api.setServer(url);

  /// Coach accounts on the team server, for the admin screens (screens never call the server themselves).
  CoachAccounts get coaches => CoachAccounts(_api);

  /// Re-reads the screening policy from the server, in case another admin changed it.
  Future<Map<String, dynamic>> serverScreening() => _api.screening();

  /// True when movx runs on this phone only, with no team server.
  bool get onPhone => account?.onPhone ?? false;

  Future<void> load() async {
    try {
      appVersion = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    _api.appVersion = appVersion;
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
    await outbox.load();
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
        outbox.queue('bowler', b.id);
      }
      for (final s in sessions) {
        outbox.queue('session', s.id);
      }
      await outbox.save();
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
    outbox.clear();
    if (id == Account.phoneId) {
      final parked = await _db.doc('phoneSquad');
      bowlers.addAll(((parked?['bowlers'] as List?) ?? []).map((e) => Bowler.fromJson(e as Map<String, dynamic>)));
      sessions.addAll(((parked?['sessions'] as List?) ?? []).map((e) => NetSession.fromJson(e as Map<String, dynamic>)));
      await _db.putDoc('phoneSquad', null);
    }
    await saveSquad();
    await outbox.save();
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
    squad.reset();
    deliveryRepo.reset();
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
      if (account!.role == Role.coach) await outbox.flush();
      await squad.pull(full: true);
      deliveryRepo.reset(); // the next list load is a full pull too
      lastSync = DateTime.now();
      syncProblem = null;
    } on ApiException catch (e) {
      await handleApiError(e);
    }
    notifyListeners();
  }

  /// Rows other phones changed since the last pull (?updatedSince, FR-M11-08). A full pull at start-up and
  /// sign-in catches deletions; this one only adds and updates.
  Future<void> pullChanges() async {
    if (account == null || onPhone || !squad.pulled) return;
    try {
      await squad.pull(full: false);
    } on ApiException catch (e) {
      await handleApiError(e);
    }
    notifyListeners();
  }

  /// A request failed: a lost session signs out, anything else becomes the sync problem shown to the coach.
  Future<void> handleApiError(ApiException e) async {
    if (e.status == 401 && !_api.signedIn) {
      if (account != null) await signOut(reason: 'Your session ended. Sign in again.');
    } else {
      syncProblem = e.offline ? 'Offline. Changes will upload when the server can be reached.' : e.message;
    }
  }

  /// For the sync engine: tell listeners, and reload the deliveries list when [deliveries] changed.
  void changed({bool deliveries = false}) {
    if (deliveries) _cached = null;
    notifyListeners();
  }

  /// Sends the outbox now. Safe to call any time; every request is an idempotent upsert or delete.
  Future<void> sync() => outbox.sync();

  // ---- squad and sessions

  Future<void> saveSquad() =>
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
    await outbox.record('bowler', b.id, (ops) => _db.putSquadRow('bowlers', b.id, b.toJson(), outbox: ops));
  }

  /// The server deletes the bowler's deliveries with them; the phone keeps its copies, unlinked and not uploaded.
  Future<void> removeBowler(Bowler b) async {
    bowlers.removeWhere((x) => x.id == b.id);
    // Removing a bowler is how consent is withdrawn, so their deliveries and frames go from the phone too,
    // as the server deletes its copies (A6, FR-M10-04).
    final theirs = await dropDeliveries(bowlerId: b.id);
    outbox.removeWhere((o) => theirs.contains(o['id']) || o['id'] == b.id);
    // The squad row and the outbox in one write (A15).
    await outbox.record('deleteBowler', b.id, (ops) => _db.putSquadRow('bowlers', b.id, null, outbox: ops));
  }

  /// Deletes deliveries and their frames from this phone only: a bowler's ([bowlerId]) or the given [ids].
  /// Used when consent is withdrawn here or on another of the coach's phones. Returns the deleted ids.
  Future<Set<String>> dropDeliveries({String? bowlerId, Set<String> ids = const {}}) async {
    final gone = <String>{};
    final p = Pipeline.instance;
    for (final a in await p.list()) {
      if (a.bowlerId != bowlerId && !ids.contains(a.id)) continue;
      gone.add(a.id);
      await p.backend.delete(a.id);
      await p.db.deleteDelivery(a.id);
    }
    if (gone.isNotEmpty) deliveriesChanged();
    return gone;
  }

  Future<NetSession> startSession({required String location, required String camera}) async {
    for (final s in sessions.where((s) => s.open).toList()) {
      s.endedAt = DateTime.now();
      await outbox.record('session', s.id, (ops) => _db.putSquadRow('sessions', s.id, s.toJson(), outbox: ops), flush: false);
    }
    final s = NetSession(id: newId('s'), startedAt: DateTime.now(), location: location, camera: camera);
    sessions.insert(0, s);
    await outbox.record('session', s.id, (ops) => _db.putSquadRow('sessions', s.id, s.toJson(), outbox: ops));
    return s;
  }

  Future<void> endSession(NetSession s) async {
    s.endedAt = DateTime.now();
    await outbox.record('session', s.id, (ops) => _db.putSquadRow('sessions', s.id, s.toJson(), outbox: ops));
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
    await outbox.enqueue('delivery', a.id);
  }

  /// The coach changed the bowler on a delivery the server already has: send the new details (frames stay).
  Future<void> detailsChanged(Analysis a) async {
    if (syncOf(a) == SyncState.uploaded) await outbox.enqueue('deliveryInfo', a.id);
  }

  /// A run the app declined to measure, for the admin's coverage numbers (FR-M5-04).
  Future<void> attemptLogged(String id) => outbox.enqueue('attempt', id);

  Future<void> correctionChanged(Analysis a) async {
    if (syncOf(a) == SyncState.uploaded || syncOf(a) == SyncState.queued) await outbox.enqueue('correction', a.id);
  }

  Future<void> deliveryDeleted(Analysis a) async {
    outbox.removeWhere((o) => o['id'] == a.id);
    if (syncOf(a) != SyncState.local) await outbox.enqueue('deleteDelivery', a.id);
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

  /// This coach's deliveries, from the phone and the server (DeliveryRepository).
  Future<List<Analysis>> deliveries() => deliveryRepo.coachDeliveries();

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

}

/// The app's version from pubspec, read once at start (NFR-M3). Uploads and results carry it.
String appVersion = '';
