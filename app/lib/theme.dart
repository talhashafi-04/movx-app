import 'package:flutter/material.dart';

/// movx brand tokens ("Joint" logo system): ink, paper and the joint orange.
/// The orange marks the elbow and the angle only; keep it out of pass/fail states.
class C {
  static const joint = Color(0xFFFF5A1F);
  static const leather100 = Color(0xFFB9C0CB);   // muted text on ink
  static const leather600 = Color(0xFF243044);
  static const leather700 = Color(0xFF121A26);   // primary (ink)
  static const leather800 = Color(0xFF121A26);
  static const leather900 = Color(0xFF0B1019);
  static const paper50 = Color(0xFFF4F5F2);      // ground
  static const paper100 = Color(0xFFECEDE9);
  static const paper200 = Color(0xFFE1E3DE);
  static const paper300 = Color(0xFFCDD0CA);
  static const ink300 = Color(0xFFA0A6B0);
  static const ink500 = Color(0xFF687080);
  static const ink700 = Color(0xFF3A4352);
  static const ink900 = Color(0xFF121A26);
  static const seam = Color(0xFF3A4352);
  static const willow = joint;                    // the bowling arm, i.e. the measured joint
  static const turf = Color(0xFF2F7D57);         // confident
  static const ochre = Color(0xFF8A5A0F);        // check: 5.5:1 on paper, readable as text (UX5)
  static const film = Color(0xFF0B1019);
}

/// Two corner radii (design audit): cards, sheets and buttons use [card]; chips, pills and stills use [small].
class R {
  static const card = 10.0, small = 4.0;
}

/// The six-step type scale (UX7): 34, 26, 19, 16, 14, 12. Screens use these instead of their own sizes,
/// and they scale with the system text size.
class TS {
  static const display = TextStyle(fontSize: 34, height: 1.05, fontWeight: FontWeight.w800, color: C.ink900);
  static const title = TextStyle(fontSize: 26, height: 1.15, fontWeight: FontWeight.w700, color: C.ink900);
  static const heading = TextStyle(fontSize: 19, height: 1.25, fontWeight: FontWeight.w600, color: C.ink900);
  static const body = TextStyle(fontSize: 16, height: 1.45, color: C.ink900);
  static const small = TextStyle(fontSize: 14, height: 1.4, color: C.ink700);
  static const caption = TextStyle(fontSize: 12, height: 1.4, color: C.ink500);
}

/// Component text styles don't inherit ThemeData.fontFamily, so each names Hanken Grotesk (UX6).
const font = 'HankenGrotesk';

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: C.leather700,
      primary: C.leather700,
      onPrimary: C.paper50,
      secondary: C.ochre,
      surface: C.paper50,
      onSurface: C.ink900,
    ),
    scaffoldBackgroundColor: C.paper50,
    fontFamily: 'HankenGrotesk',
    textTheme: const TextTheme(
      displaySmall: TS.display,
      headlineMedium: TS.title,
      titleLarge: TS.heading,
      bodyLarge: TS.body,
      bodyMedium: TS.small,
      bodySmall: TS.caption,
    ),
  );
  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: C.paper50,
      foregroundColor: C.ink900,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontFamily: font, fontSize: 19, fontWeight: FontWeight.w600, color: C.ink900),
    ),
    dividerTheme: const DividerThemeData(color: C.paper300, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: C.leather700,
        foregroundColor: C.paper50,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.card)),
        textStyle: const TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: C.leather700,
        minimumSize: const Size.fromHeight(48),
        side: const BorderSide(color: C.paper300),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.card)),
        textStyle: const TextStyle(fontFamily: font, fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    // The one secondary style: quiet ink text, full-width tap target (UX review addition).
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: C.ink700,
        minimumSize: const Size(48, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.card)),
        textStyle: const TextStyle(fontFamily: font, fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: C.paper100,
      selectedColor: C.paper300,
      side: const BorderSide(color: C.paper300),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.small)),
      labelStyle: const TextStyle(fontFamily: font, fontSize: 14, color: C.ink900),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        foregroundColor: C.ink700,
        selectedForegroundColor: C.paper50,
        selectedBackgroundColor: C.leather700,
        side: const BorderSide(color: C.paper300),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.card)),
        textStyle: const TextStyle(fontFamily: font, fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(contentTextStyle: TextStyle(fontFamily: font, fontSize: 14, color: C.paper50)),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: C.paper50,
      indicatorColor: C.paper200,
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontFamily: font, fontSize: 12, color: C.ink700)),
    ),
  );
}

/// Small all-caps label above headings ("type-micro" in the prototype).
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key, this.color = C.ink500});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: TextStyle(fontSize: 11, letterSpacing: 0.9, fontWeight: FontWeight.w600, color: color));
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.eyebrow, this.action});
  final String title;
  final String? eyebrow;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (eyebrow != null) ...[Eyebrow(eyebrow!), const SizedBox(height: 4)],
              Text(title, style: TS.heading),
            ]),
          ),
          ?action,
        ],
      );
}

/// The ink panel used for the brand header.
class BrandPanel extends StatelessWidget {
  const BrandPanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        decoration: const BoxDecoration(color: C.ink900),
        child: child,
      );
}

/// A thin stitched line, like a cricket ball's seam.
class SeamRule extends StatelessWidget {
  const SeamRule({super.key, this.color = C.seam});
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 6,
        child: CustomPaint(painter: _SeamPainter(color), size: const Size(double.infinity, 6)),
      );
}

class _SeamPainter extends CustomPainter {
  _SeamPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), p);
    for (double x = 4; x < size.width; x += 10) {
      canvas.drawLine(Offset(x, 0.5), Offset(x + 3, size.height - 0.5), p);
    }
  }

  @override
  bool shouldRepaint(_SeamPainter old) => old.color != color;
}

const disclaimer =
    'Screening estimate only. movx is not an ICC legality ruling; a formal bowling-action assessment needs an accredited biomechanics process.';
