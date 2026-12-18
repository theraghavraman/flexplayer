import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// A single design system for the library, dialogs and playback menus.
///
/// A deep, slightly blue-black canvas keeps video artwork the brightest thing
/// on screen; one warm accent (with a hotter second stop for gradients) marks
/// what can be played or pressed. Surfaces step up in lightness instead of
/// using shadows, so the layering stays readable on OLED phones.
class FlexTheme {
  static const accent = Color(0xFFFFA33B);
  static const accentHot = Color(0xFFFF6A3D);
  static const canvas = Color(0xFF0B0C10);
  static const surface = Color(0xFF15171D);
  static const elevated = Color(0xFF1E2129);
  static const highest = Color(0xFF282C35);
  static const outline = Color(0xFF2C3039);
  static const outlineStrong = Color(0xFF3B404B);
  static const text = Color(0xFFF4F5F7);
  static const muted = Color(0xFFB0B6C1);
  static const secondary = Color(0xFF8A919E);
  static const danger = Color(0xFFFF6B6B);
  static const info = Color(0xFF5CC8FF);

  static const double radiusS = 10;
  static const double radiusM = 14;
  static const double radiusL = 20;

  /// The brand gradient: primary buttons, the play button and highlights.
  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accent, accentHot],
  );

  /// A faint warm glow at the top of full-screen pages.
  static const RadialGradient ambientGlow = RadialGradient(
    center: Alignment(-0.6, -1.15),
    radius: 1.1,
    colors: [Color(0x26FF8A3D), Color(0x00FF8A3D)],
  );

  static ThemeData get dark {
    final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark).copyWith(
      primary: accent,
      onPrimary: canvas,
      secondary: accentHot,
      onSecondary: canvas,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: muted,
      surfaceContainerLowest: canvas,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: elevated,
      surfaceContainerHighest: highest,
      outline: outline,
      outlineVariant: outline,
      error: danger,
      surfaceTint: Colors.transparent,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.dark);
    // ThemeData keeps sizes apart from colours and only joins them in
    // Theme.of; component styles built from base.textTheme alone would have
    // no font size (AppBar titles came out at 14). Join them here.
    final textTheme = _text(Typography.material2021(platform: base.platform).englishLike.merge(base.textTheme));
    final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusM));
    return base.copyWith(
      scaffoldBackgroundColor: canvas,
      canvasColor: canvas,
      dividerColor: outline,
      splashFactory: InkSparkle.splashFactory,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      iconTheme: const IconThemeData(color: muted),
      dividerTheme: const DividerThemeData(color: outline, space: 20, thickness: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: canvas,
        surfaceTintColor: Colors.transparent,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusL - 4),
          side: const BorderSide(color: outline),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: muted,
        titleTextStyle: textTheme.bodyLarge?.copyWith(color: text, fontWeight: FontWeight.w600, letterSpacing: 0),
        subtitleTextStyle: textTheme.bodyMedium?.copyWith(color: secondary, fontSize: 13.5, height: 1.35),
        shape: rounded,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        minVerticalPadding: 10,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: canvas,
          disabledBackgroundColor: highest,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          textStyle: textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w700, fontSize: 15, letterSpacing: 0.1),
          shape: const StadiumBorder(),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 46),
          foregroundColor: text,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          textStyle: textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w600, fontSize: 15),
          side: const BorderSide(color: outlineStrong),
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          textStyle: textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w600, fontSize: 14.5),
          shape: const StadiumBorder(),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: muted, highlightColor: const Color(0x14FFFFFF)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          side: const WidgetStatePropertyAll(BorderSide(color: outline)),
          backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected) ? const Color(0x33FFA33B) : surface),
          foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected) ? accent : muted),
          textStyle: WidgetStatePropertyAll(textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w600)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: const Color(0x33FFA33B),
        side: const BorderSide(color: outline),
        labelStyle: textTheme.bodyMedium!.copyWith(color: text, fontWeight: FontWeight.w500),
        secondaryLabelStyle: textTheme.bodyMedium!.copyWith(color: accent, fontWeight: FontWeight.w600),
        checkmarkColor: accent,
        shape: const StadiumBorder(),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? canvas : secondary),
        trackColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? accent : highest),
        trackOutlineColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? accent : outlineStrong),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: highest,
        thumbColor: accent,
        overlayColor: const Color(0x29FFA33B),
        valueIndicatorColor: elevated,
        valueIndicatorTextStyle: textTheme.bodyMedium!.copyWith(color: text, fontWeight: FontWeight.w600),
        trackHeight: 4,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: highest,
        circularTrackColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevated,
        hintStyle: textTheme.bodyMedium!.copyWith(color: secondary),
        prefixIconColor: secondary,
        suffixIconColor: secondary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusM), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusM), borderSide: const BorderSide(color: outline)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusM), borderSide: const BorderSide(color: accent, width: 1.5)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: Colors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusM),
          side: const BorderSide(color: outline),
        ),
        textStyle: textTheme.bodyLarge,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: elevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusL + 4)),
        titleTextStyle: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: muted, height: 1.45),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: highest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: outlineStrong),
        ),
        textStyle: textTheme.bodyMedium!.copyWith(color: text, fontSize: 12.5),
        waitDuration: const Duration(milliseconds: 450),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: highest,
        contentTextStyle: textTheme.bodyMedium!.copyWith(color: text, fontSize: 14.5),
        actionTextColor: accent,
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusM)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: outlineStrong,
        dragHandleSize: Size(36, 4),
        modalBarrierColor: Color(0x99000000),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(const Color(0x55FFFFFF)),
        radius: const Radius.circular(8),
        thickness: WidgetStateProperty.all(6),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(backgroundColor: canvas),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(backgroundColor: canvas),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(backgroundColor: canvas),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      }),
    );
  }

  static TextTheme _text(TextTheme t) {
    final out = t.apply(bodyColor: text, displayColor: text);
    return out.copyWith(
      headlineLarge: out.headlineLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.8),
      headlineMedium: out.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6),
      headlineSmall: out.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
      titleLarge: out.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
      titleMedium: out.titleMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0),
      titleSmall: out.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      bodyMedium: out.bodyMedium?.copyWith(color: muted),
      bodySmall: out.bodySmall?.copyWith(color: secondary),
      labelLarge: out.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    );
  }
}
