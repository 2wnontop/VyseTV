import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';

const int kMinVideoBrightness = 50;
const int kMaxVideoBrightness = 200;
const int kDefaultVideoBrightness = 100;
const int kVideoBrightnessStep = 5;
const int kVideoBrightnessKeyStep = 10;

const List<int> kVideoBrightnessPresets = [80, 100, 130, 160, 200];

/// Clamps a video brightness percentage into the supported range (50%–200%).
int clampVideoBrightness(int percent) =>
    percent.clamp(kMinVideoBrightness, kMaxVideoBrightness);

/// Maps a 50%–200% video brightness level (100% = normal) to mpv's equalizer
/// properties (`brightness` and `gamma`, each in -100..100).
///
/// Raising above 100% emphasizes gamma lift over raw brightness offset so dark
/// episodes and movies become clearer without washing blacks out to gray.
({int brightness, int gamma}) videoBrightnessMpvProps(int percent) {
  final p = clampVideoBrightness(percent);
  final delta = p - kDefaultVideoBrightness;
  if (delta == 0) return (brightness: 0, gamma: 0);
  if (delta > 0) {
    return (
      brightness: (delta * 0.25).round().clamp(-100, 100),
      gamma: (delta * 0.55).round().clamp(-100, 100),
    );
  }
  return (
    brightness: (delta * 0.65).round().clamp(-100, 100),
    gamma: (delta * 0.35).round().clamp(-100, 100),
  );
}

/// Fallback overlay tint for engines without native GPU brightness controls
/// (e.g. Media3, iOS AVFoundation, WebOS, Tizen).
Color? videoBrightnessOverlayTint(int percent) {
  final p = clampVideoBrightness(percent);
  if (p == kDefaultVideoBrightness) return null;
  if (p < kDefaultVideoBrightness) {
    final alpha = ((kDefaultVideoBrightness - p) / 50.0 * 0.62).clamp(0.0, 0.62);
    return Colors.black.withValues(alpha: alpha);
  }
  final alpha = ((p - kDefaultVideoBrightness) / 100.0 * 0.24).clamp(0.0, 0.24);
  return Colors.white.withValues(alpha: alpha);
}

IconData videoBrightnessIcon(int percent) {
  final p = clampVideoBrightness(percent);
  if (p > 125) return Icons.brightness_high_rounded;
  if (p < 85) return Icons.brightness_low_rounded;
  return Icons.brightness_6_rounded;
}

/// Compact floating popover for adjusting video brightness directly over playback.
class VideoBrightnessPopover extends StatelessWidget {
  const VideoBrightnessPopover({
    super.key,
    required this.percent,
    required this.onChanged,
    required this.onClose,
  });

  final int percent;
  final ValueChanged<int> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final value = clampVideoBrightness(percent);
    final changed = value != kDefaultVideoBrightness;
    return Material(
      color: Colors.transparent,
      child: Container(
        width: 312,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: const Color(0xEB0E1018),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: changed
                ? VyseColors.accent.withValues(alpha: .5)
                : Colors.white.withValues(alpha: .14),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .55),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  videoBrightnessIcon(value),
                  size: 16,
                  color: changed ? VyseColors.accent : Colors.white.withValues(alpha: .85),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Brightness',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$value%',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: changed ? VyseColors.accent : Colors.white.withValues(alpha: .85),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (changed) ...[
                  const SizedBox(width: 8),
                  Pressable(
                    onTap: () => onChanged(kDefaultVideoBrightness),
                    builder: (context, hovered, _) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: hovered ? .16 : .09),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'Reset',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                Pressable(
                  onTap: onClose,
                  builder: (context, hovered, _) => Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: Colors.white.withValues(alpha: hovered ? 1 : .65),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _StepPill(
                  icon: Icons.remove_rounded,
                  onTap: () => onChanged(clampVideoBrightness(value - kVideoBrightnessStep)),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      activeTrackColor: VyseColors.accent,
                      inactiveTrackColor: Colors.white.withValues(alpha: .16),
                      thumbColor: Colors.white,
                      overlayColor: VyseColors.accent.withValues(alpha: .22),
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                    ),
                    child: Slider(
                      value: value.toDouble(),
                      min: kMinVideoBrightness.toDouble(),
                      max: kMaxVideoBrightness.toDouble(),
                      divisions: (kMaxVideoBrightness - kMinVideoBrightness) ~/ kVideoBrightnessStep,
                      onChanged: (v) => onChanged(clampVideoBrightness(v.round())),
                    ),
                  ),
                ),
                _StepPill(
                  icon: Icons.add_rounded,
                  onTap: () => onChanged(clampVideoBrightness(value + kVideoBrightnessStep)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (final preset in kVideoBrightnessPresets) ...[
                  Expanded(
                    child: Pressable(
                      onTap: () => onChanged(preset),
                      builder: (context, hovered, _) {
                        final active = value == preset;
                        return Container(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          decoration: BoxDecoration(
                            color: active
                                ? VyseColors.accent.withValues(alpha: .22)
                                : Colors.white.withValues(alpha: hovered ? .12 : .06),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: active
                                  ? VyseColors.accent.withValues(alpha: .75)
                                  : Colors.white.withValues(alpha: .08),
                            ),
                          ),
                          child: Text(
                            '$preset%',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                              color: active ? VyseColors.accent : Colors.white.withValues(alpha: .82),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (preset != kVideoBrightnessPresets.last) const SizedBox(width: 5),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StepPill extends StatelessWidget {
  const _StepPill({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: hovered ? .16 : .08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 16, color: Colors.white),
    ),
  );
}

/// Brief on-screen HUD shown when brightness is nudged via keyboard shortcuts.
class VideoBrightnessHud extends StatelessWidget {
  const VideoBrightnessHud({super.key, required this.percent});
  final int percent;

  @override
  Widget build(BuildContext context) {
    final value = clampVideoBrightness(percent);
    final fill = ((value - kMinVideoBrightness) / (kMaxVideoBrightness - kMinVideoBrightness)).clamp(0.0, 1.0);
    final changed = value != kDefaultVideoBrightness;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xDC0B0D14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: .14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            videoBrightnessIcon(value),
            size: 18,
            color: changed ? VyseColors.accent : Colors.white,
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 112,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 5,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: Colors.white.withValues(alpha: .18)),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fill,
                      child: ColoredBox(color: changed ? VyseColors.accent : Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 42,
            child: Text(
              '$value%',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: changed ? VyseColors.accent : Colors.white,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
