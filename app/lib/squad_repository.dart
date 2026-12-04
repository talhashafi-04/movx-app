import 'api.dart';
import 'store.dart';

/// Pulls the coach's bowlers and sessions from the team server into the Store's lists (A9).
/// A full pull (start-up, sign-in) replaces the lists, which also catches rows deleted elsewhere; a delta
/// pull asks only for rows changed since the newest one seen (?updatedSince, FR-M11-08). Either way the
/// server copy wins, except for rows with a change still waiting in the outbox.
class SquadRepository {
  SquadRepository(this.store, this.api);
  final Store store;
  final Api api;

  /// Newest server updatedAt seen, in ms. The server's clock, so a wrong phone clock can't skip rows.
  int? _pulledTo;
  bool get pulled => _pulledTo != null;
  void reset() => _pulledTo = null;

  Future<void> pull({required bool full}) async {
    // Overlap a few seconds: updated_at is set before the row's transaction commits, so a row can appear
    // with an earlier time than one already seen. Seeing a row twice is harmless.
    final since = full || _pulledTo == null ? null : _pulledTo! - 5000;
    final bj = await api.bowlers(since: since), sj = await api.sessions(since: since);
    for (final j in [...bj, ...sj]) {
      final t = DateTime.tryParse(j['updatedAt'] as String? ?? '')?.millisecondsSinceEpoch;
      if (t != null && t > (_pulledTo ?? 0)) _pulledTo = t;
    }
    final waiting = store.outbox.waitingIds;
    final before = store.bowlers.map((b) => b.id).toSet();
    // Rows deleted on another phone: a full pull drops them by leaving them out, a delta pull asks.
    final gone = <String, Set<String>>{};
    if (!full) {
      for (final r in await api.deleted(since: since)) {
        (gone[r['table'] as String] ??= {}).add(r['id'] as String);
      }
      store.bowlers.removeWhere((b) => gone['bowlers']?.contains(b.id) ?? false);
      store.sessions.removeWhere((s) => gone['sessions']?.contains(s.id) ?? false);
    }
    _pulledTo ??= 0;
    merge(store.bowlers, bj.map(Bowler.fromJson).toList(), (b) => b.id, waiting, replace: full);
    merge(store.sessions, sj.map(NetSession.fromJson).toList(), (s) => s.id, waiting, replace: full);
    // A bowler removed elsewhere means consent was withdrawn: their deliveries and frames go here too.
    final now = store.bowlers.map((b) => b.id).toSet();
    for (final id in before.difference(now)) {
      await store.dropDeliveries(bowlerId: id);
    }
    if (gone['deliveries'] != null) await store.dropDeliveries(ids: gone['deliveries']!);
    store.bowlers.sort((a, b) => a.alias.toLowerCase().compareTo(b.alias.toLowerCase()));
    store.sessions.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    await store.saveSquad();
  }

  /// [replace]: the server list is complete, so local rows it lacks (deleted elsewhere) go too.
  static void merge<T>(List<T> local, List<T> server, String Function(T) id, Set<Object?> waiting,
      {required bool replace}) {
    final incoming = server.where((x) => !waiting.contains(id(x))).toList();
    final ids = incoming.map(id).toSet();
    local.removeWhere((x) => ids.contains(id(x)) || (replace && !waiting.contains(id(x))));
    local.addAll(incoming);
  }
}
