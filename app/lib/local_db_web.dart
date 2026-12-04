import 'backend.dart';
import 'local_db.dart';

LocalDb createLocalDb(Backend backend) => BrowserDb(backend);

/// The web build (a tool for the team, run against the dev server) keeps the same data in localStorage.
/// Deliveries are listed straight from the dev server, which holds them.
class BrowserDb extends LocalDb {
  BrowserDb(super.backend);

  @override
  Future<void> open() async {}

  @override
  Future<Map<String, dynamic>?> doc(String name) => backend.readStore(name);

  @override
  Future<void> putDoc(String name, Map<String, dynamic>? json) => backend.writeStore(name, json ?? {});

  Future<List<Map<String, dynamic>>> _squad(String key) async =>
      (((await backend.readStore('squad'))?[key] as List?) ?? []).cast<Map<String, dynamic>>();

  @override
  Future<List<Map<String, dynamic>>> bowlers() => _squad('bowlers');

  @override
  Future<List<Map<String, dynamic>>> sessions() => _squad('sessions');

  @override
  Future<void> saveSquad(List<Map<String, dynamic>> bowlers, List<Map<String, dynamic>> sessions) =>
      backend.writeStore('squad', {'bowlers': bowlers, 'sessions': sessions});

  @override
  Future<List<Map<String, dynamic>>> outbox() async =>
      (((await backend.readStore('outbox'))?['ops'] as List?) ?? []).cast<Map<String, dynamic>>();

  @override
  Future<void> saveOutbox(List<Map<String, dynamic>> ops) => backend.writeStore('outbox', {'ops': ops});

  @override
  Future<List<Map<String, dynamic>>> deliveries() async {
    final all = (await backend.list()).map(deliverySummary).toList();
    all.sort((a, b) => (b['createdAt'] as int).compareTo(a['createdAt'] as int));
    return all;
  }

  @override
  Future<void> putDelivery(Map<String, dynamic> json) async {}

  @override
  Future<void> deleteDelivery(String id) async {
    final all = await measurements();
    if (all.remove(id) != null) await backend.writeStore('measurements', all);
  }

  @override
  Future<Map<String, Map<String, dynamic>>> measurements() async =>
      ((await backend.readStore('measurements')) ?? {}).map((k, v) => MapEntry(k, (v as Map).cast<String, dynamic>()));

  @override
  Future<void> putMeasurement(Map<String, dynamic> m) async =>
      backend.writeStore('measurements', {...await measurements(), m['deliveryId'] as String: m});

  @override
  Future<List<Map<String, dynamic>>> attempts() async =>
      (((await backend.readStore('attempts'))?['items'] as List?) ?? []).cast<Map<String, dynamic>>();

  @override
  Future<void> addAttempt(Map<String, dynamic> a) async =>
      backend.writeStore('attempts', {'items': [a, ...await attempts()].take(500).toList()});
}
