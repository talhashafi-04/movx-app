import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'backend.dart';
import 'local_db.dart';

LocalDb createLocalDb(Backend backend) => SqliteDb(backend);

/// SQLite on the phone. Version 2 added measurements and attempts (revamp v1.13). Schema version 1:
///   docs(name, json)                       account, settings, prefs, owner
///   bowlers(id, alias, arm, style, consent, consent_at, under18, notes, coach_name)
///   sessions(id, started_at, ended_at, location, camera)
///   deliveries(id, coach_id, bowler_id, session_id, created_at, bin, reviewed_at, sync, summary)
///   outbox(seq, kind, id)                  changes waiting for the team server, in order
/// Version 3: bowlers.consent_record (JSON). Version 2:
///   measurements(delivery_id, ah, br, algorithm, json)   2D extension, error band, verdict (A4)
///   attempts(id, created_at, code, stage, json)          rejected and failed runs, no frames (A5)
class SqliteDb extends LocalDb {
  SqliteDb(super.backend);
  late Database _db;
  bool _reconciled = false;

  @override
  Future<void> open() async {
    _db = await openDatabase(
      p.join(await getDatabasesPath(), 'movx.db'),
      version: migrations.length + 1,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onUpgrade: (db, from, to) async {
        // Numbered steps, all in sqflite's upgrade transaction (NFR-M2): migrations[0] takes 1 to 2.
        for (var v = from; v < to; v++) {
          await migrations[v - 1](db);
        }
      },
      onCreate: (db, _) async {
        final b = db.batch()
          ..execute('CREATE TABLE docs (name TEXT PRIMARY KEY, json TEXT NOT NULL)')
          ..execute('''CREATE TABLE bowlers (
              id TEXT PRIMARY KEY, alias TEXT NOT NULL, arm TEXT NOT NULL, style TEXT NOT NULL,
              consent INTEGER NOT NULL, consent_at TEXT, under18 INTEGER NOT NULL, notes TEXT NOT NULL,
              coach_name TEXT NOT NULL)''')
          ..execute('''CREATE TABLE sessions (
              id TEXT PRIMARY KEY, started_at TEXT NOT NULL, ended_at TEXT, location TEXT NOT NULL,
              camera TEXT NOT NULL)''')
          ..execute('''CREATE TABLE deliveries (
              id TEXT PRIMARY KEY, coach_id TEXT, bowler_id TEXT, session_id TEXT, created_at INTEGER NOT NULL,
              bin TEXT, reviewed_at INTEGER, sync TEXT, summary TEXT NOT NULL)''')
          ..execute('CREATE INDEX deliveries_coach ON deliveries (coach_id, created_at)')
          ..execute('CREATE TABLE outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, id TEXT NOT NULL)');
        await b.commit(noResult: true);
        for (final m in migrations) {
          await m(db);
        }
        await _importJsonStores(db);
      },
    );
  }

  /// Schema steps after version 1, in order. Never edit one that has shipped; add the next.
  static final List<Future<void> Function(DatabaseExecutor)> migrations = [
    // 1 -> 2 (app 1.13): measurements and the attempt log. Old deliveries get their measurement computed on
    // first load (MeasurementService).
    (db) async {
      await db.execute('''CREATE TABLE measurements (
          delivery_id TEXT PRIMARY KEY, ah INTEGER NOT NULL, br INTEGER NOT NULL, algorithm TEXT NOT NULL,
          json TEXT NOT NULL)''');
      await db.execute('''CREATE TABLE attempts (
          id TEXT PRIMARY KEY, created_at INTEGER NOT NULL, code TEXT NOT NULL, stage TEXT, json TEXT NOT NULL)''');
      await db.execute('CREATE INDEX attempts_created ON attempts (created_at)');
    },
    // 2 -> 3 (app 1.15): the rest of the consent record (who, guardian, child's agreement, research, review),
    // as JSON so later fields need no migration.
    (db) async {
      await db.execute("ALTER TABLE bowlers ADD COLUMN consent_record TEXT NOT NULL DEFAULT '{}'");
    },
  ];

  Future<void> close() => _db.close();

  /// Versions before 1.8 kept these as JSON files next to the analyses.
  Future<void> _importJsonStores(Database db) async {
    for (final name in ['account', 'settings', 'prefs']) {
      final j = await backend.readStore(name);
      if (j != null) await db.insert('docs', {'name': name, 'json': jsonEncode(j)});
    }
    final squad = await backend.readStore('squad');
    for (final b in ((squad?['bowlers'] as List?) ?? []).cast<Map<String, dynamic>>()) {
      await db.insert('bowlers', _bowlerRow(b), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final s in ((squad?['sessions'] as List?) ?? []).cast<Map<String, dynamic>>()) {
      await db.insert('sessions', _sessionRow(s), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final o in (((await backend.readStore('outbox'))?['ops'] as List?) ?? []).cast<Map<String, dynamic>>()) {
      await db.insert('outbox', {'kind': o['kind'], 'id': o['id']});
    }
    if (squad != null || await backend.readStore('account') != null) {
      await db.insert('docs', {'name': 'owner', 'json': jsonEncode({'id': _ownerOf(await backend.readStore('account'))})});
    }
  }

  static String? _ownerOf(Map<String, dynamic>? account) =>
      account == null ? null : account['id'] as String? ?? (account['name'] != null ? 'phone' : null);

  // Older squads stored times as milliseconds; now they are ISO strings.
  static String? _iso(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v).toUtc().toIso8601String() : v as String?;

  static Map<String, Object?> _bowlerRow(Map<String, dynamic> b) => {
        'id': b['id'],
        'alias': b['alias'] ?? '',
        'arm': b['arm'] ?? 'right',
        'style': b['style'] ?? 'pace',
        'consent': b['consent'] == true ? 1 : 0,
        'consent_at': _iso(b['consentAt']),
        'under18': b['under18'] == true ? 1 : 0,
        'notes': b['notes'] ?? '',
        'coach_name': b['coachName'] ?? '',
        'consent_record': jsonEncode({for (final k in _consentKeys) k: b[k]}),
      };

  static const _consentKeys = ['consentBy', 'guardianName', 'childAgrees', 'consentResearch', 'consentReviewedAt'];

  static Map<String, dynamic> _bowlerJson(Map<String, Object?> r) => {
        'id': r['id'],
        'alias': r['alias'],
        'arm': r['arm'],
        'style': r['style'],
        'consent': r['consent'] == 1,
        'consentAt': r['consent_at'],
        'under18': r['under18'] == 1,
        'notes': r['notes'],
        'coachName': r['coach_name'],
        ...(jsonDecode(r['consent_record'] as String? ?? '{}') as Map<String, dynamic>)..removeWhere((_, v) => v == null),
      };

  static Map<String, Object?> _sessionRow(Map<String, dynamic> s) => {
        'id': s['id'],
        'started_at': _iso(s['startedAt']),
        'ended_at': _iso(s['endedAt']),
        'location': s['location'] ?? '',
        'camera': s['camera'] ?? '',
      };

  static Map<String, dynamic> _sessionJson(Map<String, Object?> r) => {
        'id': r['id'],
        'startedAt': r['started_at'],
        'endedAt': r['ended_at'],
        'location': r['location'],
        'camera': r['camera'],
      };

  @override
  Future<Map<String, dynamic>?> doc(String name) async {
    final r = await _db.query('docs', where: 'name = ?', whereArgs: [name]);
    return r.isEmpty ? null : jsonDecode(r.first['json'] as String) as Map<String, dynamic>;
  }

  @override
  Future<void> putDoc(String name, Map<String, dynamic>? json) async {
    if (json == null) {
      await _db.delete('docs', where: 'name = ?', whereArgs: [name]);
    } else {
      await _db.insert('docs', {'name': name, 'json': jsonEncode(json)}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  @override
  Future<List<Map<String, dynamic>>> bowlers() async =>
      (await _db.query('bowlers', orderBy: 'alias COLLATE NOCASE')).map(_bowlerJson).toList();

  @override
  Future<List<Map<String, dynamic>>> sessions() async =>
      (await _db.query('sessions', orderBy: 'started_at DESC')).map(_sessionJson).toList();

  @override
  Future<void> saveSquad(List<Map<String, dynamic>> bowlers, List<Map<String, dynamic>> sessions) =>
      _db.transaction((t) async {
        await t.delete('bowlers');
        await t.delete('sessions');
        for (final b in bowlers) {
          await t.insert('bowlers', _bowlerRow(b));
        }
        for (final s in sessions) {
          await t.insert('sessions', _sessionRow(s));
        }
      });

  @override
  Future<void> putSquadRow(String table, String id, Map<String, dynamic>? json, {List<Map<String, dynamic>>? outbox}) =>
      _db.transaction((t) async {
        if (json == null) {
          await t.delete(table, where: 'id = ?', whereArgs: [id]);
        } else {
          await t.insert(table, table == 'bowlers' ? _bowlerRow(json) : _sessionRow(json), conflictAlgorithm: ConflictAlgorithm.replace);
        }
        if (outbox != null) {
          await t.delete('outbox');
          for (final o in outbox) {
            await t.insert('outbox', {'kind': o['kind'], 'id': o['id']});
          }
        }
      });

  @override
  Future<List<Map<String, dynamic>>> outbox() async =>
      (await _db.query('outbox', orderBy: 'seq')).map((r) => {'kind': r['kind'], 'id': r['id']}).toList();

  @override
  Future<void> saveOutbox(List<Map<String, dynamic>> ops) => _db.transaction((t) async {
        await t.delete('outbox');
        for (final o in ops) {
          await t.insert('outbox', {'kind': o['kind'], 'id': o['id']});
        }
      });

  @override
  Future<List<Map<String, dynamic>>> deliveries() async {
    if (!_reconciled) await _reconcile();
    return (await _db.query('deliveries', columns: ['summary'], orderBy: 'created_at DESC'))
        .map((r) => jsonDecode(r['summary'] as String) as Map<String, dynamic>)
        .toList();
  }

  /// The pipeline writes each new delivery's folder itself, and older versions had no index. Once per
  /// start, add folders the index is missing and drop entries whose folder is gone.
  Future<void> _reconcile() async {
    final onDisk = (await backend.ids()).toSet();
    final indexed = (await _db.query('deliveries', columns: ['id'])).map((r) => r['id'] as String).toSet();
    for (final id in onDisk.difference(indexed)) {
      final j = await backend.load(id);
      if (j != null) await putDelivery(j);
    }
    for (final id in indexed.difference(onDisk)) {
      await _db.delete('deliveries', where: 'id = ?', whereArgs: [id]);
    }
    _reconciled = true;
  }

  @override
  Future<void> putDelivery(Map<String, dynamic> json) => _db.insert(
      'deliveries',
      {
        'id': json['id'],
        'coach_id': json['coachId'],
        'bowler_id': json['bowlerId'],
        'session_id': json['sessionId'],
        'created_at': json['createdAt'],
        'bin': json['bin'],
        'reviewed_at': json['reviewedAt'],
        'sync': json['sync'],
        'summary': jsonEncode(deliverySummary(json)),
      },
      conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<void> deleteDelivery(String id) => _db.transaction((t) async {
        await t.delete('deliveries', where: 'id = ?', whereArgs: [id]);
        await t.delete('measurements', where: 'delivery_id = ?', whereArgs: [id]);
      });

  @override
  Future<Map<String, Map<String, dynamic>>> measurements() async => {
        for (final r in await _db.query('measurements', columns: ['delivery_id', 'json']))
          r['delivery_id'] as String: jsonDecode(r['json'] as String) as Map<String, dynamic>,
      };

  /// One row upserted, not a table rewrite (A15).
  @override
  Future<void> putMeasurement(Map<String, dynamic> m) => _db.insert(
      'measurements',
      {'delivery_id': m['deliveryId'], 'ah': m['ah'], 'br': m['br'], 'algorithm': m['algorithm'], 'json': jsonEncode(m)},
      conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<List<Map<String, dynamic>>> attempts() async =>
      (await _db.query('attempts', columns: ['json'], orderBy: 'created_at DESC', limit: 500))
          .map((r) => jsonDecode(r['json'] as String) as Map<String, dynamic>)
          .toList();

  @override
  Future<void> addAttempt(Map<String, dynamic> a) => _db.insert(
      'attempts', {'id': a['id'], 'created_at': a['createdAt'], 'code': a['code'], 'stage': a['stage'], 'json': jsonEncode(a)},
      conflictAlgorithm: ConflictAlgorithm.replace);
}
