import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:movx/theme.dart';

import 'helpers/fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  testWidgets('app bar titles, buttons and warnings use Hanken Grotesk and the darker ochre (UX5, UX6)', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 360));
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(
        appBar: AppBar(title: const Text('Screening result')),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton(onPressed: () {}, child: const Text('Record')),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: () {}, child: const Text('Import from gallery')),
            TextButton(onPressed: () {}, child: const Text('Try the demo clip')),
            const Text('AH or BR is marked "Check", so confirm those frames.', style: TextStyle(fontSize: 12.5, color: C.ochre)),
          ]),
        ),
      ),
    ));
    final title = t.widget<DefaultTextStyle>(find.ancestor(of: find.text('Screening result'), matching: find.byType(DefaultTextStyle)).first);
    expect(title.style.fontFamily, 'HankenGrotesk');
    await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/theme.png'));
  });
}
