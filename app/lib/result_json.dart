/// Reads every result.json the app has ever written, and the server's copies, into one current shape (A13),
/// so [Analysis] getters never have to guess which version they are looking at.
///
/// - v1: phone results up to 1.12 and server rows. No capture provenance; `fps` is missing before 1.11
///   (every clip then was 240 fps).
/// - v2 (1.13): adds `models` (file SHA-256), `policyVersion`, `appVersion` and `version: 2`.
///
/// Unknown keys are kept as they are, so a newer file read by an older app loses nothing when saved again.
class ResultJson {
  static const current = 2;

  static int versionOf(Map<String, dynamic> j) => (j['version'] as num?)?.toInt() ?? 1;

  /// Upgrades [j] in place and returns it.
  static Map<String, dynamic> read(Map<String, dynamic> j) {
    final v = versionOf(j);
    if (v >= current) return j;
    j.putIfAbsent('fps', () => 240.0);
    j.putIfAbsent('fpsAssumed', () => false);
    j.putIfAbsent('models', () => <String, dynamic>{});
    j.putIfAbsent('policyVersion', () => null);
    j.putIfAbsent('appVersion', () => '');
    j['version'] = current;
    return j;
  }
}
