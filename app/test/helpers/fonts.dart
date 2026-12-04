import 'package:flutter/services.dart';

/// Loads the app's Hanken Grotesk TTFs so goldens show real text instead of Ahem blocks.
Future<void> loadAppFonts() async {
  final loader = FontLoader('HankenGrotesk');
  for (final w in [400, 500, 600, 700, 800]) {
    loader.addFont(rootBundle.load('assets/fonts/HankenGrotesk-$w.ttf'));
  }
  await loader.load();
}
