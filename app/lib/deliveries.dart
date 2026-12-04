import 'api.dart';
import 'pipeline.dart';
import 'store.dart';

/// The coach's deliveries (A9 seam): the phone's own copies merged with the team server's, so a review or
/// a delivery from another phone shows up here. Store keeps one cached list of these for the tabs.
///
/// The first load after start-up or sign-in pulls every delivery; later loads ask only for rows changed
/// since the newest one seen (?updatedSince, A17), overlapping by a few seconds because a row's updated_at
/// is set before its transaction commits. Server-only rows are kept here between loads.
class DeliveryRepository {
  DeliveryRepository(this.store, this.api);
  final Store store;
  final Api api;

  final _remote = <String, Map<String, dynamic>>{};
  int? _pulledTo;
  static const overlapMs = 5000;

  /// Forget the server rows (sign-out, another account): the next load is a full pull.
  void reset() {
    _remote.clear();
    _pulledTo = null;
  }

  /// This coach's deliveries: everything saved on this phone, plus anything on the server from other
  /// phones or an earlier install. Admin reviews on the server show up on the phone's copies too.
  Future<List<Analysis>> coachDeliveries() async {
    if (store.account == null) return [];
    // A shared phone keeps each coach's deliveries apart.
    final local = (await Pipeline.instance.list()).where((a) => a.json['coachId'] == store.account!.id).toList();
    if (store.onPhone) return local;
    try {
      final since = _pulledTo == null ? null : _pulledTo! - overlapMs;
      final rows = await api.deliveries(limit: 1000, since: since);
      if (since == null) {
        _remote.clear();
      } else {
        for (final r in await api.deleted(since: since)) {
          if (r['table'] == 'deliveries') _remote.remove(r['id']);
        }
      }
      for (final r in rows) {
        _remote[r['id'] as String] = r;
        final t = r['updatedAt'] as int?;
        if (t != null && t > (_pulledTo ?? 0)) _pulledTo = t;
      }
      _pulledTo ??= 0;
      for (final a in local) {
        final r = _remote[a.id];
        // A change still waiting to be sent keeps the version it was made on, so it gets its 409 if another
        // device changed the row since (the same rule as squad rows).
        if (r != null && merge(a, r, waiting: store.outbox.waitingIds.contains(a.id))) await a.save();
      }
      final localIds = local.map((a) => a.id).toSet();
      final all = [
        ...local,
        for (final j in _remote.values)
          if (!localIds.contains(j['id'])) Analysis(Map.of(j), remote: true),
      ];
      all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return all;
    } on ApiException {
      return local;
    }
  }

  /// Copies what the server owns onto the phone's copy: the review, the admin's frames once reviewed, the
  /// upload state and the row version, so the next change sends a current If-Match. True when changed.
  static bool merge(Analysis a, Map<String, dynamic> r, {bool waiting = false}) {
    var changed = false;
    void take(String k, [String? from]) {
      final v = r[from ?? k];
      if (a.json[k] != v) {
        a.json[k] = v;
        changed = true;
      }
    }

    if (!waiting) {
      for (final k in ['bin', 'reviewedAt', 'reviewedBy']) {
        take(k);
      }
      if (r['reviewedAt'] != null) {
        take('correctedAh');
        take('correctedBr');
      }
      if (r['version'] != null) take('serverVersion', 'version');
    }
    if (a.json['sync'] != 'uploaded' && (r['framesUploaded'] as int? ?? 0) > 0) {
      a.json['sync'] = 'uploaded';
      changed = true;
    }
    return changed;
  }
}
