import 'dart:async';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'deliveries.dart';
import 'local_db.dart';
import 'measurement.dart';
import 'pipeline.dart';
import 'store.dart';

/// One change for the team server (A15, architecture 13.2). Each kind of change is its own class, in place
/// of a string switch, and every send is an idempotent upsert or delete so a retry is always safe.
abstract class SyncCommand {
  const SyncCommand(this.id);
  final String id;
  String get kind;
  Future<void> send(Api api, Store store);

  /// A command the server refused for good (e.g. no consent) can leave its reason on the delivery.
  Future<void> refused(String message) async {}

  /// Another device changed the row first (409). Return null once the change went through anyway, or the
  /// message to show when it is dropped and the server copy wins (the next pull brings it).
  Future<String?> resolveConflict(Api api, Store store, ApiException e) async => e.message;

  static final Map<String, SyncCommand Function(String id)> kinds = {
    'bowler': PutBowler.new,
    'deleteBowler': DeleteBowler.new,
    'session': PutSession.new,
    'delivery': UploadDelivery.new,
    'deliveryInfo': PutDeliveryInfo.new,
    'correction': PutCorrection.new,
    'measurement': PutMeasurement.new,
    'attempt': PutAttempt.new,
    'deleteDelivery': DeleteDelivery.new,
  };

  static SyncCommand? of(Map<String, dynamic> op) => kinds[op['kind']]?.call(op['id'] as String);

  Map<String, dynamic> toJson() => {'kind': kind, 'id': id};
}

Future<void> _ignore404(Future<void> Function() f) async {
  try {
    await f();
  } on ApiException catch (e) {
    if (e.status != 404) rethrow;
  }
}

class PutBowler extends SyncCommand {
  const PutBowler(super.id);
  @override
  String get kind => 'bowler';
  @override
  Future<void> send(Api api, Store store) async {
    final b = store.bowler(id);
    if (b == null) return;
    final saved = await api.putBowler(id, b.toJson()..remove('id')..remove('coachName')..remove('version'), ifMatch: b.version);
    b.version = (saved['version'] as num?)?.toInt();
    await Pipeline.instance.db.putSquadRow('bowlers', id, b.toJson());
  }
}

class DeleteBowler extends SyncCommand {
  const DeleteBowler(super.id);
  @override
  String get kind => 'deleteBowler';
  @override
  Future<void> send(Api api, Store store) => _ignore404(() => api.deleteBowler(id));
}

class PutSession extends SyncCommand {
  const PutSession(super.id);
  @override
  String get kind => 'session';
  @override
  Future<void> send(Api api, Store store) async {
    final s = store.session(id);
    if (s == null) return;
    final saved = await api.putSession(id, s.toJson()..remove('id')..remove('version'), ifMatch: s.version);
    s.version = (saved['version'] as num?)?.toInt();
    await Pipeline.instance.db.putSquadRow('sessions', id, s.toJson());
  }
}

/// The delivery with its keypoints, then its window frames; marked uploaded when both are in.
class UploadDelivery extends SyncCommand {
  const UploadDelivery(super.id);
  @override
  String get kind => 'delivery';
  @override
  Future<void> send(Api api, Store store) async {
    final a = await Pipeline.instance.load(id);
    if (a == null) return;
    final saved = await api.putDelivery(id, deliveryBody(a), ifMatch: a.json['serverVersion'] as int?);
    // Frames deleted by the retention period: the skeleton and measurement go up without them.
    if (!a.framesDeleted) await api.putFrames(id, await framesZip(a));
    a.json
      ..['sync'] = 'uploaded'
      ..['syncError'] = null
      ..['serverVersion'] = saved['version'];
    await a.save();
  }

  /// Bowler, session and delivery type belong to the coach, so after an admin's review (which bumps the
  /// version) they are sent again once with the server's current version.
  @override
  Future<String?> resolveConflict(Api api, Store store, ApiException e) async {
    final a = await Pipeline.instance.load(id);
    if (a == null) return null;
    DeliveryRepository.merge(a, await api.delivery(id));
    await a.save();
    try {
      await send(api, store);
      return null;
    } on ApiException catch (again) {
      return again.message;
    }
  }

  @override
  Future<void> refused(String message) async {
    final a = await Pipeline.instance.load(id);
    if (a == null) return;
    a.json
      ..['sync'] = 'failed'
      ..['syncError'] = message;
    await a.save();
  }
}

/// New details (bowler, type) on a delivery the server already has; frames stay.
class PutDeliveryInfo extends UploadDelivery {
  const PutDeliveryInfo(super.id);
  @override
  String get kind => 'deliveryInfo';
  @override
  Future<void> send(Api api, Store store) async {
    final a = await Pipeline.instance.load(id);
    if (a == null) return;
    final saved = await api.putDelivery(id, deliveryBody(a), ifMatch: a.json['serverVersion'] as int?);
    a.json['serverVersion'] = saved['version'];
    await a.save();
  }
}

class PutCorrection extends SyncCommand {
  const PutCorrection(super.id);
  @override
  String get kind => 'correction';

  /// A reviewed delivery keeps the admin's frames; otherwise the coach's correction is sent again once.
  @override
  Future<String?> resolveConflict(Api api, Store store, ApiException e) async {
    final a = await Pipeline.instance.load(id);
    if (a == null) return null;
    final r = await api.delivery(id);
    DeliveryRepository.merge(a, r);
    await a.save();
    if (r['reviewedAt'] != null) {
      await MeasurementService.instance.refresh(a);
      return 'An admin reviewed this delivery, so their AH and BR frames are kept.';
    }
    try {
      await send(api, store);
      return null;
    } on ApiException catch (again) {
      return again.message;
    }
  }
  @override
  Future<void> send(Api api, Store store) async {
    final a = await Pipeline.instance.load(id);
    if (a == null) return;
    await _ignore404(() async {
      final saved = await api.correct(id, a.json['correctedAh'] as int?, a.json['correctedBr'] as int?,
          measurement: a.measurement?.json, ifMatch: a.json['serverVersion'] as int?);
      a.json['serverVersion'] = saved['version'];
      await a.save();
    });
  }
}

/// The delivery measured again after a policy or algorithm change. Unlike a correction it moves no frames and
/// adds no marks, so a reviewed delivery's history stays the admin's (architecture review of 1.17).
class PutMeasurement extends SyncCommand {
  const PutMeasurement(super.id);
  @override
  String get kind => 'measurement';
  @override
  Future<void> send(Api api, Store store) async {
    final a = await Pipeline.instance.load(id);
    final m = a?.measurement;
    if (a == null || m == null) return;
    await _ignore404(() => api.putMeasurement(id, m.json));
  }
}

class PutAttempt extends SyncCommand {
  const PutAttempt(super.id);
  @override
  String get kind => 'attempt';
  @override
  Future<void> send(Api api, Store store) async {
    final at = (await Pipeline.instance.attempts()).where((x) => x['id'] == id).firstOrNull;
    if (at == null) return;
    await api.putAttempt(id, {
      for (final k in ['bowlerId', 'createdAt', 'code', 'stage', 'message', 'detail', 'pass2Model', 'policyVersion', 'appVersion'])
        k: at[k],
    });
  }
}

class DeleteDelivery extends SyncCommand {
  const DeleteDelivery(super.id);
  @override
  String get kind => 'deleteDelivery';
  @override
  Future<void> send(Api api, Store store) => _ignore404(() => api.deleteDelivery(id));
}

/// What the server stores for a delivery. Older servers ignore the newer keys.
Map<String, dynamic> deliveryBody(Analysis a) {
  const keys = [
    'bowlerId', 'sessionId', 'createdAt', 'source', 'frameCount', 'width', 'height', 'windowStart', 'windowEnd', 'ah', 'br',
    'correctedAh', 'correctedBr', 'ahScore', 'brScore', 'ahSpread', 'brSpread', 'minScore', 'maxSpread', 'pass2Model',
    'pass2Accelerator', 'pass1Ms', 'pass2Ms', 'keypoints',
    // 1.13: capture, policy and model provenance (FR-M10-07, FR-M13-01, FR-M13-03).
    'captureFps', 'playFps', 'fps', 'fpsAssumed', 'durationMs', 'armVisibility', 'policyVersion', 'models',
    // 1.15: the screening set's delivery type (F1).
    'deliveryType',
  ];
  return {for (final k in keys) k: a.json[k], 'appVersion': a.json['appVersion'] ?? appVersion, 'measurement': a.measurement?.json};
}

Future<Uint8List> framesZip(Analysis a) async {
  final archive = Archive();
  for (var i = 0; i <= a.windowEnd - a.windowStart; i++) {
    final bytes = await Pipeline.instance.backend.frameBytes(a.id, i);
    if (bytes == null) continue;
    // JPEGs are already compressed: store them as they are.
    archive.addFile(ArchiveFile.bytes('${i.toString().padLeft(5, '0')}.jpg', bytes)..compression = CompressionType.none);
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

/// The outbox: changes noted on the phone, sent in order whenever the team server can be reached (A15).
/// On this phone only there is nowhere to send them, so nothing is queued.
class SyncEngine {
  SyncEngine(this.store);
  final Store store;
  final _ops = <SyncCommand>[];
  bool syncing = false;
  Timer? _retry;

  LocalDb get _db => Pipeline.instance.db;
  Api get _api => Api.instance;
  int get pending => _ops.length;
  Set<String> get waitingIds => _ops.map((o) => o.id).toSet();

  Future<void> load() async {
    _ops
      ..clear()
      ..addAll((await _db.outbox()).map(SyncCommand.of).nonNulls);
  }

  void clear() => _ops.clear();
  void removeWhere(bool Function(Map<String, dynamic> op) test) => _ops.removeWhere((o) => test(o.toJson()));

  Future<void> save() => _db.saveOutbox([for (final o in _ops) o.toJson()]);

  /// Adds a change without saving or sending (used while signing in, before the account is set).
  void queue(String kind, String id) {
    if (_ops.any((o) => o.kind == kind && o.id == id)) return;
    final c = SyncCommand.kinds[kind]?.call(id);
    if (c != null) _ops.add(c);
  }

  /// Saves a squad row and its sync record together (A15): [write] gets the outbox to store in the same
  /// transaction, or null on this phone only.
  Future<void> record(String kind, String id, Future<void> Function(List<Map<String, dynamic>>? ops) write,
      {bool flush = true}) async {
    final a = store.account;
    final queued = a != null && !a.onPhone;
    if (queued) queue(kind, id);
    await write(queued ? [for (final o in _ops) o.toJson()] : null);
    store.changed();
    if (flush) unawaited(sync());
  }

  /// Notes a change. [flush] sends straight away.
  Future<void> enqueue(String kind, String id, {bool flush = true}) async {
    final a = store.account;
    if (a != null && !a.onPhone) {
      queue(kind, id);
      await save();
    }
    store.changed();
    if (flush) unawaited(sync());
  }

  Future<void> sync() async {
    final before = _ops.length;
    await flush();
    store.changed(deliveries: _ops.length != before);
  }

  Future<void> flush() async {
    final a = store.account;
    if (syncing || a == null || a.onPhone || a.role != Role.coach) return;
    syncing = true;
    String? refused;
    var conflicts = 0, sent = 0;
    store.changed();
    try {
      while (_ops.isNotEmpty) {
        final op = _ops.first;
        try {
          await op.send(_api, store);
        } on ApiException catch (e) {
          if (e.updateRequired) {
            // The team server no longer accepts this version: keep every change until the app is updated.
            store.syncProblem = e.message;
            return;
          }
          if (e.offline || e.status == 401 || e.status == 429 || e.status >= 500) {
            await store.handleApiError(e);
            _retry?.cancel();
            _retry = Timer(const Duration(minutes: 1), () => unawaited(sync()));
            return;
          }
          if (e.conflict) {
            String? left;
            try {
              left = await op.resolveConflict(_api, store, e);
            } on ApiException catch (e2) {
              if (e2.offline || e2.status >= 500) {
                // Try the whole change again later.
                await store.handleApiError(e2);
                _retry?.cancel();
                _retry = Timer(const Duration(minutes: 1), () => unawaited(sync()));
                return;
              }
              left = e2.message;
            }
            if (left != null) {
              conflicts++;
              refused = left;
            }
          } else {
            // The server refused this change for good: keep the reason and move on.
            await op.refused(e.message);
            refused = e.message;
          }
        }
        _ops.removeAt(0);
        await save();
        sent++;
      }
      store.syncProblem = refused;
      store.lastSync = DateTime.now();
    } finally {
      syncing = false;
    }
    // Pick up what other phones changed: always after a conflict, so the server copy replaces the dropped
    // change, and after any send, since it costs one small delta request per table.
    if (conflicts > 0 || sent > 0) await store.pullChanges();
  }
}
