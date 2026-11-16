import 'package:flutter/foundation.dart';

import 'backend.dart';
import 'pipeline.dart';

/// Who is using the app. There is no server sign-in yet (planned with API auth in FYP-2),
/// so the profile lives on this phone and the role decides which screens open.
enum Role { coach, admin }

class Account {
  Account({required this.role, required this.name, this.academy = ''});
  final Role role;
  final String name;
  final String academy;

  Map<String, dynamic> toJson() => {'role': role.name, 'name': name, 'academy': academy};
  static Account fromJson(Map<String, dynamic> j) =>
      Account(role: Role.values.byName(j['role'] as String), name: j['name'] as String, academy: j['academy'] as String? ?? '');
}

enum Arm { right, left }

enum Style { pace, spin }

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
  });
  final String id;
  String alias;
  Arm arm;
  Style style;
  bool consent;
  DateTime? consentAt;
  bool under18;
  String notes;

  String get armLabel => arm == Arm.right ? 'Right-arm' : 'Left-arm';
  String get styleLabel => style == Style.pace ? 'pace' : 'spin';
  String get initials {
    final parts = alias.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return parts.length == 1 ? parts.first.substring(0, parts.first.length.clamp(0, 2)).toUpperCase() : '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'alias': alias,
        'arm': arm.name,
        'style': style.name,
        'consent': consent,
        'consentAt': consentAt?.millisecondsSinceEpoch,
        'under18': under18,
        'notes': notes,
      };
  static Bowler fromJson(Map<String, dynamic> j) => Bowler(
        id: j['id'] as String,
        alias: j['alias'] as String,
        arm: Arm.values.byName(j['arm'] as String? ?? 'right'),
        style: Style.values.byName(j['style'] as String? ?? 'pace'),
        consent: j['consent'] as bool? ?? false,
        consentAt: j['consentAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['consentAt'] as int),
        under18: j['under18'] as bool? ?? false,
        notes: j['notes'] as String? ?? '',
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'startedAt': startedAt.millisecondsSinceEpoch,
        'endedAt': endedAt?.millisecondsSinceEpoch,
        'location': location,
        'camera': camera,
      };
  static NetSession fromJson(Map<String, dynamic> j) => NetSession(
        id: j['id'] as String,
        startedAt: DateTime.fromMillisecondsSinceEpoch(j['startedAt'] as int),
        endedAt: j['endedAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['endedAt'] as int),
        location: j['location'] as String? ?? '',
        camera: j['camera'] as String? ?? '',
      );
}

/// Screening settings an admin can change (FR-M5-03). Each new result records the values it was made with.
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

/// Coach accounts as the admin sees them. Until the server has accounts this is a local list.
class CoachEntry {
  CoachEntry({required this.id, required this.name, this.academy = '', this.status = 'active', this.sample = false});
  final String id;
  final String name;
  final String academy;
  String status; // pending | active | disabled
  final bool sample;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'academy': academy, 'status': status, 'sample': sample};
  static CoachEntry fromJson(Map<String, dynamic> j) => CoachEntry(
        id: j['id'] as String,
        name: j['name'] as String,
        academy: j['academy'] as String? ?? '',
        status: j['status'] as String? ?? 'active',
        sample: j['sample'] as bool? ?? false,
      );
}

/// Everything besides the analyses themselves: account, squad, sessions, settings, coach list.
class Store extends ChangeNotifier {
  Store._();
  static final Store instance = Store._();

  bool loaded = false;

  /// The bowler the Analyze tab records next; set from a bowler's profile.
  final analyzeBowler = ValueNotifier<String?>(null);
  Account? account;
  final bowlers = <Bowler>[];
  final sessions = <NetSession>[];
  final settings = ScreeningSettings();
  final coaches = <CoachEntry>[];

  Backend get _b => Pipeline.instance.backend;

  Future<void> load() async {
    final acc = await _b.readStore('account');
    account = acc == null || acc['role'] == null ? null : Account.fromJson(acc);
    final squad = await _b.readStore('squad');
    bowlers
      ..clear()
      ..addAll(((squad?['bowlers'] as List?) ?? []).map((e) => Bowler.fromJson(e as Map<String, dynamic>)));
    sessions
      ..clear()
      ..addAll(((squad?['sessions'] as List?) ?? []).map((e) => NetSession.fromJson(e as Map<String, dynamic>)));
    settings.read(await _b.readStore('settings'));
    final c = await _b.readStore('coaches');
    coaches
      ..clear()
      ..addAll(((c?['coaches'] as List?) ?? _sampleCoaches).map((e) => CoachEntry.fromJson(e as Map<String, dynamic>)));
    loaded = true;
    notifyListeners();
  }

  static final _sampleCoaches = [
    {'id': 'c-sample-1', 'name': 'Coach A', 'academy': 'Academy one', 'status': 'active', 'sample': true},
    {'id': 'c-sample-2', 'name': 'Coach B', 'academy': 'Academy one', 'status': 'active', 'sample': true},
    {'id': 'c-sample-3', 'name': 'Coach C', 'academy': 'Club nets', 'status': 'pending', 'sample': true},
  ];

  String newId(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  Future<void> signIn(Account a) async {
    account = a;
    await _b.writeStore('account', a.toJson());
    if (a.role == Role.coach && !coaches.any((c) => !c.sample && c.name == a.name)) {
      coaches.insert(0, CoachEntry(id: newId('c'), name: a.name, academy: a.academy));
      await saveCoaches();
    }
    notifyListeners();
  }

  Future<void> signOut() async {
    account = null;
    await _b.writeStore('account', {'role': null});
    notifyListeners();
  }

  Future<void> _saveSquad() async {
    await _b.writeStore('squad', {
      'bowlers': bowlers.map((b) => b.toJson()).toList(),
      'sessions': sessions.map((s) => s.toJson()).toList(),
    });
    notifyListeners();
  }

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
  }

  Future<void> removeBowler(Bowler b) async {
    bowlers.removeWhere((x) => x.id == b.id);
    await _saveSquad();
  }

  Future<NetSession> startSession({required String location, required String camera}) async {
    for (final s in sessions.where((s) => s.open)) {
      s.endedAt = DateTime.now();
    }
    final s = NetSession(id: newId('s'), startedAt: DateTime.now(), location: location, camera: camera);
    sessions.insert(0, s);
    await _saveSquad();
    return s;
  }

  Future<void> endSession(NetSession s) async {
    s.endedAt = DateTime.now();
    await _saveSquad();
  }

  Future<void> saveSettings() async {
    await _b.writeStore('settings', settings.toJson());
    notifyListeners();
  }

  Future<void> saveCoaches() async {
    await _b.writeStore('coaches', {'coaches': coaches.map((c) => c.toJson()).toList()});
    notifyListeners();
  }
}
