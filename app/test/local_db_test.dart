import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:movx/backend.dart';
import 'package:movx/local_db_native.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The analysis folders and the JSON files a 1.6 or 1.7 install left behind.
class FakeBackend extends Backend {
  FakeBackend(this.stores, this.analyses) : super((_, _) {});
  final Map<String, Map<String, dynamic>> stores;
  final Map<String, Map<String, dynamic>> analyses;

  @override
  Future<Map<String, dynamic>?> readStore(String name) async => stores[name];
  @override
  Future<void> writeStore(String name, Map<String, dynamic> json) async => stores[name] = json;
  @override
  Future<List<String>> ids() async => analyses.keys.toList();
  @override
  Future<Map<String, dynamic>?> load(String id) async => analyses[id];
  @override
  Future<List<Map<String, dynamic>>> list() async => analyses.values.toList();
  @override
  Future<void> save(String id, Map<String, dynamic> json) async => analyses[id] = json;
  @override
  Future<void> delete(String id) async => analyses.remove(id);

  @override
  bool get recordsHighSpeed => false;
  @override
  Future<String?> pickVideo() async => null;
  @override
  Future<String?> recordVideo() async => null;
  @override
  Future<String> putDemoVideo(Uint8List bytes) async => 'demo';
  @override
  Future<String> analyze(String video, String pass2Model, {required String id, Map<String, Object?> meta = const {}}) async => id;
  @override
  Future<void> cancel() async {}
  @override
  Future<Uint8List?> frameBytes(String id, int index) async => null;
  @override
  ImageProvider frame(String id, int index) => throw UnimplementedError();
}

Map<String, dynamic> delivery(String id, int createdAt) =>
    {'id': id, 'createdAt': createdAt, 'bowlerId': 'b1', 'ah': 10, 'br': 20, 'keypoints': List.filled(51, 0.5)};

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() async => deleteDatabase(p.join(await getDatabasesPath(), 'movx.db')));

  test('a 1.6 install moves into the database on first start', () async {
    final backend = FakeBackend({
      'account': {'name': 'Old Coach', 'role': 'coach'},
      'settings': {'minScore': 0.6, 'maxSpread': 1},
      'squad': {
        'bowlers': [
          {'id': 'b1', 'alias': 'Zed', 'arm': 'right', 'style': 'pace', 'consent': true, 'consentAt': 1700000000000, 'under18': false},
          {'id': 'b2', 'alias': 'amir', 'consent': false},
        ],
        'sessions': [
          {'id': 's1', 'startedAt': 1700000000000, 'endedAt': null, 'location': 'Nets', 'camera': 'Pixel'},
        ],
      },
      'outbox': {
        'ops': [
          {'kind': 'bowler', 'id': 'b1'},
          {'kind': 'session', 'id': 's1'},
        ],
      },
    }, {
      'd1': delivery('d1', 1000),
      'd2': delivery('d2', 3000),
    });
    final db = SqliteDb(backend);
    await db.open();

    expect(await db.doc('account'), {'name': 'Old Coach', 'role': 'coach'});
    expect(await db.doc('owner'), {'id': 'phone'});
    expect((await db.doc('settings'))!['minScore'], 0.6);

    final bowlers = await db.bowlers();
    expect(bowlers.map((b) => b['alias']), ['amir', 'Zed']); // by name, ignoring case
    expect(bowlers.last['consent'], true);
    expect(bowlers.last['consentAt'], '2023-11-14T22:13:20.000Z');
    expect(bowlers.first['arm'], 'right');

    final sessions = await db.sessions();
    expect(sessions.single['startedAt'], '2023-11-14T22:13:20.000Z');
    expect(sessions.single['endedAt'], isNull);

    expect(await db.outbox(), [
      {'kind': 'bowler', 'id': 'b1'},
      {'kind': 'session', 'id': 's1'},
    ]);

    // The analysis folders are indexed on first list, newest first, without keypoints.
    final list = await db.deliveries();
    expect(list.map((d) => d['id']), ['d2', 'd1']);
    expect(list.first.containsKey('keypoints'), isFalse);
    await db.close();
  });

  test('squad, outbox, documents and the delivery index round-trip', () async {
    final backend = FakeBackend({}, {'d1': delivery('d1', 1000)});
    final db = SqliteDb(backend);
    await db.open();
    expect(await db.doc('owner'), isNull); // a new install has no owner yet

    await db.putDoc('account', {'id': 'phone', 'phone': true, 'name': 'T'});
    await db.saveSquad([
      {'id': 'b1', 'alias': 'A', 'arm': 'left', 'style': 'spin', 'consent': true, 'consentAt': '2026-11-17T10:00:00.000Z', 'under18': true, 'notes': 'n', 'coachName': ''},
    ], [
      {'id': 's1', 'startedAt': '2026-11-17T09:00:00.000Z', 'endedAt': '2026-11-17T10:00:00.000Z', 'location': 'L', 'camera': 'C'},
    ]);
    await db.saveOutbox([
      {'kind': 'delivery', 'id': 'd1'},
    ]);
    expect((await db.bowlers()).single, {
      'id': 'b1', 'alias': 'A', 'arm': 'left', 'style': 'spin', 'consent': true, 'consentAt': '2026-11-17T10:00:00.000Z',
      'under18': true, 'notes': 'n', 'coachName': '',
    });
    expect((await db.sessions()).single['endedAt'], '2026-11-17T10:00:00.000Z');
    expect(await db.outbox(), [
      {'kind': 'delivery', 'id': 'd1'},
    ]);

    // A15: one row and the outbox in one transaction.
    await db.putSquadRow('bowlers', 'b2', {'id': 'b2', 'alias': 'B', 'consent': false}, outbox: [
      {'kind': 'delivery', 'id': 'd1'},
      {'kind': 'bowler', 'id': 'b2'},
    ]);
    expect((await db.bowlers()).map((b) => b['alias']), ['A', 'B']);
    expect((await db.outbox()).last, {'kind': 'bowler', 'id': 'b2'});
    await db.putSquadRow('bowlers', 'b2', null);
    expect((await db.bowlers()).map((b) => b['alias']), ['A']);

    // Saving the squad again replaces it.
    await db.saveSquad([], []);
    expect(await db.bowlers(), isEmpty);
    await db.putDoc('account', null);
    expect(await db.doc('account'), isNull);

    // A new analysis is indexed by the app; a folder deleted behind its back drops out at the next start.
    expect((await db.deliveries()).length, 1);
    await db.putDelivery({...delivery('d9', 5000), 'coachId': 'phone', 'bin': 'clean'});
    final list = await db.deliveries();
    expect(list.map((d) => d['id']), ['d9', 'd1']);
    expect(list.first['bin'], 'clean');
    await db.deleteDelivery('d9');
    expect((await db.deliveries()).map((d) => d['id']), ['d1']);
    await db.close();

    backend.analyses.remove('d1');
    final again = SqliteDb(backend);
    await again.open();
    expect(await again.deliveries(), isEmpty);
    expect((await again.doc('owner')), isNull);
    await again.close();
  });

  test('TC-28: a version 1 database upgrades to the current version and keeps its data', () async {
    final path = p.join(await getDatabasesPath(), 'movx.db');
    final v1 = await openDatabase(path, version: 1, onCreate: (db, _) async {
      await db.execute('CREATE TABLE docs (name TEXT PRIMARY KEY, json TEXT NOT NULL)');
      await db.execute('''CREATE TABLE deliveries (
          id TEXT PRIMARY KEY, coach_id TEXT, bowler_id TEXT, session_id TEXT, created_at INTEGER NOT NULL,
          bin TEXT, reviewed_at INTEGER, sync TEXT, summary TEXT NOT NULL)''');
      await db.execute('CREATE TABLE bowlers (id TEXT PRIMARY KEY, alias TEXT NOT NULL, arm TEXT NOT NULL, style TEXT NOT NULL, '
          'consent INTEGER NOT NULL, consent_at TEXT, under18 INTEGER NOT NULL, notes TEXT NOT NULL, coach_name TEXT NOT NULL)');
      await db.execute('CREATE TABLE sessions (id TEXT PRIMARY KEY, started_at TEXT NOT NULL, ended_at TEXT, '
          'location TEXT NOT NULL, camera TEXT NOT NULL)');
      await db.execute('CREATE TABLE outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, id TEXT NOT NULL)');
      await db.insert('docs', {'name': 'account', 'json': '{"name":"Kept"}'});
    });
    await v1.close();

    final db = SqliteDb(FakeBackend({}, {}));
    await db.open();
    expect(await db.doc('account'), {'name': 'Kept'});
    expect(await db.measurements(), isEmpty);
    await db.putMeasurement({'deliveryId': 'd1', 'ah': 10, 'br': 20, 'algorithm': 'elbow-2d-2', 'value': 4.2});
    await db.addAttempt({'id': 'a1', 'createdAt': 5, 'code': 'no_bowler', 'stage': 'Scanning'});
    expect((await db.measurements())['d1']!['value'], 4.2);
    expect((await db.attempts()).single['code'], 'no_bowler');
    // Version 3: the consent record rides along with the bowler.
    await db.saveSquad([
      {'id': 'b1', 'alias': 'A', 'consent': true, 'consentBy': 'guardian', 'guardianName': 'P', 'childAgrees': true, 'consentResearch': true},
    ], []);
    final b = (await db.bowlers()).single;
    expect([b['consentBy'], b['guardianName'], b['childAgrees'], b['consentResearch']], ['guardian', 'P', true, true]);
    // Deleting the delivery takes its measurement with it.
    await db.deleteDelivery('d1');
    expect(await db.measurements(), isEmpty);
    await db.close();
  });
}
