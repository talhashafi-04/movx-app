import 'backend.dart';

/// The phone's own database: the account, squad, sessions, settings, the outbox of changes waiting for a
/// team server, and an index of the saved deliveries (without their keypoints, so lists stay quick).
/// On Android it is SQLite (local_db_native.dart). The web build keeps the same data in the browser.
///
/// Each delivery's full result (with keypoints) and its frames stay in the delivery's own folder, where
/// the on-phone pipeline writes them.
abstract class LocalDb {
  LocalDb(this.backend);
  final Backend backend;

  Future<void> open();

  /// Small JSON documents by name: account, settings, prefs, owner.
  Future<Map<String, dynamic>?> doc(String name);
  Future<void> putDoc(String name, Map<String, dynamic>? json);

  Future<List<Map<String, dynamic>>> bowlers();
  Future<List<Map<String, dynamic>>> sessions();

  /// Replaces the squad and sessions in one go.
  Future<void> saveSquad(List<Map<String, dynamic>> bowlers, List<Map<String, dynamic>> sessions);

  /// Row-level writes (A15): one bowler or session ([table] 'bowlers' or 'sessions') is upserted, or deleted
  /// when [json] is null, and the outbox is written in the same transaction, so a change is never saved
  /// without its sync record or the other way round.
  Future<void> putSquadRow(String table, String id, Map<String, dynamic>? json, {List<Map<String, dynamic>>? outbox}) async {
    final bs = await bowlers(), ss = await sessions();
    final list = table == 'bowlers' ? bs : ss;
    list.removeWhere((x) => x['id'] == id);
    if (json != null) list.add(json);
    await saveSquad(bs, ss);
    if (outbox != null) await saveOutbox(outbox);
  }

  Future<List<Map<String, dynamic>>> outbox();
  Future<void> saveOutbox(List<Map<String, dynamic>> ops);

  /// Every saved delivery, newest first, without keypoints.
  Future<List<Map<String, dynamic>>> deliveries();
  Future<void> putDelivery(Map<String, dynamic> json);
  Future<void> deleteDelivery(String id);

  /// Each delivery's stored elbow measurement (measurement.dart), by delivery id.
  Future<Map<String, Map<String, dynamic>>> measurements();
  Future<void> putMeasurement(Map<String, dynamic> m);

  /// Rejected and failed runs (FR-M5-04): reason code, stage, diagnostics, no frames. Newest first.
  Future<List<Map<String, dynamic>>> attempts();
  Future<void> addAttempt(Map<String, dynamic> a);
}

/// A delivery's list entry: everything but the per-frame keypoints.
Map<String, dynamic> deliverySummary(Map<String, dynamic> json) => {
      for (final e in json.entries)
        if (e.key != 'keypoints') e.key: e.value,
    };
