// The TV look: TV Material 3 (androidx.tv.material3) rebuilt for Flutter. Only the values live here; the D-pad engine (lib/dpad) still
// owns focus, and draws the focus look these values describe.
import 'package:flutter/material.dart';

import 'lean.dart';
import 'platform/platform_detector.dart' show PlatformDetector;

/// Whether the app wears the TV look: on a TV (or a device set to the TV layout).
bool get tvLook => PlatformDetector.isTV();

/// TV Material 3's own parts of the theme, beside Flutter's [ColorScheme]: the focus border and
/// how much each kind of control grows under focus.
@immutable
class TvTheme extends ThemeExtension<TvTheme> {
  const TvTheme({
    required this.border,
    required this.borderVariant,
    this.borderWidth = 3,
    this.cardScale = 1.1,
    this.surfaceScale = 1.1,
    this.buttonScale = 1.1,
    this.listScale = 1.05,
  });

  /// The focus border of cards (TV M3 `colorScheme.border`).
  final Color border;

  /// Quiet outlines: an outlined button at rest, dividers.
  final Color borderVariant;

  /// TV M3's focused card border: 3 dp.
  final double borderWidth;

  /// How much a focused control grows (paint only: nothing around it moves). TV M3's defaults:
  /// cards, surfaces and buttons 1.1, list items and drawer items 1.05.
  final double cardScale, surfaceScale, buttonScale, listScale;

  static TvTheme? maybeOf(BuildContext context) => Theme.of(context).extension<TvTheme>();

  /// How long a control takes to change its colours as focus arrives: TV M3's look eases in on
  /// a TV that keeps up, and snaps where the interface is lean (every frame on a weak TV is a
  /// redraw of the control).
  static Duration get colourChange => Lean.on ? Duration.zero : const Duration(milliseconds: 150);

  @override
  TvTheme copyWith({Color? border, Color? borderVariant, double? borderWidth}) => TvTheme(
        border: border ?? this.border,
        borderVariant: borderVariant ?? this.borderVariant,
        borderWidth: borderWidth ?? this.borderWidth,
        cardScale: cardScale,
        surfaceScale: surfaceScale,
        buttonScale: buttonScale,
        listScale: listScale,
      );

  @override
  TvTheme lerp(TvTheme? other, double t) => t < .5 || other == null ? this : other;
}

/// The logo's two colours: white on the intro's dark.
abstract final class BrandColors {
  static const ink = Color(0xFFF1F1F1);
  static const dark = Color(0xFF121212);
}

/// The TV colour scheme. [seed] null: monochrome from the logo (white on #121212, like Google TV),
/// so focus is white everywhere. A seed (the accent picked in Settings > Appearance) tints the
/// accents, while the surfaces stay the logo's neutral dark.
ColorScheme tvColorScheme({Color? seed}) {
  const mono = ColorScheme(
    brightness: Brightness.dark,
    primary: BrandColors.ink,
    onPrimary: BrandColors.dark,
    primaryContainer: Color(0xFF3A3A3A),
    onPrimaryContainer: BrandColors.ink,
    secondary: Color(0xFFC6C6C6),
    onSecondary: BrandColors.dark,
    secondaryContainer: Color(0xFF2E2E2E),
    onSecondaryContainer: BrandColors.ink,
    tertiary: Color(0xFFC6C6C6),
    onTertiary: BrandColors.dark,
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    surface: BrandColors.dark,
    onSurface: BrandColors.ink,
    onSurfaceVariant: Color(0xFFBDBDBD),
    surfaceContainerLowest: Color(0xFF0D0D0D),
    surfaceContainerLow: Color(0xFF1A1A1A),
    surfaceContainer: Color(0xFF1E1E1E),
    surfaceContainerHigh: Color(0xFF262626),
    surfaceContainerHighest: Color(0xFF303030),
    outline: Color(0xFF8E8E8E),
    outlineVariant: Color(0xFF3D3D3D),
    inverseSurface: BrandColors.ink,
    onInverseSurface: BrandColors.dark,
    inversePrimary: Color(0xFF3A3A3A),
    scrim: Colors.black,
    shadow: Colors.black,
  );
  if (seed == null) return mono;
  final tinted = ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark);
  // the accents from the seed; the surfaces, the inverse (focus) and the text stay the logo's
  return mono.copyWith(
    primary: tinted.primary,
    onPrimary: tinted.onPrimary,
    primaryContainer: tinted.primaryContainer,
    onPrimaryContainer: tinted.onPrimaryContainer,
    secondary: tinted.secondary,
    onSecondary: tinted.onSecondary,
    secondaryContainer: tinted.secondaryContainer,
    onSecondaryContainer: tinted.onSecondaryContainer,
    tertiary: tinted.tertiary,
    onTertiary: tinted.onTertiary,
  );
}

/// The TV M3 extension for [scheme]: the focus border is the seed's light tone, or the logo white.
TvTheme tvThemeFor(ColorScheme scheme) => TvTheme(border: scheme.primary, borderVariant: scheme.outlineVariant);
