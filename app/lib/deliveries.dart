import 'api.dart';
import 'pipeline.dart';
import 'store.dart';

/// The coach's deliveries (A9 seam): the phone's own copies merged with the team server's, so a review or
/// a delivery from another phone shows up here. Store keeps one cached list of these for the tabs.
class DeliveryRepository {
  DeliveryRepository(this.store, this.api);
  final Store store;
  final Api api;

  /// This coach's deliveries: everything saved on this phone, plus anything on the server from other
  /// phones or an earlier install. Admin reviews on the server show up on the phone's copies too.
  Future<List<Analysis>> coachDeliveries() async {
    if (store.account == null) return [];
    // A shared phone keeps each coach's deliveries apart.
    final local = (await Pipeline.instance.list()).where((a) => a.json['coachId'] == store.account!.id).toList();
    if (store.onPhone) return local;
    try {
      final remote = await api.deliveries(limit: 1000);
      final byId = {for (final r in remote) r['id'] as String: r};
      for (final a in local) {
        final r = byId.remove(a.id);
        if (r == null) continue;
        var changed = false;
        for (final k in ['bin', 'reviewedAt', 'reviewedBy']) {
          if (a.json[k] != r[k]) {
            a.json[k] = r[k];
            changed = true;
          }
        }
        if (r['reviewedAt'] != null) {
          for (final k in ['correctedAh', 'correctedBr']) {
            if (a.json[k] != r[k]) {
              a.json[k] = r[k];
              changed = true;
            }
          }
        }
        if (a.json['sync'] != 'uploaded' && (r['framesUploaded'] as int? ?? 0) > 0) {
          a.json['sync'] = 'uploaded';
          changed = true;
        }
        if (changed) await a.save();
      }
      final all = [...local, ...byId.values.map((j) => Analysis(j, remote: true))];
      all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return all;
    } on ApiException {
      return local;
    }
  }

}
