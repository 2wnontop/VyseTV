import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/party/peer_friends.dart';
import '../party/peer_friends_view.dart';

/// Right-edge hover Friends drawer inside the video player.
/// Hovering over the middle-right edge expands outward into a sleek Friends & Quick Chat panel
/// where you can press "Ask" to invite a friend to watch the exact title & timestamp together.
class FriendsEdgeDrawer extends StatefulWidget {
  const FriendsEdgeDrawer({
    super.key,
    required this.title,
    this.episodeCode,
    required this.position,
    required this.onAskFriend,
    required this.onSyncNow,
    required this.onLeaveSession,
    this.onOpenChanged,
    this.compact = false,
    this.touch = false,
    this.controlsVisible = false,
  });

  final String title;
  final String? episodeCode;
  final ValueNotifier<Duration> position;
  final Future<void> Function(PeerFriend friend) onAskFriend;
  final VoidCallback onSyncNow;
  final VoidCallback onLeaveSession;
  final ValueChanged<bool>? onOpenChanged;
  final bool compact;
  final bool touch;
  final bool controlsVisible;

  @override
  State<FriendsEdgeDrawer> createState() => _FriendsEdgeDrawerState();
}

class _FriendsEdgeDrawerState extends State<FriendsEdgeDrawer> {
  bool _open = false;
  bool _pinned = false;
  bool _hovered = false;
  String? _chatFriendId;
  Timer? _closeTimer;

  PeerFriendsService get _svc => PeerFriendsService.instance;

  @override
  void dispose() {
    _closeTimer?.cancel();
    if (_chatFriendId != null) _svc.setOpenChat(null);
    super.dispose();
  }

  void _setOpen(bool value) {
    if (_open == value) return;
    setState(() => _open = value);
    widget.onOpenChanged?.call(value);
    if (!value && _chatFriendId != null) {
      _svc.setOpenChat(null);
      _chatFriendId = null;
    }
  }

  void _onHoverEnter() {
    _hovered = true;
    _closeTimer?.cancel();
    _setOpen(true);
  }

  void _onHoverExit() {
    _hovered = false;
    if (_pinned || _chatFriendId != null) return;
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 340), () {
      if (mounted && !_hovered && !_pinned && _chatFriendId == null) {
        _setOpen(false);
      }
    });
  }

  static String _fmt(Duration d) {
    final total = d.inSeconds.clamp(0, 86400);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _svc.friends,
        _svc.activeSession,
        _svc.totalUnread,
      ]),
      builder: (context, _) {
        final accepted = [
          for (final f in _svc.friends.value)
            if (f.status == PeerFriendStatus.accepted) f,
        ]..sort((a, b) {
            if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

        final session = _svc.activeSession.value;
        final unread = _svc.totalUnread.value;
        final chatFriend = _chatFriendId == null
            ? null
            : accepted.where((f) => f.peerId == _chatFriendId).firstOrNull;
        final panelWidth = widget.compact ? 276.0 : 320.0;
        final panelHeight = widget.compact ? 360.0 : 450.0;
        // Desktop: completely hidden until cursor reaches the right edge.
        // Touch: only show the pull tab while player controls are visible (or open).
        final showHandle = _open || (widget.touch && widget.controlsVisible);

        if (widget.touch && !showHandle) {
          return const SizedBox.shrink();
        }

        return Align(
          alignment: Alignment.centerRight,
          child: MouseRegion(
            hitTestBehavior: HitTestBehavior.translucent,
            onEnter: widget.touch ? null : (_) => _onHoverEnter(),
            onExit: widget.touch ? null : (_) => _onHoverExit(),
            child: !showHandle
                ? const SizedBox(
                    key: ValueKey('friends_edge_hover_zone'),
                    width: 22,
                    height: 220,
                    child: ColoredBox(color: Colors.transparent),
                  )
                : Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Center-right pull tab (visible only on edge hover on desktop, or while controls are up on touch)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_open) {
                      _pinned = false;
                      _chatFriendId = null;
                      _svc.setOpenChat(null);
                      _setOpen(false);
                    } else {
                      _pinned = true;
                      _setOpen(true);
                    }
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    width: _open ? 24 : 26,
                    height: 82,
                    decoration: BoxDecoration(
                      color: session != null
                          ? VyseColors.accent.withValues(alpha: .88)
                          : const Color(0xCC0D1018),
                      borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
                      border: Border(
                        left: BorderSide(color: Colors.white.withValues(alpha: .18)),
                        top: BorderSide(color: Colors.white.withValues(alpha: .18)),
                        bottom: BorderSide(color: Colors.white.withValues(alpha: .18)),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .45),
                          blurRadius: 14,
                          offset: const Offset(-2, 0),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _open ? Icons.chevron_right_rounded : Icons.people_alt_rounded,
                          size: 16,
                          color: session != null ? Colors.black : Colors.white.withValues(alpha: .9),
                        ),
                        if (unread > 0 && !_open) ...[
                          const SizedBox(height: 5),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(color: Color(0xFF4ADE80), shape: BoxShape.circle),
                          ),
                        ] else if (session != null && !_open) ...[
                          const SizedBox(height: 5),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(color: Colors.black, shape: BoxShape.circle),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                // Expanding outward from middle-right
                AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  width: _open ? panelWidth : 0,
                  height: _open ? panelHeight : 82,
                  clipBehavior: Clip.hardEdge,
                  decoration: BoxDecoration(
                    color: const Color(0xEC0B0D14),
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
                    border: _open
                        ? Border(
                            left: BorderSide(color: Colors.white.withValues(alpha: .14)),
                            top: BorderSide(color: Colors.white.withValues(alpha: .14)),
                            bottom: BorderSide(color: Colors.white.withValues(alpha: .14)),
                          )
                        : null,
                    boxShadow: _open
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .6),
                              blurRadius: 24,
                              offset: const Offset(-6, 0),
                            ),
                          ]
                        : null,
                  ),
                  child: !_open
                      ? const SizedBox.shrink()
                      : SizedBox(
                          width: panelWidth,
                          height: panelHeight,
                          child: chatFriend != null
                              ? PeerChatPane(
                                  friend: chatFriend,
                                  compact: true,
                                  onBack: () {
                                    _svc.setOpenChat(null);
                                    setState(() => _chatFriendId = null);
                                  },
                                )
                              : _buildFriendsBody(accepted, session),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFriendsBody(List<PeerFriend> accepted, PeerWatchSession? session) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
          child: Row(
            children: [
              Icon(Icons.people_alt_rounded, size: 16, color: VyseColors.accent),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Watch with Friends',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
              IconButton(
                icon: Icon(
                  _pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 16,
                  color: _pinned ? VyseColors.accent : Colors.white.withValues(alpha: .6),
                ),
                tooltip: _pinned ? 'Unpin drawer' : 'Keep open',
                onPressed: () => setState(() => _pinned = !_pinned),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, size: 17, color: Colors.white.withValues(alpha: .7)),
                tooltip: 'Close',
                onPressed: () {
                  _pinned = false;
                  _setOpen(false);
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              ),
            ],
          ),
        ),
        // Live current title + timestamp bar
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: ValueListenableBuilder<Duration>(
            valueListenable: widget.position,
            builder: (_, pos, _) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .06),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white.withValues(alpha: .08)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.episodeCode != null ? '${widget.title} · ${widget.episodeCode}' : widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: .88), fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _fmt(pos),
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: VyseColors.accent),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (session != null) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF4ADE80).withValues(alpha: .13),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF4ADE80).withValues(alpha: .4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.sync_rounded, size: 14, color: Color(0xFF4ADE80)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          switch (session.phase) {
                            PeerSyncPhase.inviting => 'Asking ${session.friendName}…',
                            PeerSyncPhase.waitingForFriend => 'Waiting for ${session.friendName} to load…',
                            PeerSyncPhase.waitingForGo => 'Loading to sync with ${session.friendName}…',
                            PeerSyncPhase.synced => session.friendBuffering
                                ? 'Waiting for ${session.friendName} to buffer…'
                                : 'Synced with ${session.friendName}',
                          },
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF4ADE80)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _MiniActionBtn(
                          label: 'Chat',
                          icon: Icons.chat_bubble_outline_rounded,
                          onTap: () => setState(() => _chatFriendId = session.friendId),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (session.phase == PeerSyncPhase.synced) ...[
                        Expanded(
                          child: _MiniActionBtn(
                            label: 'Sync',
                            icon: Icons.refresh_rounded,
                            onTap: widget.onSyncNow,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      _MiniActionBtn(
                        label: 'Leave',
                        icon: Icons.logout_rounded,
                        danger: true,
                        onTap: widget.onLeaveSession,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Expanded(
          child: accepted.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'No friends yet.\nOpen the Party tab to copy your Friend Code and add friends.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, height: 1.5, color: Colors.white.withValues(alpha: .6)),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: accepted.length,
                  itemBuilder: (_, i) {
                    final f = accepted[i];
                    final inThisSession = session?.friendId == f.peerId;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 7),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .06),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: inThisSession
                              ? const Color(0xFF4ADE80).withValues(alpha: .45)
                              : Colors.white.withValues(alpha: .08),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: f.isOnline ? const Color(0xFF4ADE80) : const Color(0xFF6B7280),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  f.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                                ),
                                Text(
                                  f.watchingTitle != null
                                      ? 'Watching ${f.watchingTitle}'
                                      : (f.isOnline ? 'Online' : 'Offline'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: .55)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Badge(
                              isLabelVisible: f.unread > 0,
                              label: Text('${f.unread}', style: const TextStyle(fontSize: 9)),
                              child: Icon(Icons.chat_bubble_outline_rounded, size: 16, color: Colors.white.withValues(alpha: .75)),
                            ),
                            tooltip: 'Private chat',
                            onPressed: () => setState(() => _chatFriendId = f.peerId),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          ),
                          const SizedBox(width: 4),
                          if (inThisSession)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFF4ADE80).withValues(alpha: .18),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                session!.phase == PeerSyncPhase.synced ? 'Synced' : 'Asking…',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF4ADE80)),
                              ),
                            )
                          else
                            InkWell(
                              borderRadius: BorderRadius.circular(7),
                              onTap: () => widget.onAskFriend(f),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                decoration: BoxDecoration(
                                  color: VyseColors.accent,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: const Text(
                                  'Ask',
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.black),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _MiniActionBtn extends StatelessWidget {
  const _MiniActionBtn({required this.label, required this.icon, required this.onTap, this.danger = false});
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: danger ? const Color(0xFFF87171).withValues(alpha: .18) : Colors.white.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: danger ? const Color(0xFFF87171) : Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: danger ? const Color(0xFFF87171) : Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
}
