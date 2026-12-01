import 'package:flutter/material.dart';

import 'theme.dart';

/// The colour of the theme picked in Settings → Appearance, for the parts of the app that wear
/// it (Music). Provided above every page so switching theme repaints them at once.
class ThemeAccent extends InheritedWidget {
  const ThemeAccent({super.key, required this.color, required super.child});
  final Color color;

  static ThemeAccent? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ThemeAccent>();

  @override
  bool updateShouldNotify(ThemeAccent old) => old.color != color;
}

/// Keeps [ThemeAccent] in step with the theme: the scheme's primary (the theme picked in
/// Settings > Appearance, or the system's colours).
Widget withThemeAccent(Widget? child) => Builder(
  builder: (context) => ThemeAccent(color: Theme.of(context).colorScheme.primary, child: child ?? const SizedBox.shrink()),
);

Color accentOf(BuildContext context) => ThemeAccent.maybeOf(context)?.color ?? VyseColors.accent;

/// The accent's deeper end, for gradients.
Color accentHotOf(BuildContext context) => VyseColors.deeper(accentOf(context));

/// Text and icons on the accent.
Color onAccentOf(BuildContext context) => accentOf(context).computeLuminance() > .3 ? Colors.black : Colors.white;
