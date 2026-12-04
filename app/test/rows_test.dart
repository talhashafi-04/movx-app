import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:movx/measurement.dart';
import 'package:movx/pipeline.dart';
import 'package:movx/screens/sessions.dart';
import 'package:movx/theme.dart';
import 'package:movx/widgets.dart';

Analysis row() => Analysis({
      'id': 'd1',
      'version': 2,
      'createdAt': DateTime(2026, 12, 4, 10, 30).millisecondsSinceEpoch,
      'source': 'VID_20261204_103000_a_long_file_name_from_the_gallery.mp4',
      'frameCount': 234, 'width': 720, 'height': 1280, 'windowStart': 50, 'windowEnd': 200,
      'ah': 121, 'br': 151, 'ahScore': 0.9, 'brScore': 0.4, 'ahSpread': 1, 'brSpread': 6, 'pass2Model': 'm',
      'measurement': {'deliveryId': 'd1', 'ah': 121, 'br': 151, 'algorithm': Measurement.algorithm, 'policyVersion': 0, 'value': 14.2, 'bandLo': 11.0,
          'bandHi': 16.1, 'verdict': 'lookCloser'},
    });

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('UX7: delivery rows and skeleton rows fit a 360 dp phone at ${scale}x text', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: MediaQuery(
          data: MediaQueryData(size: const Size(360, 800), textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: ListView(padding: const EdgeInsets.symmetric(horizontal: 20), children: [
              AnalysisRow(row(), onTap: () {}),
              AnalysisRow(row(), onTap: () {}, dateFirst: true),
              const SkeletonRows(2),
            ]),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      if (scale == 1) {
        expect(find.text('14.2°'), findsNWidgets(2));
        expect(find.text('Look closer'), findsNWidgets(2));
      } else {
        expect(find.text('14.2° · Look closer'), findsNWidgets(2));
      }
    });
  }
}
