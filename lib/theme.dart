import 'package:flutter/material.dart';

// PrivateNexus brand (PN-6, 2026-11-27): navy page, slate panels, ONE accent (Nexus Blue), green = healthy.
// The gradient lives only in the logo; the UI itself is flat.
class Brand {
  static const navy = Color(0xFF0F172A);
  static const slate = Color(0xFF1E293B);
  static const line = Color(0xFF334155);
  static const ink = Color(0xFFE2E8F0);
  static const muted = Color(0xFF94A3B8);
  static const blue = Color(0xFF3B82F6);
  static const blueLight = Color(0xFF60A5FA);
  static const green = Color(0xFF22C55E);
  static const amber = Color(0xFFF59E0B);
  static const red = Color(0xFFEF4444);
  static const cyan = Color(0xFF06B6D4);

  static ThemeData dark() {
    final base = ThemeData(brightness: Brightness.dark, useMaterial3: true, colorSchemeSeed: blue);
    return base.copyWith(
      scaffoldBackgroundColor: navy,
      colorScheme: base.colorScheme.copyWith(primary: blue, onPrimary: Colors.white, surface: slate, onSurface: ink, error: red),
      appBarTheme: const AppBarTheme(backgroundColor: navy, foregroundColor: ink, elevation: 0, centerTitle: false),
      cardTheme: CardThemeData(color: slate, elevation: 0, margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: line))),
      dividerColor: line,
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
          backgroundColor: blue, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))),
    );
  }
}

/// "PrivateNexus" in Barlow SemiBold Italic, "Nexus" in the accent -- the same wordmark as the web app.
class Wordmark extends StatelessWidget {
  final double size;
  const Wordmark({super.key, this.size = 28});
  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontFamily: 'Barlow', fontStyle: FontStyle.italic, fontWeight: FontWeight.w600, fontSize: size, color: Brand.ink, height: 1);
    return RichText(text: TextSpan(style: style, children: const [TextSpan(text: 'Private'), TextSpan(text: 'Nexus', style: TextStyle(color: Brand.blueLight))]));
  }
}
