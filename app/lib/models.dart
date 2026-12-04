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

  /// The server's row version this phone last saw (1.16); sent back as If-Match. Null until first synced.
  int? version;

  /// A year after it was given or last reviewed, the coach is asked to review consent.
  bool get consentReviewDue {
    final since = consentReviewedAt ?? consentAt;
    return consent && since != null && DateTime.now().difference(since).inDays >= 365;
  }

  /// Consent is recorded and not overdue for its yearly review: only then can new deliveries be recorded.
  bool get canRecord => consent && !consentReviewDue;

  /// Why [canRecord] is false, for the line under a disabled Record button.
  String? get recordBlock => !consent
      ? 'Record consent (Edit) before recording this bowler.'
      : consentReviewDue
          ? 'Review consent with the bowler (Edit) before recording again; it is reviewed once a year.'
          : null;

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
        'version': ?version,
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
      )..version = (j['version'] as num?)?.toInt();
}

/// A practice session: where and when a set of deliveries was recorded (Session entity, Sec. 5.7).
class NetSession {
  NetSession({required this.id, required this.startedAt, this.location = '', this.camera = '', this.endedAt});
  final String id;
  final DateTime startedAt;
  String location;
  String camera;
  DateTime? endedAt;
  int? version; // the server's row version last seen (1.16), sent back as If-Match
  bool get open => endedAt == null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'startedAt': _iso(startedAt),
        'endedAt': _iso(endedAt),
        'location': location,
        'camera': camera,
        'version': ?version,
      };
  static NetSession fromJson(Map<String, dynamic> j) => NetSession(
        id: j['id'] as String,
        startedAt: _date(j['startedAt'])!,
        endedAt: _date(j['endedAt']),
        location: j['location'] as String? ?? '',
        camera: j['camera'] as String? ?? '',
      )..version = (j['version'] as num?)?.toInt();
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

  /// A band wider than this many degrees is too uncertain to call: the verdict is Can't tell (FR-M5-06).
  double maxBand = 10;

  /// Visual-only mode (mid report 9.1 fallback): coaches see frames and the angle curve, no number.
  bool visualOnly = false;

  /// Delivery-window frames are deleted this many days after recording; keypoints and the measurement stay
  /// (FR-M10-05). 0 keeps them. A year by default, to match the yearly consent review.
  int frameDays = 365;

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
        'maxBand': maxBand,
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
    maxBand = n('maxBand')?.toDouble() ?? maxBand;
    frameDays = n('frameDays')?.toInt() ?? frameDays;
    visualOnly = j['visualOnly'] as bool? ?? visualOnly;
  }

  ScreeningSettings copy() => ScreeningSettings()..read(toJson());
}

/// Upload state of a delivery saved on this phone.
enum SyncState { local, queued, uploaded, failed }

