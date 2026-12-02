import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/catalog/content_warning.dart';

/// Netflix-style top-left content advisory banner shown briefly when video playback starts.
class ContentWarningOverlay extends StatelessWidget {
  const ContentWarningOverlay({
    super.key,
    required this.warning,
    required this.visible,
    this.compact = false,
  });

  final ContentWarning? warning;
  final bool visible;
  final bool compact;

  static Color _severityColor(AdvisorySeverity s) => switch (s) {
        AdvisorySeverity.none => const Color(0xFF9CA3AF),
        AdvisorySeverity.mild => const Color(0xFFF5C451),
        AdvisorySeverity.moderate => const Color(0xFFFB923C),
        AdvisorySeverity.severe => const Color(0xFFF87171),
      };

  @override
  Widget build(BuildContext context) {
    final w = warning;
    final entries = w?.activeEntries ?? const [];
    final show = visible && entries.isNotEmpty;
    final width = compact ? 236.0 : 272.0;

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: show ? 1 : 0,
        duration: Duration(milliseconds: show ? 320 : 500),
        curve: show ? Curves.easeOutCubic : Curves.easeInCubic,
        child: AnimatedSlide(
          offset: show ? Offset.zero : const Offset(-0.05, 0),
          duration: Duration(milliseconds: show ? 320 : 500),
          curve: Curves.easeOutCubic,
          child: entries.isEmpty
              ? const SizedBox.shrink()
              : Container(
                  width: width,
                  decoration: BoxDecoration(
                    color: const Color(0xCC090B11),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withValues(alpha: .11)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .48),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(width: 3.5, color: VyseColors.accent),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                compact ? 11 : 14,
                                compact ? 9 : 11,
                                compact ? 12 : 15,
                                compact ? 10 : 12,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'CONTENT WARNING',
                                          style: TextStyle(
                                            fontSize: compact ? 10 : 10.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 1.5,
                                            color: VyseColors.accent,
                                            decoration: TextDecoration.none,
                                          ),
                                        ),
                                      ),
                                      if (w?.rating != null && w!.rating!.trim().isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(alpha: .08),
                                            borderRadius: BorderRadius.circular(4),
                                            border: Border.all(color: Colors.white.withValues(alpha: .22)),
                                          ),
                                          child: Text(
                                            w.rating!.trim(),
                                            style: TextStyle(
                                              fontSize: compact ? 9.5 : 10,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.4,
                                              color: Colors.white,
                                              decoration: TextDecoration.none,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  Container(
                                    height: 1,
                                    margin: EdgeInsets.symmetric(vertical: compact ? 7 : 8),
                                    color: Colors.white.withValues(alpha: .09),
                                  ),
                                  for (var i = 0; i < entries.length; i++) ...[
                                    if (i > 0) SizedBox(height: compact ? 4 : 5),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            entries[i].category.label,
                                            style: TextStyle(
                                              fontSize: compact ? 10.5 : 11.5,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.8,
                                              color: Colors.white.withValues(alpha: .92),
                                              decoration: TextDecoration.none,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          width: 6,
                                          height: 6,
                                          margin: const EdgeInsets.only(right: 6),
                                          decoration: BoxDecoration(
                                            color: _severityColor(entries[i].severity),
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        Text(
                                          entries[i].severity.label,
                                          style: TextStyle(
                                            fontSize: compact ? 11 : 12,
                                            fontWeight: FontWeight.w600,
                                            color: _severityColor(entries[i].severity),
                                            decoration: TextDecoration.none,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
