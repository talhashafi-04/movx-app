import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pipeline.dart';
import 'screens/analyze.dart';
import 'store.dart';

/// The bundled demo delivery: a held-out test-set clip (bowler p10, never used for training) with
/// hand-labelled Arm Horizontal and Ball Release frames, so the app can be shown end to end without filming.
///
/// Clip: trimmed/p10/20261008_141055_trim.mp4 in the movx repo, re-encoded to 720p (234 frames, 240 fps
/// capture). Labels from data/labels.csv. The pipeline in this version finds AH 121 and BR 151 on it.
class Demo {
  static const asset = 'assets/demo/demo.mp4';
  static const clip = 'p10, test set, 20261008_141055';
  static const labelledAh = 121;
  static const labelledBr = 150;

  /// Demo results belong to no coach, so they never show in lists, counts, uploads or the labels export.
  static const coachId = 'demo';

  static bool isDemo(Analysis a) => a.json['demo'] != null;

  /// Runs the demo clip through the normal pipeline and opens its result.
  static Future<void> run(BuildContext context) async {
    final p = Pipeline.instance;
    final bytes = (await rootBundle.load(asset)).buffer.asUint8List();
    final uri = await p.backend.putDemoVideo(bytes);
    // Keep one demo result: drop the previous run's folder.
    final prev = (await p.backend.readStore('demo'))?['id'] as String?;
    if (prev != null && await p.backend.load(prev) != null) {
      await p.backend.delete(prev);
      await p.db.deleteDelivery(prev);
    }
    if (!context.mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ProcessingScreen(uri: uri, pass2Model: Store.instance.settings.pass2Model, demo: true)));
  }

  /// Remembers the latest demo run, so the next one replaces it.
  static Future<void> replaced(String id) => Pipeline.instance.backend.writeStore('demo', {'id': id});

  /// What the result screen stores on a demo run.
  static Map<String, dynamic> tag() => {'clip': clip, 'ah': labelledAh, 'br': labelledBr};
}
