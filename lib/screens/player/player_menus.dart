import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../data/anime/anime_sources.dart' show AnimeServer, animeServers;
import '../../data/app_settings.dart';
import '../../data/subtitles/subtitle_style.dart';
import '../../data/subtitles/subtitles.dart' as sub;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/dpad_reveal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../widgets/common.dart';
import 'tv_menus.dart';

/// The player's settings panel: a pane of frosted glass above the dock, over the video, with its
/// tabs and what's in them. It's plain Flutter, with no player in it.

abstract final class MenuInk {
  static const title = Color(0xFFF8F8FB);
  static const body = Color(0xE0FFFFFF);
  static const dim = Color(0xA3FFFFFF);
  static const faint = Color(0x66FFFFFF);
  static const hair = Color(0x14FFFFFF);
  static const hover = Color(0x12FFFFFF);

  /// Quick to arrive, slow to settle.
  static const ease = Cubic(.22, 1, .36, 1);
}

enum MenuTab {
  sources('Sources'),
  quality('Quality'),
  audio('Audio'),
  subtitles('Subtitles'),
  speed('Speed'),
  more('More'),
  defaults('Defaults'),

  /// Stream info and the report card (player_info.dart). On a TV a screen of its own, like the
  /// others; in the card it has no tab: More opens it, and More stays lit while it shows.
  info('Stream info');

  const MenuTab(this.label);
  final String label;
}

/// A phone on its side, or a short window: every pixel of height counts.
bool shortMenus(BuildContext context) => MediaQuery.sizeOf(context).height < 520;

/// On a TV a menu is the whole screen, over the picture: see tv_menus.dart. Each has a button
/// of its own on the controls (Subtitles, Audio, Sources; Settings holds quality, speed and the
/// rest side by side), so there are no tabs to go along and no list of menus to go through. The
/// desktop and phone apps keep the card above the dock.
bool get tvMenus => PlatformDetector.isTV();

/// Rows sit closer on a phone, or in a small window.
bool tightMenus(BuildContext context) {
  final s = MediaQuery.sizeOf(context);
  return s.width < 640 || s.height < 520;
}

// ───────────────────────── The panel ─────────────────────────

/// Where the panel goes in a box of a given size.
@immutable
class PanelFit {
  const PanelFit({required this.right, required this.bottom, required this.maxBody, required this.narrow, this.left, this.width, this.tv = false});

  /// A TV's menu: the whole screen, in columns ([tvMenus]).
  final bool tv;
  final double? left;
  final double right;
  final double? width;
  final double bottom;
  final double maxBody;
  final bool narrow; // no room for two columns

  static const _tabs = 60.0; // the tabs and the space round them
  static const _shortTabs = 48.0;

  factory PanelFit.of(Size box, {required double side, required double top, required double dockH, required EdgeInsets safe}) {
    final w = box.width, h = box.height;
    // a phone on its side, a small window: at the right, using the whole height
    if (h < 520) {
      final bottom = 8 + safe.bottom;
      final room = w - safe.horizontal - 20;
      return PanelFit(
        right: 10 + safe.right,
        width: math.min(room, (w * .52).clamp(340.0, 480.0)),
        bottom: bottom,
        maxBody: math.max(110, h - top - bottom - 8 - _shortTabs),
        narrow: true,
      );
    }
    // a phone held upright: edge to edge
    if (w < 640) {
      return PanelFit(
        left: 10 + safe.left,
        right: 10 + safe.right,
        bottom: dockH + 6,
        maxBody: (h - dockH - top - 96 - _tabs).clamp(180.0, 480.0),
        narrow: true,
      );
    }
    final width = math.min(w - side * 2, w >= 1400 ? 640.0 : 580.0);
    return PanelFit(
      right: side,
      width: width,
      bottom: dockH + 6,
      maxBody: (h - dockH - top - 84 - _tabs).clamp(170.0, 460.0),
      narrow: width < 520,
    );
  }
}

class PlayerPanel extends StatefulWidget {
  const PlayerPanel({
    super.key,
    required this.open,
    required this.tab,
    required this.onTab,
    required this.side,
    required this.top,
    required this.dockH,
    required this.body,
    this.bodyOf,
    this.value,
    this.hideTabs = const {},
  });
  final bool open;
  final MenuTab tab;
  final ValueChanged<MenuTab> onTab;
  final double side;
  final double top;
  final double dockH;
  final Widget Function(PanelFit fit) body;

  // ── on a TV only ([tvMenus]) ──

  /// Any menu's contents, not only [tab]'s: Settings shows three of them side by side.
  final Widget Function(MenuTab tab, PanelFit fit)? bodyOf;

  /// What each menu has in use, beside its name ("English", "2160p").
  final String Function(MenuTab tab)? value;

  final Set<MenuTab> hideTabs;

  @override
  State<PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends State<PlayerPanel> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 170),
    value: widget.open ? 1 : 0,
  );
  late final _v = CurvedAnimation(parent: _t, curve: MenuInk.ease, reverseCurve: Curves.easeInCubic);

  @override
  void didUpdateWidget(PlayerPanel old) {
    super.didUpdateWidget(old);
    if (old.open != widget.open) widget.open ? _t.forward() : _t.reverse();
    // On a TV, another menu while one is open: once it is built, focus goes to where it starts
    // (the choice in use). In the card the same for Stream info, which More's row opens in place
    // of More itself and whose first row goes back: the row that was pressed is gone either way.
    // Back in More the ring goes to More's tab, where it is when More is opened (the list being
    // left is still sliding out, and its first row must not be taken for the menu's start).
    if (widget.open && old.open && old.tab != widget.tab && (tvMenus || widget.tab == MenuTab.info || old.tab == MenuTab.info)) {
      _focusStartSoon(onTab: !tvMenus && old.tab == MenuTab.info);
    }
  }

  void _focusStartSoon({bool onTab = false}) {
    final scope = FocusScope.of(context, createDependency: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || InputModeTracker.currentMode != InputMode.keyboard) return;
      final start = Dpad.firstStop(scope, where: onTab ? (n) => DpadReveal.startsPageElse[n] ?? false : null);
      if (start != null) Dpad.giveFocus(start);
    });
  }

  @override
  void dispose() {
    _v.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => tvMenus ? _tv() : LayoutBuilder(
    builder: (context, box) {
      final fit = PanelFit.of(box.biggest, side: widget.side, top: widget.top, dockH: widget.dockH, safe: MediaQuery.paddingOf(context));
      final tight = tightMenus(context);
      final short = shortMenus(context);
      // nothing is built, and nothing is blurred, while it's shut
      final content = !widget.open && _t.isDismissed
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(short ? 8 : 10, short ? 8 : 10, short ? 8 : 10, short ? 0 : 2),
                  child: MenuSegments<MenuTab>(
                    value: widget.tab == MenuTab.info ? MenuTab.more : widget.tab,
                    height: short ? 34 : (tight ? 36 : 40),
                    fontSize: tight ? 12 : 13,
                    options: [
                      for (final t in MenuTab.values)
                        if (t != MenuTab.info && !widget.hideTabs.contains(t)) (t, t.label),
                    ],
                    onChanged: widget.onTab,
                    start: true,
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 340),
                  curve: MenuInk.ease,
                  alignment: Alignment.topCenter,
                  child: MenuSlide(
                    index: widget.tab.index,
                    child: ConstrainedBox(constraints: BoxConstraints(maxHeight: fit.maxBody), child: widget.body(fit)),
                  ),
                ),
              ],
            );
      return AnimatedBuilder(
        animation: _v,
        child: content,
        builder: (context, child) {
          if (child == null || _t.isDismissed) return const SizedBox.shrink();
          final v = _v.value.clamp(0.0, 1.0);
          final r = BorderRadius.circular(22);
          // The player draws the video on a native surface behind Flutter, where a
          // BackdropFilter can't see it, so the pane always takes the solid look (the blur
          // used to sit here, behind !lightEffects).
          final Widget pane = DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: r,
              // lit from above, like glass under a lamp
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF1B1D2A).withValues(alpha: .98 * v),
                  const Color(0xFF0B0C13).withValues(alpha: .98 * v),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: .12 * v)),
            ),
            child: Opacity(opacity: const Interval(.1, 1).transform(v), child: child),
          );
          return Stack(
            children: [
              Positioned(
                left: fit.left,
                right: fit.right,
                width: fit.width,
                bottom: fit.bottom,
                child: IgnorePointer(
                  ignoring: !widget.open,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {}, // keep taps inside the panel from closing it
                    child: Transform.translate(
                      offset: Offset(0, 16 * (1 - v)),
                      child: Transform.scale(
                        scale: .965 + .035 * v,
                        alignment: Alignment.bottomRight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: r,
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .5 * v), blurRadius: 46, offset: const Offset(0, 18))],
                          ),
                          child: ClipRRect(borderRadius: r, child: pane),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );

  // ── On a TV: the whole screen ──

  String _valueOf(MenuTab t) => widget.value?.call(t).trim() ?? '';

  /// The menus Settings shows side by side.
  static const _settings = [MenuTab.quality, MenuTab.speed, MenuTab.more];

  Widget _pane(MenuTab t, PanelFit fit) => widget.bodyOf?.call(t, fit) ?? (t == widget.tab ? widget.body(fit) : const SizedBox.shrink());

  Widget _tv() => AnimatedBuilder(
    animation: _v,
    builder: (context, _) {
      if (!widget.open && _t.isDismissed) return const SizedBox.shrink();
      const fit = PanelFit(right: 0, bottom: 0, maxBody: double.infinity, narrow: false, tv: true);
      final tab = widget.tab;
      final settings = _settings.contains(tab);
      // (the same widgets from the first frame of the fade to the last: a row that was rebuilt
      // as it finished would be a new row, and the ring on it would be gone)
      return IgnorePointer(
        ignoring: !widget.open,
        child: Opacity(
          // (a fade is an off-screen buffer the size of the screen while it lasts: a TV on the
          // lighter interface gets the menu at once, see core/lean.dart)
          opacity: Lean.on ? 1 : _v.value.clamp(0.0, 1.0),
          // (the shade is painted over the picture, which is never moved or shrunk for a menu)
          child: TvMenuScreen(
            child: MediaQuery(
              // a size up from the card: read from the sofa
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.1)),
              child: settings
                  ? TvMenuFrame(
                      title: 'Settings',
                      // (it opens with the ring in the menu that was asked for)
                      child: TvRails([for (final t in _settings) TvMenuScope(start: t == tab, child: _pane(t, fit))]),
                    )
                  : TvMenuFrame(title: tab.label, detail: _valueOf(tab), child: TvMenuScope(child: _pane(tab, fit))),
            ),
          ),
        ),
      );
    },
  );
}

/// Changes what it shows by sliding the way you moved, and only the new one sets the height.
class MenuSlide extends StatefulWidget {
  const MenuSlide({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<MenuSlide> createState() => _MenuSlideState();
}

class _MenuSlideState extends State<MenuSlide> {
  double _way = 1;

  @override
  void didUpdateWidget(MenuSlide old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) _way = widget.index > old.index ? 1 : -1;
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 280),
    switchInCurve: MenuInk.ease,
    switchOutCurve: Curves.easeOut,
    layoutBuilder: (current, previous) => Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.hardEdge,
      children: [
        for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: p),
        ?current,
      ],
    ),
    transitionBuilder: (child, a) {
      final arriving = child.key == ValueKey(widget.index);
      return FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: Offset(.06 * _way * (arriving ? 1 : -1), 0), end: Offset.zero).animate(a), child: child),
      );
    },
    child: KeyedSubtree(key: ValueKey(widget.index), child: widget.child),
  );
}

/// Each row arrives just after the one above it.
class Rise extends StatelessWidget {
  const Rise({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final delay = math.min(index, 8) * 22.0;
    final total = 320 + delay;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total.round()),
      curve: Interval(delay / total, 1, curve: MenuInk.ease),
      builder: (context, v, child) => Opacity(
        opacity: v.clamp(0.0, 1.0),
        child: Transform.translate(offset: Offset(0, (1 - v) * 10), child: child),
      ),
      child: child,
    );
  }
}

/// A list that fades out at its ends rather than being cut off.
class MenuScroll extends StatelessWidget {
  const MenuScroll({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(8, 6, 8, 12)});
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => EdgeFade(
    shader: (r) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Color(0x00FFFFFF), Colors.white, Colors.white, Color(0x00FFFFFF)],
      stops: [0, math.min(.2, 8 / r.height), math.max(.8, 1 - 20 / r.height), 1],
    ).createShader(r),
    child: SingleChildScrollView(
      padding: padding,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    ),
  );
}

/// A row of choices with one lit thumb that glides between them.
class MenuSegments<T> extends StatelessWidget {
  const MenuSegments({super.key, required this.value, required this.options, required this.onChanged, this.height = 40, this.fontSize = 13, this.start = false});

  /// These are a menu's tabs: with a D-pad the menu opens on the selected one, unless the
  /// tab it shows has a current choice to open on.
  final bool start;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final double height;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final at = options.indexWhere((o) => o.$1 == value);
    final radius = height * .34;
    final base = DefaultTextStyle.of(context).style;
    return LayoutBuilder(
      builder: (context, c) {
        final each = c.maxWidth / options.length;
        return Container(
          height: height,
          decoration: BoxDecoration(color: const Color(0x12FFFFFF), borderRadius: BorderRadius.circular(radius)),
          child: Stack(
            children: [
              if (at >= 0)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 360),
                  curve: MenuInk.ease,
                  left: at * each + 3,
                  width: each - 6,
                  top: 3,
                  bottom: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius - 3),
                      color: const Color(0x30FFFFFF),
                      border: Border.all(color: const Color(0x14FFFFFF)),
                      boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 10, offset: Offset(0, 3))],
                    ),
                  ),
                ),
              // one row to a D-pad: coming up or down into it lands on the tab that is showing
              DpadRail(
                child: Row(
                  children: [
                    for (final (v, label) in options)
                      Expanded(
                        child: Pressable(
                          onTap: () => onChanged(v),
                          autofocusFallback: start && v == value,
                          builder: (context, hovered, _) => Center(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 200),
                              style: base.merge(
                                TextStyle(
                                  fontSize: fontSize,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -.1,
                                  color: v == value ? Colors.white : (hovered ? MenuInk.body : MenuInk.dim),
                                ),
                              ),
                              child: Text(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// On a TV, once what [state] just changed is on screen: the ring goes one column to the right,
/// as the Right key would take it (OK on a language goes on into its subtitles).
void stepRightSoon(State state) => WidgetsBinding.instance.addPostFrameCallback((_) {
  if (!state.mounted || InputModeTracker.currentMode != InputMode.keyboard) return;
  FocusManager.instance.primaryFocus?.focusInDirection(TraversalDirection.right);
});

class MenuCaption extends StatelessWidget {
  const MenuCaption(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
    child: Text(text, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1.3, color: MenuInk.faint)),
  );
}

class MenuTag extends StatelessWidget {
  const MenuTag(this.text, {super.key, this.strong = false});
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
    decoration: BoxDecoration(
      color: strong ? VyseColors.accent.withValues(alpha: .17) : const Color(0x17FFFFFF),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 10.5, height: 1.35, fontWeight: FontWeight.w700, letterSpacing: .1, color: strong ? VyseColors.accent : MenuInk.dim),
    ),
  );
}

/// One choice. What's chosen is lit softly from the left.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.title,
    this.detail,
    this.tags = const [],
    this.selected = false,
    this.live = false,
    this.quiet = false,
    this.chevron = false,
    this.value,
    this.leading,
    this.onTap,
    this.titleLines = 1,
    this.start,
    this.entry = false,
    this.trailing,
  });
  final String title;

  /// In a column of a TV menu: where a D-pad lands coming into the column from beside it.
  final bool entry;

  /// Something small at the row's end, before its tick: a count.
  final Widget? trailing;
  final String? detail;
  final List<Widget> tags;
  final bool selected;

  /// Whether a D-pad lands here when the menu opens on this row's tab. Left out: it does if
  /// this is the current choice ([selected]), so a list opens on what is in use.
  final bool? start;
  final bool live; // playing right now: moving bars, not a tick
  final bool quiet; // something's wrong with it
  final bool chevron; // goes somewhere
  final String? value;
  final Widget? leading;
  final VoidCallback? onTap;
  final int titleLines;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    final short = shortMenus(context);
    final inline = short && detail != null && detail!.isNotEmpty; // title and detail share the line
    final base = DefaultTextStyle.of(context).style;
    return Pressable(
      onTap: onTap,
      // (a TV's screen of several menus starts in one of them: TvMenuScope.start)
      autofocus: (start ?? selected) && (TvMenuScope.maybeOf(context)?.start ?? true),
      railEntry: entry,
      builder: (context, hovered, pressed) => AnimatedScale(
        scale: pressed ? .985 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: MenuInk.ease,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: EdgeInsets.fromLTRB(hovered && !selected ? 16 : 13, short ? 10 : (tight ? 9 : 11), 12, short ? 10 : (tight ? 9 : 11)),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            color: selected ? null : (hovered ? MenuInk.hover : const Color(0x00FFFFFF)),
            gradient: selected
                ? LinearGradient(
                    colors: [VyseColors.accent.withValues(alpha: .24), VyseColors.accent.withValues(alpha: .09), VyseColors.accent.withValues(alpha: .02)],
                    stops: const [0, .6, 1],
                  )
                : null,
          ),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 11)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      style: base.merge(
                        TextStyle(
                          fontSize: tight ? 14 : 14.5,
                          height: 1.28,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          letterSpacing: -.15,
                          color: quiet ? MenuInk.dim : (selected || hovered ? Colors.white : MenuInk.body),
                        ),
                      ),
                      child: inline
                          ? Text.rich(
                              TextSpan(
                                text: title,
                                children: [
                                  TextSpan(
                                    text: '    $detail',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, letterSpacing: 0, color: selected ? MenuInk.body : MenuInk.dim),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : Text(title, maxLines: short ? 1 : titleLines, overflow: TextOverflow.ellipsis),
                    ),
                    if (!inline && detail != null && detail!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          detail!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: tight ? 11.5 : 12, height: 1.3, color: selected ? MenuInk.body : MenuInk.dim),
                        ),
                      ),
                    if (tags.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Wrap(spacing: 5, runSpacing: 4, children: tags),
                      ),
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 170),
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: tight ? 11.5 : 12.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? MenuInk.title : MenuInk.dim,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
              if (trailing != null) ...[const SizedBox(width: 10), trailing!],
              if (selected || chevron)
                SizedBox(
                  width: 32,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: chevron
                        ? Icon(Icons.chevron_right_rounded, size: 21, color: selected ? VyseColors.accent : MenuInk.faint)
                        : (live ? const LiveBars() : Icon(Icons.check_rounded, size: 19, color: VyseColors.accent)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three bars that move: this one is playing.
class LiveBars extends StatefulWidget {
  const LiveBars({super.key, this.color, this.height = 14});

  /// The theme's accent unless given.
  final Color? color;
  final double height;

  @override
  State<LiveBars> createState() => _LiveBarsState();
}

class _LiveBarsState extends State<LiveBars> with SingleTickerProviderStateMixin {
  late final _t = Lean.loop(AnimationController(vsync: this, duration: const Duration(milliseconds: 1800)));

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size(widget.height * 1.1, widget.height), painter: _Bars(_t, widget.color ?? VyseColors.accent)),
  );
}

class _Bars extends CustomPainter {
  _Bars(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / 4.6;
    final paint = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      final a = t.value * math.pi * 2;
      final v = .5 + .28 * math.sin(a * 2 + i * 2.1) + .22 * math.sin(a * 3 + i * 1.3);
      final h = size.height * (.26 + .74 * v.clamp(0.0, 1.0));
      final x = i * w * 1.8;
      canvas.drawRRect(RRect.fromLTRBR(x, size.height - h, x + w, size.height, Radius.circular(w / 2)), paint);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.color != color;
}

/// A step to somewhere else: sync subtitles, another source.
class _Onward extends StatelessWidget {
  const _Onward({required this.title, required this.detail, required this.onTap});
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .985 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: EdgeInsets.symmetric(vertical: shortMenus(context) ? 2 : 3),
        padding: shortMenus(context) ? const EdgeInsets.fromLTRB(13, 9, 12, 9) : const EdgeInsets.fromLTRB(13, 11, 12, 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          color: Colors.white.withValues(alpha: hovered ? .13 : .07),
          border: Border.all(color: MenuInk.hair),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.28, fontWeight: FontWeight.w700, letterSpacing: -.15, color: MenuInk.title)),
                  if (!shortMenus(context)) ...[
                    const SizedBox(height: 2),
                    Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, height: 1.3, color: MenuInk.dim)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            AnimatedSlide(
              offset: Offset(hovered ? .16 : 0, 0),
              duration: const Duration(milliseconds: 220),
              curve: MenuInk.ease,
              child: Icon(Icons.arrow_forward_rounded, size: 19, color: VyseColors.accent),
            ),
          ],
        ),
      ),
    ),
  );
}

// ───────────────────────── Sources ─────────────────────────

enum SourceState { loading, ready, dead }

class MenuSource {
  const MenuSource({required this.name, this.note, this.quality, this.state = SourceState.ready, this.current = false, this.onTap});
  final String name;
  final String? note;
  final String? quality;
  final SourceState state;
  final bool current;
  final VoidCallback? onTap;
}

class SourcesPane extends StatelessWidget {
  const SourcesPane({super.key, required this.sources, this.now, this.onMore});
  final List<MenuSource> sources;
  final Widget? now; // what's playing, when it came from an addon
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    var i = 0;
    final tv = TvMenuScope.isIn(context);
    return _column(
      tv: tv,
      children: [
        if (now != null) Rise(index: i++, child: now!),
        for (final s in sources)
          Rise(
            index: i++,
            child: MenuRow(
              title: s.name,
              detail: switch (s.state) {
                SourceState.dead => 'Not working for this one · retry',
                SourceState.loading => 'Checking…',
                SourceState.ready => s.note,
              },
              value: s.quality,
              quiet: s.state == SourceState.dead,
              selected: s.current,
              live: true,
              leading: switch (s.state) {
                SourceState.dead => const _Dot(color: Color(0xFFFF5A5F)),
                SourceState.loading => const SizedBox.square(dimension: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: MenuInk.body)),
                SourceState.ready => null,
              },
              onTap: s.onTap,
            ),
          ),
        if (onMore != null)
          Rise(
            index: i++,
            child: _Onward(title: 'Choose another source', detail: 'Your addons’ list, over the video', onTap: onMore!),
          ),
      ],
    );
  }

  /// One column on a TV; the card's list everywhere else.
  static Widget _column({required bool tv, required List<Widget> children}) =>
      tv ? TvRail(title: 'Servers', width: 470, children: children) : MenuScroll(children: children);
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      boxShadow: [BoxShadow(color: color.withValues(alpha: .55), blurRadius: 7)],
    ),
  );
}

/// One way to play from a film source: a Movy server, or one of a source's links.
class MenuLink {
  const MenuLink({required this.name, this.quality, this.format, this.audio, this.state, this.current = false, this.unsupported = false, this.onTap});
  final String name;

  /// This player can't play this kind of link (DASH in the Linux build): trying again won't help.
  final bool unsupported;
  final String? quality; // '1080p', '4K'… when it's known
  final String? format; // 'HLS', 'MP4', 'MKV'…
  final String? audio; // dubbed into this language
  final SourceState? state; // null: not tried yet
  final bool current;
  final VoidCallback? onTap;
}

class MenuFilmSource {
  const MenuFilmSource({
    required this.id,
    required this.name,
    required this.note,
    this.servers = false,
    this.state,
    this.links = const [],
    this.onOpen,
  });
  final String id;
  final String name;
  final String note;
  final bool servers; // its links are servers, each asked when it's tried (Movy)
  final SourceState? state; // its own lookup; null: not looked up yet
  final List<MenuLink> links;
  final VoidCallback? onOpen; // look it up (again)
}

/// Film and TV sources in the order they're asked. Each opens to its links, with their quality
/// and format, the way a subtitle language opens to its files. Nothing is looked up until it's
/// reached in the search, or opened here.
class FilmSourcesPane extends StatefulWidget {
  const FilmSourcesPane({super.key, required this.sources, this.hostOrder = false});
  final List<MenuFilmSource> sources;
  final bool hostOrder; // a party guest: the host's list and order
  @override
  State<FilmSourcesPane> createState() => _FilmSourcesPaneState();
}

class _FilmSourcesPaneState extends State<FilmSourcesPane> {
  String? _open; // the source being browsed

  @override
  Widget build(BuildContext context) {
    if (TvMenuScope.isIn(context)) return _tvRails();
    final open = widget.sources.where((s) => s.id == _open).firstOrNull;
    return MenuSlide(index: open == null ? 0 : 1, child: open == null ? _sources() : _links(open));
  }

  void _openSource(MenuFilmSource s) {
    setState(() => _open = s.id);
    if (s.state == null || s.state == SourceState.dead) s.onOpen?.call();
    // (on a TV its links are the column beside it: OK on a source goes on into them)
    if (TvMenuScope.isIn(context)) stepRightSoon(this);
  }

  /// On a TV: the sources in one column and, beside it, the links of the one opened (the one
  /// playing, until another is opened). Nothing is looked up until its source is opened.
  Widget _tvRails() {
    final sources = widget.sources;
    final playing = sources.where((s) => s.links.any((l) => l.current)).firstOrNull;
    final open = sources.where((s) => s.id == _open).firstOrNull ?? playing;
    return TvRails([
      TvRail(
        title: widget.hostOrder ? "In the host's order" : 'In your order',
        width: 330,
        children: [
          for (var n = 0; n < sources.length; n++)
            // the menu opens on the source that is playing (its link does nothing when pressed, so
            // the ring does not stop on it); with nothing playing, on the first source
            _source(n + 1, sources[n], start: playing == null ? n == 0 : identical(sources[n], playing), entry: open == null ? n == 0 : identical(sources[n], open)),
          TvNote(widget.hostOrder ? 'The host’s Settings → Sources sets this list' : 'Change the order in Settings → Sources'),
        ],
      ),
      if (open != null)
        TvRail(title: open.name, width: 420, count: open.links.isEmpty ? null : open.links.length, children: _tvLinks(open)),
    ]);
  }

  List<Widget> _tvLinks(MenuFilmSource s) {
    if (s.state == SourceState.loading && s.links.isEmpty) return [TvNote('Looking for links on ${s.name}…', busy: true)];
    if (s.state == SourceState.dead) {
      return [
        TvNote('${s.name} has nothing for this one'),
        if (s.onOpen != null) _Onward(title: 'Look again', detail: 'Asks ${s.name} once more', onTap: s.onOpen!),
      ];
    }
    if (s.links.isEmpty) return [TvNote(s.note)];
    // (coming in from the sources: the first link there is something to do with)
    final into = s.links.where((l) => !l.current && l.state != SourceState.loading).firstOrNull;
    return [for (final l in s.links) _link(l, entry: identical(l, into))];
  }

  Widget _sources() {
    var i = 0;
    return MenuScroll(
      children: [
        MenuCaption(widget.hostOrder ? "IN THE HOST'S ORDER" : 'IN YOUR ORDER'),
        for (var n = 0; n < widget.sources.length; n++) Rise(index: i++, child: _source(n + 1, widget.sources[n])),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
          child: Text(
            widget.hostOrder ? 'The host’s Settings → Sources sets this list' : 'Change the order in Settings → Sources',
            style: const TextStyle(fontSize: 11.5, color: MenuInk.faint),
          ),
        ),
      ],
    );
  }

  Widget _source(int rank, MenuFilmSource s, {bool? start, bool entry = false}) {
    final now = s.links.where((l) => l.current).firstOrNull;
    final trying = s.links.where((l) => l.state == SourceState.loading).firstOrNull;
    final looking = s.state == SourceState.loading || trying != null;
    final dead = s.state == SourceState.dead;
    final failed = s.links.where((l) => l.state == SourceState.dead && !l.current).length;
    final unit = s.servers ? 'server' : 'link';
    final best = _best(s.links);
    final detail = now != null
        ? 'Playing ${now.name}'
        : s.state == SourceState.loading
        ? 'Looking for links…'
        : trying != null
        ? 'Trying ${trying.name}…'
        : dead
        ? 'Nothing for this one · look again'
        : s.state == null || (s.servers && failed == 0)
        ? s.note
        : [
            '${s.links.length} ${s.links.length == 1 ? unit : '${unit}s'}',
            if (best != null && !s.servers) 'up to $best',
            if (failed > 0) '$failed didn’t play',
          ].join(' · ');
    return MenuRow(
      title: s.name,
      detail: detail,
      value: now?.quality,
      selected: now != null,
      start: start,
      entry: entry,
      quiet: dead,
      chevron: true,
      leading: SizedBox(
        width: 18,
        child: Center(
          child: looking
              ? const SizedBox.square(dimension: 11, child: CircularProgressIndicator(strokeWidth: 1.5, color: MenuInk.body))
              : dead
              ? const _Dot(color: Color(0xFFFF5A5F))
              : Text(
                  '$rank',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: now != null ? VyseColors.accent : MenuInk.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
        ),
      ),
      onTap: () => _openSource(s),
    );
  }

  static const _ranks = ['4K', '2160p', '1440p', '1080p', '720p', '480p', '360p'];

  /// The best quality a source's links say they have.
  static String? _best(List<MenuLink> links) {
    String? best;
    for (final l in links) {
      final r = _ranks.indexOf(l.quality ?? '');
      if (r >= 0 && (best == null || r < _ranks.indexOf(best))) best = l.quality;
    }
    return best;
  }

  Widget _links(MenuFilmSource s) {
    final looking = s.state == SourceState.loading || (s.state == null && !s.servers);
    final unit = s.servers ? 'servers' : 'links';
    return MenuScroll(
      children: [
        Pressable(
          onTap: () => setState(() => _open = null),
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 12, 6),
            child: Row(
              children: [
                Icon(Icons.chevron_left_rounded, size: 23, color: hovered ? Colors.white : MenuInk.dim),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, letterSpacing: -.15, color: MenuInk.title)),
                ),
                const SizedBox(width: 8),
                if (s.links.isNotEmpty) Text('${s.links.length} $unit', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MenuInk.faint)),
              ],
            ),
          ),
        ),
        if (looking && s.links.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
            child: Row(
              children: [
                const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white)),
                const SizedBox(width: 12),
                Expanded(child: Text('Looking for links on ${s.name}…', style: const TextStyle(fontSize: 13, color: MenuInk.body))),
              ],
            ),
          )
        else if (s.state == SourceState.dead) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Text('${s.name} has nothing for this one', style: const TextStyle(fontSize: 13, color: MenuInk.dim)),
          ),
          if (s.onOpen != null) _Onward(title: 'Look again', detail: 'Asks ${s.name} once more', onTap: s.onOpen!),
        ] else
          for (var i = 0; i < s.links.length; i++) Rise(index: i, child: _link(s.links[i])),
      ],
    );
  }

  Widget _link(MenuLink l, {bool entry = false}) {
    final dead = !l.current && l.state == SourceState.dead;
    final trying = l.state == SourceState.loading;
    return MenuRow(
      title: l.name,
      detail: l.current
          ? 'Playing now'
          : trying
          ? 'Checking it plays…'
          : dead
          ? (l.unsupported ? 'This player can’t play ${l.format ?? 'these'} links' : 'Didn’t play · try again')
          : null,
      value: l.quality ?? (l.format == 'HLS' ? 'Auto' : null),
      tags: [
        if (l.audio != null) MenuTag(audioTag(l.audio!), strong: true),
        if (l.format != null) MenuTag(l.format!),
      ],
      selected: l.current,
      entry: entry,
      live: true,
      quiet: dead,
      leading: trying
          ? const SizedBox.square(dimension: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: MenuInk.body))
          : dead
          ? const _Dot(color: Color(0xFFFF5A5F))
          : null,
      onTap: l.current || trying ? null : l.onTap,
    );
  }
}

/// What's playing from an addon: its logo, its line, its badges.
class MenuNow extends StatelessWidget {
  const MenuNow({super.key, required this.title, required this.leading, this.badges});
  final String title;
  final Widget leading;
  final Widget? badges;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(13, 8, 13, 10),
    child: Row(
      children: [
        leading,
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, letterSpacing: -.1, color: MenuInk.title)),
              if (badges != null) Padding(padding: const EdgeInsets.only(top: 5), child: badges),
            ],
          ),
        ),
        const SizedBox(width: 10),
        const LiveBars(),
      ],
    ),
  );
}

// ───────────────────────── Quality ─────────────────────────

class MenuQuality {
  const MenuQuality({required this.label, this.detail, this.selected = false, this.onTap});
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback? onTap;
}

class QualityPane extends StatelessWidget {
  const QualityPane({super.key, required this.items, this.auto, this.only});
  final List<MenuQuality> items;
  final MenuQuality? auto;
  final MenuQuality? only; // the server has one quality

  @override
  Widget build(BuildContext context) {
    var i = 0;
    // On a TV it is one of Settings' columns: narrow, so a quality's size goes under its name.
    if (TvMenuScope.isIn(context)) {
      return TvRail(
        title: 'Quality',
        width: 240,
        children: [
          if (only != null) MenuRow(title: only!.label, detail: only!.detail, selected: true, entry: true, onTap: () {}),
          if (auto != null) MenuRow(title: auto!.label, detail: auto!.detail, selected: auto!.selected, entry: auto!.selected, onTap: auto!.onTap),
          for (final q in items) MenuRow(title: q.label, detail: q.detail, selected: q.selected, entry: q.selected, onTap: q.onTap),
        ],
      );
    }
    return MenuScroll(
      children: [
        if (only != null) Rise(index: i++, child: MenuRow(title: only!.label, detail: only!.detail, selected: true, onTap: () {})),
        if (auto != null) Rise(index: i++, child: MenuRow(title: auto!.label, detail: auto!.detail, selected: auto!.selected, onTap: auto!.onTap)),
        for (final q in items)
          Rise(
            index: i++,
            child: MenuRow(title: q.label, value: q.detail, selected: q.selected, onTap: q.onTap),
          ),
      ],
    );
  }
}

// ───────────────────────── Audio ─────────────────────────

class MenuAudio {
  const MenuAudio({required this.title, this.detail, this.current = false, this.onTap});
  final String title;
  final String? detail;
  final bool current;
  final VoidCallback? onTap;
}

/// A link's or server's language as its source words it, for a menu: 'Hindi', and 'English
/// subtitles' for the sources' 'English sub' (the sound stays as it is, the subtitles are in).
String audioLabel(String audio) {
  final a = audio.trim();
  final m = RegExp(r'^(.*\S)\s+subs?$', caseSensitive: false).firstMatch(a);
  return m == null ? a : '${m[1]} subtitles';
}

/// The same as a tag on a link: 'Hindi audio', 'English subtitles'.
String audioTag(String audio) {
  final label = audioLabel(audio);
  return label.endsWith(' subtitles') ? label : '$label audio';
}

class AudioPane extends StatelessWidget {
  const AudioPane({super.key, required this.tracks, this.links = const [], this.linksCaption = 'ON ANOTHER LINK', this.elsewhere = const [], this.sound = const []});
  final List<MenuAudio> tracks;
  final List<MenuAudio> links; // languages on the playing source's other links
  final String linksCaption;
  final List<MenuAudio> elsewhere; // languages on other servers
  final List<Widget> sound; // sync, passthrough, channels, levelling

  @override
  Widget build(BuildContext context) {
    var i = 0;
    // On a TV: what there is to hear in one column, how it sounds in the one beside it.
    if (TvMenuScope.isIn(context)) {
      return TvRails([
        TvRail(
          title: 'Tracks',
          width: 400,
          count: tracks.length > 1 ? tracks.length : null,
          children: [
            if (tracks.isEmpty) const TvNote('Loading…', busy: true),
            for (final t in tracks) MenuRow(title: t.title, detail: t.detail, selected: t.current, entry: t.current, live: true, onTap: t.onTap),
            if (links.isNotEmpty) ...[
              MenuCaption(linksCaption),
              for (final t in links) MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ],
            if (elsewhere.isNotEmpty) ...[
              const MenuCaption('ON ANOTHER SERVER'),
              for (final t in elsewhere) MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ],
          ],
        ),
        if (sound.isNotEmpty) TvRail(title: 'Sound', width: 430, children: sound),
      ]);
    }
    return MenuScroll(
      children: [
        if (tracks.isEmpty) Rise(index: i++, child: const MenuRow(title: 'Loading…')),
        for (final t in tracks)
          Rise(
            index: i++,
            child: MenuRow(title: t.title, detail: t.detail, selected: t.current, live: true, onTap: t.onTap),
          ),
        if (links.isNotEmpty) ...[
          MenuCaption(linksCaption),
          for (final t in links)
            Rise(
              index: i++,
              child: MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ),
        ],
        if (elsewhere.isNotEmpty) ...[
          const MenuCaption('ON ANOTHER SERVER'),
          for (final t in elsewhere)
            Rise(
              index: i++,
              child: MenuRow(title: t.title, detail: t.detail, chevron: true, onTap: t.onTap),
            ),
        ],
        if (sound.isNotEmpty) ...[
          const MenuCaption('SOUND'),
          for (final w in sound) Rise(index: i++, child: w),
        ],
      ],
    );
  }
}

// ───────────────────────── Speed ─────────────────────────

class SpeedPane extends StatelessWidget {
  const SpeedPane({super.key, required this.speeds, this.more = const [], required this.value, required this.onChanged, required this.position, required this.duration});
  final List<(double, String)> speeds;
  final List<(double, String)> more; // a second row: slow motion and fast forward
  final double value;
  final ValueChanged<double> onChanged;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    final shown = value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';
    // On a TV it is one of Settings' columns: every speed a row, slowest first.
    if (TvMenuScope.isIn(context)) {
      final all = [...speeds, ...more]..sort((a, b) => a.$1.compareTo(b.$1));
      return TvRail(
        title: 'Speed',
        width: 190,
        children: [
          for (final (speed, label) in all) MenuRow(title: label, selected: speed == value, entry: speed == value, onTap: () => onChanged(speed)),
        ],
      );
    }
    return MenuScroll(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      children: [
        Rise(
          index: 0,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: shown),
                    TextSpan(text: '×', style: TextStyle(fontSize: tight ? 22 : 28, fontWeight: FontWeight.w500, letterSpacing: 0, color: MenuInk.dim)),
                  ],
                ),
                style: TextStyle(fontSize: tight ? 38 : 50, height: 1, fontWeight: FontWeight.w800, letterSpacing: tight ? -1.4 : -2, color: MenuInk.title, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: AnimatedBuilder(
                  animation: Listenable.merge([position, duration]),
                  builder: (context, _) {
                    final left = duration.value - position.value;
                    final real = left * (1 / value);
                    final ends = duration.value > Duration.zero ? TimeOfDay.fromDateTime(DateTime.now().add(real)).format(context) : null;
                    final saved = (left - real).inMinutes;
                    return Text(
                      [
                        if (ends != null) 'Ends $ends',
                        if (saved > 0) '$saved min sooner',
                        if (saved < 0) '${-saved} min later',
                      ].join('\n'),
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: tight ? 12 : 13, height: 1.35, color: MenuInk.dim),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: tight ? 12 : 16),
        Rise(
          index: 1,
          child: MenuSegments<double>(value: value, height: tight ? 38 : 42, fontSize: tight ? 12 : 13, options: speeds, onChanged: onChanged),
        ),
        if (more.isNotEmpty) ...[
          const SizedBox(height: 8),
          Rise(
            index: 2,
            child: MenuSegments<double>(value: value, height: tight ? 34 : 38, fontSize: tight ? 12 : 12.5, options: more, onChanged: onChanged),
          ),
        ],
      ],
    );
  }
}

// ───────────────────────── Subtitles ─────────────────────────

/// Tracks and how they look: side by side when there's room, otherwise a tab each.
class SubtitlesPane extends StatefulWidget {
  const SubtitlesPane({
    super.key,
    required this.fit,
    required this.offset,
    required this.tracks,
    required this.loading,
    required this.active,
    required this.onTrack,
    required this.onSync,
    this.art,
    this.autoSync = false,
    this.autoSyncNote,
    this.onAutoSync,
  });
  final PanelFit fit;
  final double offset;
  final List<sub.SubtitleTrack> tracks;
  final bool loading;
  final sub.SubtitleTrack? active;
  final ValueChanged<sub.SubtitleTrack?> onTrack;
  final VoidCallback onSync;
  final String? art;

  /// "Sync automatically" (the setting of that name), under Sync subtitles when [onAutoSync] is
  /// given; [autoSyncNote] says what it is doing for this video.
  final bool autoSync;
  final String? autoSyncNote;
  final ValueChanged<bool>? onAutoSync;

  @override
  State<SubtitlesPane> createState() => _SubtitlesPaneState();
}

class _SubtitlesPaneState extends State<SubtitlesPane> {
  bool _style = false;
  String? _open; // the language being browsed
  bool _onOff = false; // a TV: the ring is on Off, so no language's subtitles show beside it

  @override
  Widget build(BuildContext context) {
    if (widget.fit.tv) return _tvRails();
    final list = MenuSlide(index: _open == null ? 0 : 1, child: _open == null ? _languages() : _files(_open!));
    if (!widget.fit.narrow) {
      return SizedBox(
        height: widget.fit.maxBody,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: list),
            Container(width: 1, margin: const EdgeInsets.symmetric(vertical: 12), color: MenuInk.hair),
            SizedBox(width: 244, child: _SubtitleStyle(art: widget.art)),
          ],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(10, shortMenus(context) ? 6 : 8, 10, 0),
          child: MenuSegments<bool>(
            value: _style,
            height: shortMenus(context) ? 30 : 32,
            fontSize: 12,
            options: const [(false, 'Tracks'), (true, 'Appearance')],
            onChanged: (v) => setState(() => _style = v),
          ),
        ),
        Flexible(
          child: MenuSlide(index: _style ? 1 : 0, child: _style ? _SubtitleStyle(art: widget.art) : list),
        ),
      ],
    );
  }

  Map<String, List<sub.SubtitleTrack>> get _groups {
    final groups = <String, List<sub.SubtitleTrack>>{};
    for (final t in widget.tracks) {
      (groups[t.language] ??= []).add(t);
    }
    return groups;
  }

  Widget _languages() {
    final groups = _groups;
    final real = groups.entries.where((e) => e.value.any((t) => !t.translated)).toList();
    final made = groups.entries.where((e) => e.value.every((t) => t.translated)).toList();
    var i = 0;
    return MenuScroll(
      children: [
        Rise(
          index: i++,
          child: _Onward(
            title: 'Sync subtitles',
            detail: widget.offset == 0 ? 'Line them up with the dialogue' : 'Offset ${widget.offset > 0 ? '+' : ''}${widget.offset}s',
            onTap: widget.onSync,
          ),
        ),
        // (a setting, not a choice of subtitle: its state in words, no tick)
        if (widget.onAutoSync case final onAutoSync?)
          Rise(
            index: i++,
            child: MenuRow(title: 'Sync automatically', detail: widget.autoSyncNote, value: widget.autoSync ? 'On' : 'Off', onTap: () => onAutoSync(!widget.autoSync)),
          ),
        Rise(
          index: i++,
          child: MenuRow(title: 'Off', selected: widget.active == null, onTap: () => widget.onTrack(null)),
        ),
        if (widget.loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
          )
        else if (groups.isEmpty)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text('No subtitles found for this one', style: TextStyle(fontSize: 12.5, color: MenuInk.dim)),
          )
        else ...[
          for (final e in real) Rise(index: i++, child: _language(e.key, e.value)),
          if (made.isNotEmpty) ...[
            const MenuCaption('AUTO-TRANSLATED'),
            for (final e in made) Rise(index: i++, child: _language(e.key, e.value)),
          ],
        ],
      ],
    );
  }

  Widget _language(String lang, List<sub.SubtitleTrack> list) {
    final real = list.where((t) => !t.translated).length;
    final on = widget.active?.language == lang;
    return MenuRow(
      title: lang,
      detail: [
        if (real > 0) '$real ${real == 1 ? 'file' : 'files'}' else 'Translated on demand',
        if (on) _name(widget.active!, list),
      ].join(' · '),
      chevron: true,
      selected: on,
      onTap: () => setState(() => _open = lang),
    );
  }

  /// Timed to a camera copy in a cinema: off against a Blu-ray or web release.
  static bool _cam(sub.SubtitleTrack t) => RegExp(r'(^|[^a-z0-9])(hd-?cam|cam(rip)?|hd-?ts|telesync|ts|tc|telecine|hdtc)([^a-z0-9]|$)', caseSensitive: false).hasMatch(t.release);

  /// For extras rather than the film: a making-of, trailer, featurette.
  static bool _extra(sub.SubtitleTrack t) =>
      RegExp(r'making[ ._-]?of|behind[ ._-]?the[ ._-]?scenes|featurette|trailer|teaser|bonus|extras|the[ ._-]?asylums?[ ._-]', caseSensitive: false).hasMatch(t.release);

  /// A language's subtitles: ones likely to be off (camera copies, extras) go last; the rest
  /// keep their order.
  List<sub.SubtitleTrack> _ordered(String lang) {
    final all = _groups[lang] ?? const <sub.SubtitleTrack>[];
    return [...all.where((t) => !_cam(t) && !_extra(t)), ...all.where((t) => _cam(t) && !_extra(t)), ...all.where(_extra)];
  }

  Widget _fileRow(sub.SubtitleTrack t, List<sub.SubtitleTrack> list, {bool entry = false}) => MenuRow(
    title: _name(t, list),
    titleLines: 2,
    selected: t.id == widget.active?.id,
    entry: entry,
    tags: [
      // inside the video, or a file in the torrent
      if (t.provider == 'Built in') const MenuTag('Built in', strong: true),
      // anime: which of our servers it came from (they're all in the menu at once)
      if (animeServers.any((s) => s.name == t.provider)) MenuTag('From ${t.provider}'),
      if (t.translated) const MenuTag('Auto-translated'),
      if (t.hearingImpaired) const MenuTag('SDH'),
      if (_extra(t)) const MenuTag('Maybe not this film') else if (_cam(t)) const MenuTag('Cam copy timing'),
      MenuTag(t.format.toUpperCase()),
    ],
    onTap: () => widget.onTrack(t),
  );

  // ── On a TV: three columns ──

  /// Tells when the ring comes onto [child], or onto something inside it.
  static Widget _onRing(VoidCallback arrived, Widget child) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (has) {
      if (has) arrived();
    },
    child: child,
  );

  void _browse(String? lang) {
    final off = lang == null;
    if (_onOff == off && (off || _open == lang)) return;
    setState(() {
      _onOff = off;
      if (!off) _open = lang;
    });
  }

  /// Languages; the subtitles of the language the ring is on (the one in use, when the menu
  /// opens); and how subtitles look. Moving down the languages shows each one's subtitles
  /// beside it at once, and OK or Right goes into them.
  Widget _tvRails() {
    final groups = _groups;
    final real = groups.entries.where((e) => e.value.any((t) => !t.translated)).toList();
    final made = groups.entries.where((e) => e.value.every((t) => t.translated)).toList();
    final active = widget.active;
    final using = active != null && groups.containsKey(active.language) ? active.language : null;
    final open = _onOff ? null : (_open != null && groups.containsKey(_open) ? _open : using);
    final files = open == null ? const <sub.SubtitleTrack>[] : _ordered(open);
    final first = files.any((t) => t.id == active?.id) ? null : files.firstOrNull;

    Widget language(String lang, List<sub.SubtitleTrack> list) {
      final count = list.where((t) => !t.translated).length;
      return _onRing(
        () => _browse(lang),
        MenuRow(
          title: lang,
          detail: count == 0 ? 'Translated on demand' : null,
          selected: using == lang,
          start: false, // (the menu opens on the subtitle in use, in the next column)
          entry: open == lang,
          trailing: count == 0 ? null : TvCount(count, lit: using == lang),
          onTap: () {
            _browse(lang);
            stepRightSoon(this);
          },
        ),
      );
    }

    return TvRails([
      TvRail(
        title: 'Languages',
        width: 200,
        children: [
          _onRing(
            () => _browse(null),
            MenuRow(title: 'Off', selected: active == null, entry: open == null, onTap: () => widget.onTrack(null)),
          ),
          if (widget.loading) const TvNote('Looking…', busy: true),
          for (final e in real) language(e.key, e.value),
          if (made.isNotEmpty) ...[
            const MenuCaption('AUTO-TRANSLATED'),
            for (final e in made) language(e.key, e.value),
          ],
        ],
      ),
      TvRail(
        title: open ?? 'Subtitles',
        width: 330,
        count: files.isEmpty ? null : files.length,
        children: [
          if (open != null)
            for (final t in files) _fileRow(t, files, entry: t.id == active?.id || identical(t, first))
          else if (widget.loading && groups.isEmpty)
            const TvNote('Looking for subtitles…', busy: true)
          else if (groups.isEmpty)
            const TvNote('No subtitles found for this one')
          else
            TvNote(active == null ? 'Subtitles are off. Pick a language to see what it has.' : 'Off turns subtitles off.'),
        ],
      ),
      _SubtitleStyle(
        art: widget.art,
        tv: true,
        offset: widget.offset,
        onSync: widget.onSync,
        autoSync: widget.autoSync,
        autoSyncNote: widget.autoSyncNote,
        onAutoSync: widget.onAutoSync,
      ),
    ]);
  }

  Widget _files(String lang) {
    final list = _ordered(lang);
    return MenuScroll(
      children: [
        Pressable(
          onTap: () => setState(() => _open = null),
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 12, 6),
            child: Row(
              children: [
                Icon(Icons.chevron_left_rounded, size: 23, color: hovered ? Colors.white : MenuInk.dim),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(lang, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, letterSpacing: -.15, color: MenuInk.title)),
                ),
                const SizedBox(width: 8),
                Text('${list.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MenuInk.faint)),
              ],
            ),
          ),
        ),
        for (var i = 0; i < list.length; i++) Rise(index: i, child: _fileRow(list[i], list)),
      ],
    );
  }

  /// The release name when there is one, otherwise "English 3".
  static String _name(sub.SubtitleTrack t, List<sub.SubtitleTrack> list) => subtitleTrackName(t, list);
}

/// How captions look, on the title's artwork: the same settings, with the same steps and
/// colours, as Settings > Subtitles (they're one set of settings, so a change here shows there).
/// The player used to offer S / M / L / XL and three colours of its own, which fought with a
/// size or colour picked in Settings.
class _SubtitleStyle extends StatelessWidget {
  const _SubtitleStyle({this.art, this.tv = false, this.offset = 0, this.onSync, this.autoSync = false, this.autoSyncNote, this.onAutoSync});
  final String? art;

  /// A TV's Style column: no preview (the subtitles themselves show through the menu, and
  /// change as the settings do), and Sync first, then Sync automatically.
  final bool tv;
  final double offset;
  final VoidCallback? onSync;
  final bool autoSync;
  final String? autoSyncNote;
  final ValueChanged<bool>? onAutoSync;

  static const _label = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: MenuInk.dim);

  static String _tenths(int v) => (v / 10).toStringAsFixed(v % 10 == 0 ? 0 : 1);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      AppSettings.subtitleSize,
      AppSettings.subtitleColor,
      AppSettings.subtitleBackground,
      AppSettings.subtitleBold,
      AppSettings.subtitleItalic,
      AppSettings.subtitleOutline,
      AppSettings.subtitleTop,
      AppSettings.subtitleLift,
    ]),
    builder: (context, _) {
      final size = AppSettings.subtitleSize.value;
      final color = AppSettings.subtitleColor.value;
      final back = AppSettings.subtitleBackground.value;
      final bold = AppSettings.subtitleBold.value;
      final italic = AppSettings.subtitleItalic.value;
      final outline = AppSettings.subtitleOutline.value;
      final lift = AppSettings.subtitleLift.value;
      // a box strength from the old Soft preset (40) lights the nearest of today's steps
      final box = captionBoxLevels.reduce((a, b) => (a - back).abs() <= (b - back).abs() ? a : b);
      final preview = Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 92,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (art != null)
                      CachedNetworkImage(imageUrl: art!, fit: BoxFit.cover, memCacheWidth: 520, fadeInDuration: const Duration(milliseconds: 220))
                    else
                      const ColoredBox(color: Color(0xFF14151D)),
                    const ColoredBox(color: Color(0x40000000)),
                    Align(
                      alignment: const Alignment(0, .72),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: MenuInk.ease,
                        padding: EdgeInsets.symmetric(horizontal: size * .26, vertical: size * .05),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: back / 100), borderRadius: BorderRadius.circular(size * .14)),
                        child: Text(
                          'Subtitle preview',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: size * .52,
                            height: 1.25,
                            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                            color: Color(color),
                            shadows: back == 0 ? const [Shadow(blurRadius: 3, color: Colors.black), Shadow(offset: Offset(1, 1), blurRadius: 2, color: Colors.black)] : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
      final controls = <Widget>[
          MenuStepper(
            title: 'Text size',
            label: '${size}px',
            changed: size != AppSettings.subtitleSize.fallback,
            onMinus: () => size > captionSizeMin ? AppSettings.subtitleSize.set(size - captionSizeStep) : null,
            onPlus: () => size < captionSizeMax ? AppSettings.subtitleSize.set(size + captionSizeStep) : null,
            onReset: () => AppSettings.subtitleSize.set(AppSettings.subtitleSize.fallback),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 6, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Colour', style: _label),
                const SizedBox(height: 8),
                Wrap(
                  runSpacing: 8,
                  children: [
                    for (final c in captionColors) _Swatch(color: Color(c), selected: color == c, onTap: () => AppSettings.subtitleColor.set(c)),
                  ],
                ),
              ],
            ),
          ),
          MenuToggle(title: 'Bold', value: bold, onChanged: AppSettings.subtitleBold.set),
          MenuToggle(title: 'Italic', value: italic, onChanged: AppSettings.subtitleItalic.set),
          MenuChoice<int>(
            title: 'Box',
            detail: 'Behind the text',
            value: box,
            options: [for (final v in captionBoxLevels) (v, v == 0 ? 'None' : '$v%')],
            onChanged: AppSettings.subtitleBackground.set,
          ),
          // the outline only shows without a box, as in Settings
          if (back == 0)
            MenuStepper(
              title: 'Outline',
              label: outline == 0 ? 'None' : _tenths(outline),
              changed: outline != AppSettings.subtitleOutline.fallback,
              onMinus: () => outline > 0 ? AppSettings.subtitleOutline.set(outline - 5) : null,
              onPlus: () => outline < 80 ? AppSettings.subtitleOutline.set(outline + 5) : null,
              onReset: () => AppSettings.subtitleOutline.set(AppSettings.subtitleOutline.fallback),
            ),
          MenuChoice<bool>(
            title: 'Place at',
            value: AppSettings.subtitleTop.value,
            options: const [(false, 'Bottom'), (true, 'Top')],
            onChanged: AppSettings.subtitleTop.set,
          ),
          MenuStepper(
            title: 'From the edge',
            label: lift == 0 ? 'Edge' : '$lift%',
            changed: lift != AppSettings.subtitleLift.fallback,
            onMinus: () => lift > 0 ? AppSettings.subtitleLift.set(lift - 1) : null,
            onPlus: () => lift < 45 ? AppSettings.subtitleLift.set(lift + 1) : null,
            onReset: () => AppSettings.subtitleLift.set(AppSettings.subtitleLift.fallback),
          ),
      ];
      if (tv) {
        return TvRail(
          title: 'Style',
          width: 300,
          children: [
            if (onSync != null)
              _Onward(
                title: 'Sync subtitles',
                detail: offset == 0 ? 'Line them up with the dialogue' : 'Offset ${offset > 0 ? '+' : ''}${offset}s',
                onTap: onSync!,
              ),
            if (onAutoSync case final onAutoSync?) MenuToggle(title: 'Sync automatically', detail: autoSyncNote, value: autoSync, onChanged: onAutoSync),
            ...controls,
          ],
        );
      }
      return MenuScroll(children: [preview, ...controls]);
    },
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.selected, required this.onTap});
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Pressable(
      onTap: onTap,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: MenuInk.ease,
        width: 30,
        height: 30,
        padding: EdgeInsets.all(selected ? 3.5 : 6),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: selected ? VyseColors.accent : Colors.white.withValues(alpha: hovered ? .3 : .12), width: 1.5),
        ),
        child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
      ),
    ),
  );
}

// ───────────────────────── More ─────────────────────────

/// The More tab: captioned groups of rows (picture, sleep, display, other players).
class MorePane extends StatelessWidget {
  const MorePane({super.key, required this.sections});
  final List<(String, List<Widget>)> sections;

  @override
  Widget build(BuildContext context) {
    var i = 0;
    final children = [
      for (final (caption, rows) in sections)
        if (rows.isNotEmpty) ...[
          MenuCaption(caption),
          for (final r in rows) Rise(index: i++, child: r),
        ],
    ];
    // (on a TV it is the last of Settings' columns)
    return TvMenuScope.isIn(context) ? TvRail(title: 'More', width: 400, children: children) : MenuScroll(children: children);
  }
}

/// A setting that is on or off.
class MenuToggle extends StatelessWidget {
  const MenuToggle({super.key, required this.title, this.detail, required this.value, required this.onChanged});
  final String title;
  final String? detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) =>
      MenuRow(title: title, detail: detail, value: value ? 'On' : 'Off', selected: value, start: false, onTap: () => onChanged(!value));
}

/// Title on the left, − value + on the right. Tapping the value resets it.
class MenuStepper extends StatelessWidget {
  const MenuStepper({super.key, required this.title, this.detail, required this.label, required this.onMinus, required this.onPlus, this.onReset, this.changed = false});
  final String title;
  final String? detail;
  final String label;
  final VoidCallback onMinus;
  final VoidCallback onPlus;
  final VoidCallback? onReset;
  final bool changed; // away from its default: lit

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(13, tight ? 6 : 8, 6, tight ? 6 : 8),
      child: Row(
        children: [
          Expanded(child: _MenuLabel(title: title, detail: detail)),
          _StepButton(icon: Icons.remove_rounded, onTap: onMinus),
          Pressable(
            onTap: onReset,
            builder: (context, hovered, _) => SizedBox(
              width: tight ? 76 : 86,
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 1,
                style: TextStyle(
                  fontSize: tight ? 12.5 : 13.5,
                  fontWeight: FontWeight.w700,
                  color: changed ? VyseColors.accent : (hovered ? MenuInk.title : MenuInk.body),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          _StepButton(icon: Icons.add_rounded, onTap: onPlus),
        ],
      ),
    );
  }
}

/// A titled row of choices.
class MenuChoice<T> extends StatelessWidget {
  const MenuChoice({super.key, required this.title, this.detail, required this.value, required this.options, required this.onChanged});
  final String title;
  final String? detail;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(13, tight ? 6 : 8, 8, tight ? 8 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _MenuLabel(title: title, detail: detail),
          const SizedBox(height: 8),
          MenuSegments<T>(value: value, height: tight ? 32 : 34, fontSize: 12, options: options, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel({required this.title, this.detail});
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: tight ? 14 : 14.5, height: 1.28, fontWeight: FontWeight.w600, letterSpacing: -.15, color: MenuInk.body),
        ),
        if (detail != null && detail!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(detail!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: tight ? 11.5 : 12, height: 1.3, color: MenuInk.dim)),
          ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 34,
      height: 34,
      decoration: BoxDecoration(shape: BoxShape.circle, color: pressed ? const Color(0x30FFFFFF) : (hovered ? const Color(0x22FFFFFF) : const Color(0x12FFFFFF))),
      child: Icon(icon, size: 18, color: hovered ? Colors.white : MenuInk.body),
    ),
  );
}

// ───────────────────────── Defaults (anime) ─────────────────────────

String subtitleReleaseOf(String release, String language) {
  final r = release.trim().replaceAll(RegExp(r'\.(srt|vtt|ass|ssa|sub)$', caseSensitive: false), '').trim();
  return r.toLowerCase() == language.toLowerCase() ? '' : r;
}

String subtitleTrackRelease(sub.SubtitleTrack t) => subtitleReleaseOf(t.release, t.language);

/// The release name when there is one, otherwise "English 3".
String subtitleTrackName(sub.SubtitleTrack t, List<sub.SubtitleTrack> list) {
  final r = subtitleTrackRelease(t);
  return r.isNotEmpty ? r : '${t.language} ${list.indexOf(t) + 1}';
}

int subtitleTrackDupIndex(List<sub.SubtitleTrack> list, int index) {
  final t = list[index];
  final rel = subtitleTrackRelease(t).toLowerCase();
  var count = 0;
  for (var i = 0; i < index; i++) {
    final other = list[i];
    if (other.provider == t.provider && subtitleTrackRelease(other).toLowerCase() == rel) count++;
  }
  return count;
}

/// Persistent key for a subtitle track: `provider|release` (with `|#N` on duplicate releases).
String subtitleTrackPrefKey(List<sub.SubtitleTrack> list, int index) {
  final t = list[index];
  final rel = subtitleTrackRelease(t);
  final dup = subtitleTrackDupIndex(list, index);
  return dup == 0 ? '${t.provider}|$rel' : '${t.provider}|$rel|#$dup';
}

({String provider, String? release, int dupIndex}) parseSubtitlePref(String pref) {
  final sep = pref.indexOf('|');
  if (sep < 0) return (provider: pref, release: null, dupIndex: 0);
  final provider = pref.substring(0, sep);
  var rest = pref.substring(sep + 1);
  var dupIndex = 0;
  final m = RegExp(r'\|\#(\d+)$').firstMatch(rest);
  if (m != null) {
    dupIndex = int.parse(m.group(1)!);
    rest = rest.substring(0, m.start);
  }
  return (provider: provider, release: rest, dupIndex: dupIndex);
}

String subtitlePrefLabel(String pref) {
  if (pref.isEmpty) return '';
  final p = parseSubtitlePref(pref);
  if (p.release == null || p.release!.isEmpty) return p.provider;
  return '${p.release} (${p.provider})';
}

/// Match rank for [pref] (lower is better; 99 means no match).
int subtitlePreferenceRank(sub.SubtitleTrack t, String pref, {int dupIndex = 0}) {
  if (pref.isEmpty) return 99;
  final p = parseSubtitlePref(pref);
  final sibling = p.provider.endsWith(' Dub') ? p.provider.substring(0, p.provider.length - 4) : '${p.provider} Dub';
  final exactProv = t.provider == p.provider;
  if (!exactProv && t.provider != sibling) return 99;

  if (p.release == null) {
    if (exactProv) return t.translated ? 1 : 0;
    return t.translated ? 3 : 2;
  }

  final wantRel = p.release!.toLowerCase();
  final trRel = subtitleTrackRelease(t).toLowerCase();
  final exactRel = trRel == wantRel;
  final wantPrefix = wantRel.contains(' · ') ? wantRel.split(' · ').first : null;
  final trPrefix = trRel.contains(' · ') ? trRel.split(' · ').first : null;
  final prefixRel = !exactRel && wantPrefix != null && trPrefix == wantPrefix;

  if (exactProv) {
    if (exactRel) {
      if (!t.translated && dupIndex == p.dupIndex) return 0;
      if (!t.translated) return 1;
      return dupIndex == p.dupIndex ? 2 : 3;
    }
    if (prefixRel && !t.translated) return 4;
    return t.translated ? 9 : 8;
  }

  if (exactRel) {
    if (!t.translated && dupIndex == p.dupIndex) return 5;
    if (!t.translated) return 6;
  }
  if (prefixRel && !t.translated) return 7;
  return t.translated ? 11 : 10;
}

({sub.SubtitleTrack track, int rank})? bestSubtitleForPref(List<sub.SubtitleTrack> tracks, String pref) {
  if (pref.isEmpty) return null;
  sub.SubtitleTrack? best;
  var bestRank = 99;
  for (var i = 0; i < tracks.length; i++) {
    final r = subtitlePreferenceRank(tracks[i], pref, dupIndex: subtitleTrackDupIndex(tracks, i));
    if (r < bestRank) {
      bestRank = r;
      best = tracks[i];
    }
  }
  return best == null ? null : (track: best, rank: bestRank);
}

/// Orders anime servers into a pinned preferred server, matching-audio primary servers,
/// and original-audio fallbacks.
({AnimeServer? pinned, List<AnimeServer> primary, List<AnimeServer> fallback}) animeServerOrder(
  List<AnimeServer> all, {
  required String preferredServer,
  required String audioLang,
}) {
  final raw = audioLang.trim();
  final want = raw.toLowerCase() == 'japanese' ? '' : raw;
  final dub = want.isNotEmpty && all.any((s) => s.audio == want);
  final pinned = preferredServer.isNotEmpty ? all.where((s) => s.name == preferredServer).firstOrNull : null;
  final rest = [for (final s in all) if (s != pinned) s];
  final primary = [for (final s in rest) if (dub ? s.audio == want : s.audio == null) s];
  final fallback = dub ? [for (final s in rest) if (s.audio == null) s] : const <AnimeServer>[];
  return (pinned: pinned, primary: primary, fallback: fallback);
}

List<String> audioLangCodes(String audioPref) {
  final want = audioPref.trim().isEmpty ? 'Japanese' : audioPref.trim();
  final lower = want.toLowerCase();
  final code = sub.exactLanguage(want);
  return {
    ?code,
    if (code == 'ja' || lower == 'japanese') ...const ['ja', 'jpn', 'jp', 'japanese'],
    if (code == 'en' || lower == 'english') ...const ['en', 'eng', 'english'],
    if (code == 'hi' || lower == 'hindi') ...const ['hi', 'hin', 'hindi'],
    lower,
  }.toList();
}

bool matchesAudioLanguage(String? trackLang, String? trackTitle, String audioPref) {
  final wantName = audioPref.trim().isEmpty ? 'Japanese' : audioPref.trim();
  final wantCode = sub.exactLanguage(wantName)?.split('-').first;
  if (trackLang != null && trackLang.isNotEmpty && trackLang != 'und') {
    final trackCode = sub.exactLanguage(trackLang)?.split('-').first;
    if (wantCode != null && trackCode != null && trackCode == wantCode) return true;
    if (sub.languageName(trackLang).toLowerCase() == wantName.toLowerCase()) return true;
  }
  if (trackTitle != null && trackTitle.isNotEmpty) {
    final t = trackTitle.toLowerCase();
    if (t.contains(wantName.toLowerCase())) return true;
    if (wantCode == 'ja' && (t.contains('jpn') || t.contains('jap'))) return true;
    if (wantCode == 'en' && RegExp(r'\b(eng|dub)\b').hasMatch(t)) return true;
  }
  return false;
}

/// The sub/dub counterpart for [serverName] in [targetAudio] ('' = Japanese), if one exists.
String? siblingServerForAudio(List<AnimeServer> all, String serverName, String targetAudio) {
  if (serverName.isEmpty) return null;
  final current = all.where((s) => s.name == serverName).firstOrNull;
  if (current == null) return null;
  final want = targetAudio.isEmpty ? null : targetAudio;
  if (current.audio == want) return current.name;
  final base = serverName.endsWith(' Dub') ? serverName.substring(0, serverName.length - 4) : serverName;
  final siblingName = want == null ? base : '$base Dub';
  return all.where((s) => s.name == siblingName && s.audio == want).firstOrNull?.name;
}

enum _DefaultsSectionKey { server, audio, subtitles, sound }

class DefaultsPane extends StatefulWidget {
  const DefaultsPane({
    super.key,
    required this.servers,
    required this.serverSetting,
    required this.audioSetting,
    required this.subtitleSetting,
    this.isAnime = true,
    this.currentServerId,
    this.savedServerLabel,
    this.serversLoading = false,
    this.audioLanguages = const [],
    this.audioTracks = const [],
    this.soundControls = const [],
    this.showAutoNext = false,
    this.showAutoPip = false,
    this.showContentWarning = false,
    this.subtitleTracks = const [],
    this.activeSubtitleId,
    this.subtitlesLoading = false,
    this.onServerChanged,
    this.onAudioChanged,
    this.onAudioTrackSelected,
    this.onSubtitleChanged,
    this.onSubtitlesOff,
  });
  final List<({String id, String name, String? audio, String? note})> servers;
  final Setting<String> serverSetting;
  final Setting<String> audioSetting;
  final Setting<String> subtitleSetting;
  final bool isAnime;
  final String? currentServerId;
  final String? savedServerLabel;
  final bool serversLoading;
  final List<String> audioLanguages;
  final List<({String id, String title, String detail, String? language, bool current})> audioTracks;
  final List<Widget> soundControls;
  final bool showAutoNext;
  final bool showAutoPip;
  final bool showContentWarning;
  final List<sub.SubtitleTrack> subtitleTracks;
  final String? activeSubtitleId;
  final bool subtitlesLoading;
  final ValueChanged<String>? onServerChanged;
  final ValueChanged<String>? onAudioChanged;
  final ValueChanged<String>? onAudioTrackSelected;
  final ValueChanged<sub.SubtitleTrack?>? onSubtitleChanged;
  final VoidCallback? onSubtitlesOff;

  @override
  State<DefaultsPane> createState() => _DefaultsPaneState();
}

class _DefaultsPaneState extends State<DefaultsPane> {
  _DefaultsSectionKey? _open;

  void _toggle(_DefaultsSectionKey key) => setState(() => _open = _open == key ? null : key);

  Widget _savedSubtitleRow(String subPref) {
    final parsed = parseSubtitlePref(subPref);
    final hasTrack = parsed.release != null;
    final title = !hasTrack
        ? parsed.provider
        : (parsed.release!.isNotEmpty ? parsed.release! : AppSettings.subtitleLanguage.value);
    return MenuRow(
      title: title,
      titleLines: 2,
      detail: hasTrack
          ? (widget.subtitlesLoading ? 'Saved default · loading…' : 'Saved default · not in this episode')
          : 'Saved provider default',
      tags: [if (hasTrack && parsed.provider.isNotEmpty) MenuTag('From ${parsed.provider}')],
      selected: true,
      onTap: () {},
    );
  }

  Widget _subtitleTrackRow(sub.SubtitleTrack t, List<sub.SubtitleTrack> list, String prefKey, bool selected) => MenuRow(
    title: subtitleTrackName(t, list),
    titleLines: 2,
    selected: selected,
    tags: [
      if (t.id == widget.activeSubtitleId) const MenuTag('Active', strong: true),
      if (t.provider == 'Built in') const MenuTag('Built in', strong: true),
      if (t.provider.isNotEmpty && t.provider != 'Built in') MenuTag('From ${t.provider}'),
      if (t.translated) const MenuTag('Auto-translated'),
      if (t.hearingImpaired) const MenuTag('SDH'),
      if (_SubtitlesPaneState._extra(t))
        const MenuTag('Maybe not this film')
      else if (_SubtitlesPaneState._cam(t))
        const MenuTag('Cam copy timing'),
      MenuTag(t.format.toUpperCase()),
    ],
    onTap: () {
      widget.subtitleSetting.set(prefKey);
      AppSettings.autoSubtitles.set(true);
      widget.onSubtitleChanged?.call(t);
    },
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.serverSetting,
        widget.audioSetting,
        widget.subtitleSetting,
        AppSettings.autoSubtitles,
        AppSettings.subtitleLanguage,
        AppSettings.audioDelayMs,
        AppSettings.audioChannels,
        AppSettings.volumeLevelling,
        AppSettings.audioPassthrough,
        AppSettings.autoNext,
        AppSettings.autoNextSeconds,
        AppSettings.autoPip,
        AppSettings.contentWarning,
      ]),
      builder: (context, _) {
        final preferred = widget.serverSetting.value;
        final audioLang = widget.audioSetting.value;
        final subPref = widget.subtitleSetting.value;
        final autoSubs = AppSettings.autoSubtitles.value;

        final extraLanguages = <String>{
          for (final s in widget.servers) if (s.audio != null) s.audio!,
          ...widget.audioLanguages,
        };
        final orderedTracks = [
          ...widget.subtitleTracks.where((t) => !_SubtitlesPaneState._cam(t) && !_SubtitlesPaneState._extra(t)),
          ...widget.subtitleTracks.where((t) => _SubtitlesPaneState._cam(t) && !_SubtitlesPaneState._extra(t)),
          ...widget.subtitleTracks.where(_SubtitlesPaneState._extra),
        ];
        final prefKeys = [
          for (var idx = 0; idx < orderedTracks.length; idx++) subtitleTrackPrefKey(orderedTracks, idx),
        ];
        final hasExactMatch = autoSubs && subPref.isNotEmpty && prefKeys.any((k) => k.toLowerCase() == subPref.toLowerCase());

        final defaultAudioLabel = widget.isAnime ? 'Japanese' : 'Original';
        final defaultAudioDetail = widget.isAnime ? 'Original audio (sub)' : 'Stream default audio';
        final isDefaultAudio = audioLang.isEmpty || (widget.isAnime && audioLang.toLowerCase() == 'japanese');

        final serverSummary = preferred.isEmpty
            ? 'Auto'
            : (widget.servers.where((s) => s.id == preferred).firstOrNull?.name ?? widget.savedServerLabel ?? preferred);
        final audioSummary = isDefaultAudio ? defaultAudioLabel : audioLang;
        final subtitleSummary = !autoSubs ? 'Off' : (subPref.isEmpty ? 'Auto' : subtitlePrefLabel(subPref));
        final delayMs = AppSettings.audioDelayMs.value;
        final soundSummary = [
          if (delayMs != 0) '${delayMs > 0 ? '+' : ''}${delayMs}ms',
          switch (AppSettings.audioChannels.value) { 'stereo' => 'Stereo', 'surround51' => '5.1', _ => 'Original' },
          if (AppSettings.volumeLevelling.value) 'Levelling',
          if (AppSettings.audioPassthrough.value) 'Passthrough',
        ].join(' · ');

        final autoNextOn = AppSettings.autoNext.value;
        final autoNextSec = AppSettings.autoNextSeconds.value.clamp(3, 60);
        final autoPip = AppSettings.autoPip.value;
        final contentWarningOn = AppSettings.contentWarning.value;
        final headerCount = (widget.soundControls.isNotEmpty ? 4 : 3) +
            (widget.showAutoNext ? 1 : 0) +
            (widget.showAutoPip ? 1 : 0) +
            (widget.showContentWarning ? 1 : 0);

        return LayoutBuilder(
          builder: (context, box) {
            final tv = TvMenuScope.isIn(context);
            final tight = tightMenus(context);
            final maxBodyHeight = box.hasBoundedHeight
                ? (box.maxHeight - headerCount * (tight ? 56.0 : 62.0) - 24).clamp(100.0, 260.0)
                : (tv ? 300.0 : 220.0);
            final cards = <Widget>[
              Rise(
                index: 0,
                child: _DefaultsDropdown(
                    icon: Icons.dns_rounded,
                    title: widget.isAnime ? 'Preferred Server' : 'Preferred Source',
                    value: serverSummary,
                    accentValue: preferred.isNotEmpty,
                    expanded: _open == _DefaultsSectionKey.server,
                    maxBodyHeight: maxBodyHeight,
                    onToggle: () => _toggle(_DefaultsSectionKey.server),
                    children: [
                      MenuRow(
                        title: 'Auto',
                        detail: 'Use the default order',
                        selected: preferred.isEmpty,
                        onTap: () {
                          widget.serverSetting.set('');
                          widget.onServerChanged?.call('');
                        },
                      ),
                      if (preferred.isNotEmpty && !widget.servers.any((s) => s.id == preferred))
                        MenuRow(
                          title: widget.savedServerLabel ?? preferred,
                          detail: widget.serversLoading ? 'Saved default · checking…' : 'Saved default · not available on this episode',
                          selected: true,
                          onTap: () {},
                        ),
                      for (final s in widget.servers)
                        MenuRow(
                          title: s.name,
                          detail: s.note ?? '',
                          selected: preferred == s.id,
                          live: preferred == s.id && s.id == widget.currentServerId,
                          tags: [if (s.id == widget.currentServerId) const MenuTag('Playing', strong: true)],
                          onTap: () {
                            widget.serverSetting.set(s.id);
                            widget.onServerChanged?.call(s.id);
                          },
                        ),
                      if (widget.serversLoading)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(14, 6, 14, 8),
                          child: Text(
                            'Checking available servers…',
                            style: TextStyle(fontSize: 12, color: MenuInk.dim),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Rise(
                  index: 1,
                  child: _DefaultsDropdown(
                    icon: Icons.record_voice_over_rounded,
                    title: 'Audio',
                    value: audioSummary,
                    accentValue: widget.isAnime || !isDefaultAudio,
                    expanded: _open == _DefaultsSectionKey.audio,
                    maxBodyHeight: maxBodyHeight,
                    onToggle: () => _toggle(_DefaultsSectionKey.audio),
                    children: [
                      const MenuCaption('DEFAULT LANGUAGE'),
                      MenuRow(
                        title: defaultAudioLabel,
                        detail: defaultAudioDetail,
                        selected: isDefaultAudio,
                        onTap: () {
                          widget.audioSetting.set('');
                          widget.onAudioChanged?.call(defaultAudioLabel);
                        },
                      ),
                      if (!isDefaultAudio && !extraLanguages.any((l) => l.toLowerCase() == audioLang.toLowerCase()))
                        MenuRow(
                          title: audioLang,
                          detail: widget.serversLoading ? 'Saved default · checking…' : 'Saved default · not available on this episode',
                          selected: true,
                          onTap: () {},
                        ),
                      for (final lang in extraLanguages)
                        if (lang.toLowerCase() != defaultAudioLabel.toLowerCase())
                          MenuRow(
                            title: lang,
                            detail: widget.isAnime ? '$lang dub' : 'Prefer $lang audio',
                            selected: audioLang.toLowerCase() == lang.toLowerCase(),
                            onTap: () {
                              widget.audioSetting.set(lang);
                              widget.onAudioChanged?.call(lang);
                            },
                          ),
                      if (widget.audioTracks.isNotEmpty) ...[
                        const MenuCaption('CURRENT STREAM TRACKS'),
                        for (final t in widget.audioTracks)
                          MenuRow(
                            title: t.title,
                            detail: t.detail,
                            selected: t.current,
                            live: true,
                            onTap: () => widget.onAudioTrackSelected?.call(t.id),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Rise(
                  index: 2,
                  child: _DefaultsDropdown(
                    icon: Icons.subtitles_rounded,
                    title: 'Subtitle Source',
                    value: subtitleSummary,
                    accentValue: !autoSubs || subPref.isNotEmpty,
                    expanded: _open == _DefaultsSectionKey.subtitles,
                    maxBodyHeight: maxBodyHeight,
                    onToggle: () => _toggle(_DefaultsSectionKey.subtitles),
                    children: [
                      MenuRow(
                        title: 'Auto',
                        detail: 'Best available subtitles',
                        selected: autoSubs && subPref.isEmpty,
                        onTap: () {
                          AppSettings.autoSubtitles.set(true);
                          widget.subtitleSetting.set('');
                          widget.onSubtitleChanged?.call(null);
                        },
                      ),
                      MenuRow(
                        title: 'Off',
                        detail: 'Keep subtitles off by default',
                        selected: !autoSubs,
                        onTap: () {
                          AppSettings.autoSubtitles.set(false);
                          widget.subtitleSetting.set('');
                          widget.onSubtitlesOff?.call();
                        },
                      ),
                      if (autoSubs && subPref.isNotEmpty && !hasExactMatch) _savedSubtitleRow(subPref),
                      if (orderedTracks.isEmpty && widget.subtitlesLoading)
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
                        )
                      else if (orderedTracks.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                          child: Text(
                            'No ${AppSettings.subtitleLanguage.value} subtitles found for this one',
                            style: const TextStyle(fontSize: 12.5, color: MenuInk.dim),
                          ),
                        )
                      else
                        for (var idx = 0; idx < orderedTracks.length; idx++)
                          _subtitleTrackRow(
                            orderedTracks[idx],
                            orderedTracks,
                            prefKeys[idx],
                            autoSubs && subPref.toLowerCase() == prefKeys[idx].toLowerCase(),
                          ),
                    ],
                  ),
                ),
                if (widget.soundControls.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Rise(
                    index: 3,
                    child: _DefaultsDropdown(
                      icon: Icons.tune_rounded,
                      title: 'Sound',
                      value: soundSummary,
                      accentValue: delayMs != 0 || AppSettings.audioChannels.value != 'original' || AppSettings.volumeLevelling.value || AppSettings.audioPassthrough.value,
                      expanded: _open == _DefaultsSectionKey.sound,
                      maxBodyHeight: maxBodyHeight,
                      onToggle: () => _toggle(_DefaultsSectionKey.sound),
                      children: widget.soundControls,
                    ),
                  ),
                ],
                if (widget.showAutoNext) ...[
                  const SizedBox(height: 6),
                  Rise(
                    index: widget.soundControls.isNotEmpty ? 4 : 3,
                    child: _DefaultsAutoNextCard(
                      enabled: autoNextOn,
                      seconds: autoNextSec,
                      onToggle: AppSettings.autoNext.set,
                      onStep: (delta) => AppSettings.autoNextSeconds.set((AppSettings.autoNextSeconds.value + delta).clamp(5, 60)),
                    ),
                  ),
                ],
                if (widget.showAutoPip) ...[
                  const SizedBox(height: 6),
                  Rise(
                    index: (widget.soundControls.isNotEmpty ? 4 : 3) + (widget.showAutoNext ? 1 : 0),
                    child: _DefaultsToggleCard(
                      icon: Icons.picture_in_picture_alt_rounded,
                      title: 'Auto PiP',
                      detail: 'Keep watching in a small window when you leave',
                      value: autoPip,
                      onChanged: AppSettings.autoPip.set,
                    ),
                  ),
                ],
                if (widget.showContentWarning) ...[
                  const SizedBox(height: 6),
                  Rise(
                    index: (widget.soundControls.isNotEmpty ? 4 : 3) +
                        (widget.showAutoNext ? 1 : 0) +
                        (widget.showAutoPip ? 1 : 0),
                    child: _DefaultsToggleCard(
                      icon: Icons.warning_amber_rounded,
                      title: 'Content warning',
                      detail: 'Show advisory when playback starts',
                      value: contentWarningOn,
                      onChanged: AppSettings.contentWarning.set,
                    ),
                  ),
                ],
            ];
            if (tv) {
              return TvRail(
                title: widget.isAnime ? 'Anime Defaults' : 'Playback Defaults',
                width: 470,
                children: cards,
              );
            }
            return MenuScroll(padding: const EdgeInsets.fromLTRB(10, 8, 10, 12), children: cards);
          },
        );
      },
    );
  }
}

class _DefaultsDropdown extends StatefulWidget {
  const _DefaultsDropdown({
    required this.icon,
    required this.title,
    required this.value,
    required this.expanded,
    required this.maxBodyHeight,
    required this.onToggle,
    required this.children,
    this.accentValue = false,
  });
  final IconData icon;
  final String title;
  final String value;
  final bool expanded;
  final double maxBodyHeight;
  final bool accentValue;
  final VoidCallback onToggle;
  final List<Widget> children;

  @override
  State<_DefaultsDropdown> createState() => _DefaultsDropdownState();
}

class _DefaultsDropdownState extends State<_DefaultsDropdown> with SingleTickerProviderStateMixin {
  late final _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 200),
    value: widget.expanded ? 1 : 0,
  );
  late final _curve = CurvedAnimation(
    parent: _ctrl,
    curve: MenuInk.ease,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(_DefaultsDropdown old) {
    super.didUpdateWidget(old);
    if (old.expanded != widget.expanded) {
      if (widget.expanded) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    final expanded = widget.expanded;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: MenuInk.ease,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: expanded ? .06 : .04),
        border: Border.all(
          color: expanded ? VyseColors.accent.withValues(alpha: .35) : MenuInk.hair,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Pressable(
            onTap: widget.onToggle,
            builder: (context, hovered, pressed) => AnimatedScale(
              scale: pressed ? .99 : 1,
              duration: const Duration(milliseconds: 110),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: MenuInk.ease,
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: tight ? 10 : 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  color: hovered && !expanded ? MenuInk.hover : Colors.transparent,
                ),
                child: Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: MenuInk.ease,
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        color: expanded
                            ? VyseColors.accent.withValues(alpha: .18)
                            : Colors.white.withValues(alpha: hovered ? .12 : .07),
                      ),
                      child: Icon(
                        widget.icon,
                        size: 16.5,
                        color: expanded ? VyseColors.accent : MenuInk.body,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: tight ? 13.5 : 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.15,
                          color: expanded || hovered ? Colors.white : MenuInk.title,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: tight ? 135 : 190),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: MenuInk.ease,
                        switchOutCurve: Curves.easeOut,
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween(begin: const Offset(0, .18), end: Offset.zero).animate(anim),
                            child: child,
                          ),
                        ),
                        child: Container(
                          key: ValueKey('${widget.value}|${widget.accentValue}'),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(7),
                            color: widget.accentValue
                                ? VyseColors.accent.withValues(alpha: .15)
                                : const Color(0x14FFFFFF),
                          ),
                          child: Text(
                            widget.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: tight ? 11.5 : 12,
                              fontWeight: FontWeight.w700,
                              color: widget.accentValue ? VyseColors.accent : MenuInk.dim,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnimatedRotation(
                      turns: expanded ? .5 : 0,
                      duration: const Duration(milliseconds: 240),
                      curve: MenuInk.ease,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: expanded ? VyseColors.accent : MenuInk.dim,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _curve,
            builder: (context, child) {
              if (_ctrl.isDismissed) return const SizedBox.shrink();
              final v = _curve.value.clamp(0.0, 1.0);
              return ExcludeFocus(
                excluding: !expanded,
                child: IgnorePointer(
                  ignoring: !expanded,
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: v,
                      child: Opacity(
                        opacity: const Interval(.15, 1).transform(v),
                        child: child,
                      ),
                    ),
                  ),
                ),
              );
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 10), color: MenuInk.hair),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: widget.maxBodyHeight),
                  child: MenuScroll(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 14),
                    children: widget.children,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DefaultsAutoNextCard extends StatelessWidget {
  const _DefaultsAutoNextCard({
    required this.enabled,
    required this.seconds,
    required this.onToggle,
    required this.onStep,
  });
  final bool enabled;
  final int seconds;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onStep;

  Widget _stepBtn(IconData icon, String tip, VoidCallback? onTap) => Pressable(
    tooltip: tip,
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .92 : 1,
      duration: const Duration(milliseconds: 100),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: onTap == null
              ? Colors.white.withValues(alpha: .03)
              : Colors.white.withValues(alpha: hovered ? .16 : .09),
        ),
        child: Icon(
          icon,
          size: 16,
          color: onTap == null ? MenuInk.faint : (hovered ? Colors.white : MenuInk.body),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: tight ? 10 : 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: .04),
        border: Border.all(color: MenuInk.hair),
      ),
      child: Row(
        children: [
          Pressable(
            tooltip: enabled ? 'Turn off Auto next' : 'Turn on Auto next',
            onTap: () => onToggle(!enabled),
            builder: (context, hovered, _) => Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                color: enabled
                    ? VyseColors.accent.withValues(alpha: .18)
                    : Colors.white.withValues(alpha: hovered ? .12 : .07),
              ),
              child: Icon(
                Icons.skip_next_rounded,
                size: 17,
                color: enabled ? VyseColors.accent : MenuInk.body,
              ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Pressable(
              onTap: () => onToggle(!enabled),
              builder: (context, hovered, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Auto next',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: tight ? 13.5 : 14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.15,
                      color: hovered ? Colors.white : MenuInk.title,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    enabled ? 'Countdown before playing next episode' : 'Off',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: MenuInk.dim),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (!enabled)
            Pressable(
              onTap: () => onToggle(true),
              builder: (context, hovered, _) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  color: Colors.white.withValues(alpha: hovered ? .14 : .08),
                ),
                child: Text(
                  'Off',
                  style: TextStyle(fontSize: tight ? 11.5 : 12, fontWeight: FontWeight.w700, color: MenuInk.dim),
                ),
              ),
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _stepBtn(Icons.remove_rounded, 'Decrease countdown', seconds > 5 ? () => onStep(-5) : null),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: Text(
                    '${seconds}s',
                    style: TextStyle(
                      fontSize: tight ? 12 : 12.5,
                      fontWeight: FontWeight.w700,
                      color: VyseColors.accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                _stepBtn(Icons.add_rounded, 'Increase countdown', seconds < 60 ? () => onStep(5) : null),
              ],
            ),
        ],
      ),
    );
  }
}

class _DefaultsToggleCard extends StatelessWidget {
  const _DefaultsToggleCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.value,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final String detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final tight = tightMenus(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: MenuInk.ease,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: .04),
        border: Border.all(color: MenuInk.hair),
      ),
      child: Pressable(
        onTap: () => onChanged(!value),
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .99 : 1,
          duration: const Duration(milliseconds: 110),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: MenuInk.ease,
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: tight ? 10 : 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              color: hovered ? MenuInk.hover : Colors.transparent,
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: MenuInk.ease,
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    color: value
                        ? VyseColors.accent.withValues(alpha: .18)
                        : Colors.white.withValues(alpha: hovered ? .12 : .07),
                  ),
                  child: Icon(
                    icon,
                    size: 16.5,
                    color: value ? VyseColors.accent : MenuInk.body,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: tight ? 13.5 : 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.15,
                          color: hovered ? Colors.white : MenuInk.title,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: MenuInk.dim),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    color: value
                        ? VyseColors.accent.withValues(alpha: .15)
                        : const Color(0x14FFFFFF),
                  ),
                  child: Text(
                    value ? 'On' : 'Off',
                    style: TextStyle(
                      fontSize: tight ? 11.5 : 12,
                      fontWeight: FontWeight.w700,
                      color: value ? VyseColors.accent : MenuInk.dim,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PipActiveOverlay extends StatelessWidget {
  const PipActiveOverlay({super.key, required this.onExit});
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFF0A0B10),
    child: Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: Colors.white.withValues(alpha: .06),
          border: Border.all(color: Colors.white.withValues(alpha: .12)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.picture_in_picture_alt_rounded, size: 32, color: Colors.white70),
            const SizedBox(height: 10),
            const Text(
              'Playing in Picture-in-Picture',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
            ),
            const SizedBox(height: 14),
            Pressable(
              tooltip: 'Return to player (I)',
              onTap: onExit,
              builder: (context, hovered, pressed) => AnimatedScale(
                scale: pressed ? .96 : 1,
                duration: const Duration(milliseconds: 110),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: hovered ? VyseColors.accent : VyseColors.accent.withValues(alpha: .88),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.picture_in_picture_alt_rounded, size: 16, color: Colors.black),
                      SizedBox(width: 7),
                      Text(
                        'Return to player',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.black),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
