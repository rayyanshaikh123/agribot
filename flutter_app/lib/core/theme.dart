import 'package:flutter/material.dart';

/// Forest brand colours plus the "leaf language": the colours a tomato leaf passes
/// through as disease takes it (green, then yellowing, then dead brown tissue). They are
/// the app's status colours everywhere, and what the Lens severity estimate measures.
class AgriColors {
  static const background = Color(0xFFEFF2EC); // field haze, the ground of every screen
  static const surface = Color(0xFFFFFFFF);
  static const surfaceMuted = Color(0xFFE5EAE1); // one tone step down, instead of lines
  static const forest = Color(0xFF123B29);
  static const forestDeep = Color(0xFF0C2A1D);
  static const primary = Color(0xFF1E5C3B);
  static const primarySoft = Color(0xFFDDEDD6);
  static const mint = Color(0xFFD7EECF);
  static const mintStrong = Color(0xFFA9DB9C);
  static const text = Color(0xFF13241A);
  static const textMuted = Color(0xFF4F6155);
  static const textFaint = Color(0xFF86958B);
  static const textOnDark = Color(0xFFF3F8F1);
  static const textOnDarkMuted = Color(0xFFB4CBBA);
  static const border = Color(0xFFD9E1D4);

  // Leaf language.
  static const leaf = Color(0xFF3E8E41); // healthy, low risk
  static const leafInk = Color(0xFF2B6A2F);
  static const leafTint = Color(0xFFDCEFD6);
  static const chlorosis = Color(0xFFD7A821); // yellowing, watch
  static const chlorosisInk = Color(0xFF6E5300);
  static const chlorosisTint = Color(0xFFF6EBC4);
  static const necrosis = Color(0xFFA63D1F); // dead tissue, alert
  static const necrosisTint = Color(0xFFF4DED3);

  static const success = leafInk;
  static const warning = chlorosisInk;
  static const error = necrosis;
}

/// Box colours drawn by the Pi and by Lens on annotated scans (one per model class).
const Map<String, Color> kDiseaseColors = {
  'Healthy': Color(0xFF22C55E),
  'Bacterial Spot': Color(0xFFF97316),
  'Early Blight': Color(0xFFEAB308),
  'Late Blight': Color(0xFFEF4444),
  'Yellow Leaf Curl Virus': Color(0xFFA855F7),
};

Color diseaseColor(String label) => kDiseaseColors[label] ?? AgriColors.textFaint;

/// Only for things that truly float (sheets, the camera controls). Surfaces at rest have none.
const List<BoxShadow> kFloatShadow = [
  BoxShadow(color: Color(0x290C2A1D), blurRadius: 24, offset: Offset(0, 8)),
];

const _text = 'Anek';
const _display = 'AnekCondensed';
const _indic = ['AnekDevanagari'];

/// Type scale: condensed Anek for titles and big numbers, normal width for reading.
class AgriText {
  static const display = TextStyle(fontFamily: _display, fontFamilyFallback: _indic, fontSize: 40, height: 1.0, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: AgriColors.text);
  static const title = TextStyle(fontFamily: _display, fontFamilyFallback: _indic, fontSize: 34, height: 1.02, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: AgriColors.text);
  static const section = TextStyle(fontFamily: _display, fontFamilyFallback: _indic, fontSize: 24, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -0.1, color: AgriColors.text);
  static const cardTitle = TextStyle(fontFamily: _text, fontFamilyFallback: _indic, fontSize: 17, height: 1.25, fontWeight: FontWeight.w600, color: AgriColors.text);
  static const text = TextStyle(fontFamily: _text, fontFamilyFallback: _indic, fontSize: 16, height: 1.45, color: AgriColors.text);
  static const body = TextStyle(fontFamily: _text, fontFamilyFallback: _indic, fontSize: 15, height: 1.45, color: AgriColors.textMuted);
  static const small = TextStyle(fontFamily: _text, fontFamilyFallback: _indic, fontSize: 13.5, height: 1.4, color: AgriColors.textMuted);
  static const label = TextStyle(fontFamily: _text, fontFamilyFallback: _indic, fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: AgriColors.text);
  static const number = TextStyle(fontFamily: _display, fontSize: 40, height: 0.95, fontWeight: FontWeight.w800, letterSpacing: -0.6, color: AgriColors.text);
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: _text,
    fontFamilyFallback: _indic,
    colorScheme: ColorScheme.fromSeed(seedColor: AgriColors.forest, primary: AgriColors.forest, surface: AgriColors.surface, error: AgriColors.necrosis),
    scaffoldBackgroundColor: AgriColors.background,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: AgriColors.text, displayColor: AgriColors.text),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AgriColors.forest,
      contentTextStyle: TextStyle(fontFamily: _text, fontSize: 15, color: AgriColors.textOnDark),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AgriColors.primary),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      elevation: 0,
      backgroundColor: AgriColors.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AgriColors.mint,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: _text,
          fontSize: 13,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? AgriColors.forest : AgriColors.textMuted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(size: 24, color: states.contains(WidgetState.selected) ? AgriColors.forest : AgriColors.textMuted),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: AgriColors.surface, surfaceTintColor: Colors.transparent),
    dialogTheme: const DialogThemeData(backgroundColor: AgriColors.surface, surfaceTintColor: Colors.transparent),
  );
}
