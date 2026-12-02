import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/theme.dart';
import '../../data/anime/anilist.dart' show AniList;
import '../../data/anime/anime_sources.dart' show AnimeTarget;
import '../../data/app_settings.dart';
import '../../data/party/peer_friends.dart';
import '../../widgets/common.dart' show PillButton, showToast;
import '../../widgets/section_chrome.dart' show NetImage;
import '../player/player_page.dart';

/// Mounted once above the app in `main.dart`: focuses the desktop window when a friend invites
/// you to watch together, asks Yes/No with the exact title & timestamp, and launches synced playback.
class WatchInviteOverlay extends StatefulWidget {
  const WatchInviteOverlay({super.key, required this.child});
  final Widget child;

  @override
  State<WatchInviteOverlay> createState() => _WatchInviteOverlayState();
}

class _WatchInviteOverlayState extends State<WatchInviteOverlay> {
  StreamSubscription<({String friendName, String text})>? _chatSub;
  String? _lastFocusedInviteId;
  bool _opening = false;

  PeerFriendsService get _svc => PeerFriendsService.instance;

  @override
  void initState() {
    super.initState();
    _svc.incomingInvite.addListener(_onInviteChanged);
    _chatSub = _svc.chatNotifications.listen((n) {
      if (!AppSettings.peerFriends.value) return;
      final ctx = rootNavigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      showToast(
        ctx,
        Text('${n.friendName}: ${n.text}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
        icon: Icons.lock_rounded,
      );
    });
  }

  @override
  void dispose() {
    _svc.incomingInvite.removeListener(_onInviteChanged);
    _chatSub?.cancel();
    super.dispose();
  }

  void _onInviteChanged() {
    if (!AppSettings.peerFriends.value) return;
    final invite = _svc.incomingInvite.value;
    if (invite != null && invite.id != _lastFocusedInviteId) {
      _lastFocusedInviteId = invite.id;
      unawaited(_bringAppToFront());
    }
  }

  Future<void> _bringAppToFront() async {
    if (kIsWeb) return;
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return;
    try {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.setAlwaysOnTop(true);
      await windowManager.focus();
      Future<void>.delayed(const Duration(milliseconds: 450), () {
        unawaited(windowManager.setAlwaysOnTop(false).catchError((Object _) {}));
      });
    } catch (_) {}
  }

  Future<void> _accept(PeerWatchInvite invite) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final session = await _svc.acceptIncomingInvite(invite);
      if (session == null || !mounted) return;

      AnimeTarget? animeTarget;
      if (invite.media.anime) {
        try {
          final full = await AniList.details(invite.media.id);
          animeTarget = AnimeTarget(full);
        } catch (_) {}
      }

      final ep = invite.episode != null
          ? PlayerEpisode(
              season: invite.season ?? (invite.media.anime ? 0 : 1),
              number: invite.episode!,
              name: invite.episodeName,
            )
          : null;

      final nav = rootNavigatorKey.currentState;
      if (nav == null) return;
      unawaited(nav.push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerPage(
            media: invite.media,
            episode: ep,
            anime: animeTarget,
          ),
        ),
      ));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _decline(PeerWatchInvite invite) async {
    await _svc.declineIncomingInvite(invite);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        ValueListenableBuilder<PeerWatchInvite?>(
          valueListenable: _svc.incomingInvite,
          builder: (context, invite, _) {
            if (invite == null) return const SizedBox.shrink();
            return Positioned.fill(
              child: Material(
                color: Colors.black.withValues(alpha: .62),
                child: Center(
                  child: Container(
                    margin: const EdgeInsets.all(20),
                    padding: const EdgeInsets.all(20),
                    constraints: const BoxConstraints(maxWidth: 440),
                    decoration: BoxDecoration(
                      color: VyseColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: VyseColors.accent.withValues(alpha: .45), width: 1.4),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .6),
                          blurRadius: 32,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: VyseColors.accent.withValues(alpha: .16),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: VyseColors.accent.withValues(alpha: .45)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.live_tv_rounded, size: 13, color: VyseColors.accent),
                                  const SizedBox(width: 5),
                                  Text(
                                    'WATCH TOGETHER INVITE',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.1,
                                      color: VyseColors.accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            const Icon(Icons.lock_rounded, size: 13, color: Color(0xFF4ADE80)),
                            const SizedBox(width: 4),
                            Text('Encrypted', style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 68,
                                height: 102,
                                child: NetImage(url: invite.media.poster(), fallback: Icons.movie_outlined),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${invite.fromName} asks to watch',
                                    style: TextStyle(fontSize: 13, color: VyseColors.textDim, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    invite.displayTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, height: 1.2),
                                  ),
                                  if (invite.episodeName != null && invite.episodeName!.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      invite.episodeName!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: VyseColors.bg.withValues(alpha: .8),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: VyseColors.ink.withValues(alpha: .1)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.schedule_rounded, size: 14, color: VyseColors.accent),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Starting at ${invite.formattedPosition}',
                                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: PillButton(
                                label: _opening ? 'Joining…' : 'Yes, watch together',
                                icon: Icons.play_arrow_rounded,
                                primary: true,
                                onTap: () => _accept(invite),
                              ),
                            ),
                            const SizedBox(width: 10),
                            PillButton(
                              label: 'No',
                              icon: Icons.close_rounded,
                              onTap: () => _decline(invite),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
