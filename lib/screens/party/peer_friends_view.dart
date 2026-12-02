import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/party/peer_friends.dart';
import '../../widgets/common.dart';

/// Private, end-to-end encrypted Friends & Live Chat hub (works with zero external account).
class PeerFriendsHub extends StatefulWidget {
  const PeerFriendsHub({super.key, this.headerTrailing});

  final Widget? headerTrailing;

  @override
  State<PeerFriendsHub> createState() => _PeerFriendsHubState();
}

class _PeerFriendsHubState extends State<PeerFriendsHub> {
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  String? _selectedFriendId;
  bool _adding = false;
  bool _editingName = false;
  String? _statusMsg;
  bool _statusError = false;

  PeerFriendsService get _svc => PeerFriendsService.instance;

  @override
  void initState() {
    super.initState();
    if (!_svc.isReady) unawaited(_svc.initialize());
    _nameCtrl.text = _svc.displayName.value;
  }

  @override
  void dispose() {
    _svc.setOpenChat(null);
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _selectFriend(String? peerId) {
    setState(() => _selectedFriendId = peerId);
    _svc.setOpenChat(peerId);
  }

  Future<void> _copyMyCode() async {
    if (!_svc.isReady) await _svc.initialize();
    await Clipboard.setData(ClipboardData(text: _svc.myFriendCode));
    if (!mounted) return;
    showToast(
      context,
      const Text('Friend Code copied! Send it to your friend.', style: TextStyle(fontSize: 13)),
      icon: Icons.check_circle_rounded,
    );
  }

  Future<void> _showQrDialog() async {
    if (!_svc.isReady) await _svc.initialize();
    if (!mounted) return;
    final code = _svc.myFriendCode;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: VyseColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_svc.displayName.value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(
                  'Share this code or QR with a friend to connect privately.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                  child: QrImageView(data: code, size: 200, backgroundColor: Colors.white),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    PillButton(
                      label: 'Copy code',
                      icon: Icons.copy_rounded,
                      primary: true,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _copyMyCode();
                      },
                    ),
                    const SizedBox(width: 8),
                    PillButton(label: 'Close', icon: Icons.close_rounded, onTap: () => Navigator.of(ctx).pop()),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submitAddFriend() async {
    final raw = _codeCtrl.text.trim();
    if (raw.isEmpty || _adding) return;
    setState(() {
      _adding = true;
      _statusMsg = null;
    });
    final res = await _svc.addFriendByCode(raw);
    if (!mounted) return;
    setState(() {
      _adding = false;
      _statusMsg = res.message;
      _statusError = !res.ok;
      if (res.ok) _codeCtrl.clear();
    });
  }

  Future<void> _saveName() async {
    final clean = _nameCtrl.text.trim();
    if (clean.isNotEmpty) {
      await _svc.setDisplayName(clean);
    }
    if (mounted) setState(() => _editingName = false);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final wide = MediaQuery.sizeOf(context).width >= 820;

    return ListenableBuilder(
      listenable: Listenable.merge([
        _svc.displayName,
        _svc.friends,
        _svc.messages,
        _svc.typingFriends,
        _svc.activeSession,
      ]),
      builder: (context, _) {
        final allFriends = _svc.friends.value;
        final incoming = [for (final f in allFriends) if (f.status == PeerFriendStatus.incoming) f];
        final outgoing = [for (final f in allFriends) if (f.status == PeerFriendStatus.outgoing) f];
        final accepted = [for (final f in allFriends) if (f.status == PeerFriendStatus.accepted) f]
          ..sort((a, b) {
            if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
            if (a.unread != b.unread) return b.unread.compareTo(a.unread);
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

        final selectedFriend = _selectedFriendId == null
            ? null
            : accepted.where((f) => f.peerId == _selectedFriendId).firstOrNull;
        if (_selectedFriendId != null && selectedFriend == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _selectedFriendId != null) _selectFriend(null);
          });
        }

        // On narrow screens, open chat full-area with a Back button.
        if (!wide && selectedFriend != null) {
          return SizedBox(
            height: (MediaQuery.sizeOf(context).height - Layout.windowChrome(context) - 120).clamp(420.0, 900.0),
            child: PeerChatPane(
              friend: selectedFriend,
              onBack: () => _selectFriend(null),
            ),
          );
        }

        final sidebar = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(phone),
            const SizedBox(height: 16),
            _buildMyCard(phone),
            const SizedBox(height: 14),
            _buildAddCard(),
            if (incoming.isNotEmpty) ...[
              const SizedBox(height: 18),
              _sectionLabel('FRIEND REQUESTS (${incoming.length})'),
              const SizedBox(height: 8),
              for (final req in incoming) _buildIncomingTile(req),
            ],
            if (outgoing.isNotEmpty) ...[
              const SizedBox(height: 16),
              _sectionLabel('PENDING SENT (${outgoing.length})'),
              const SizedBox(height: 8),
              for (final req in outgoing) _buildOutgoingTile(req),
            ],
            const SizedBox(height: 18),
            _sectionLabel('FRIENDS (${accepted.length})'),
            const SizedBox(height: 8),
            if (accepted.isEmpty)
              _buildEmptyFriends()
            else
              for (final f in accepted)
                _buildFriendTile(f, selected: selectedFriend?.peerId == f.peerId),
          ],
        );

        if (!wide) return sidebar;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 390, child: sidebar),
            const SizedBox(width: 22),
            Expanded(
              child: Container(
                height: (MediaQuery.sizeOf(context).height - Layout.windowChrome(context) - 96).clamp(520.0, 820.0),
                decoration: BoxDecoration(
                  color: VyseColors.surface.withValues(alpha: .72),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: VyseColors.ink.withValues(alpha: .08)),
                ),
                child: selectedFriend == null
                    ? _buildChatPlaceholder()
                    : PeerChatPane(friend: selectedFriend),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(bool phone) => Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              gradient: LinearGradient(colors: [VyseColors.accent, VyseColors.violet]),
            ),
            child: const Icon(Icons.lock_person_rounded, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Friends & Watch Together',
                  style: TextStyle(fontSize: phone ? 22 : 25, fontWeight: FontWeight.w900, letterSpacing: -.5),
                ),
                Text(
                  'End-to-end encrypted private chat & instant synced watching',
                  style: TextStyle(fontSize: 12.5, color: VyseColors.textDim),
                ),
              ],
            ),
          ),
          if (widget.headerTrailing != null) ...[
            const SizedBox(width: 10),
            widget.headerTrailing!,
          ],
        ],
      );

  Widget _buildMyCard(bool phone) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: VyseColors.surface.withValues(alpha: .85),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: VyseColors.ink.withValues(alpha: .09)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _editingName
                      ? Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _nameCtrl,
                                autofocus: true,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  hintText: 'Your display name',
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                ),
                                onSubmitted: (_) => _saveName(),
                              ),
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              icon: const Icon(Icons.check_rounded, size: 18),
                              tooltip: 'Save name',
                              onPressed: _saveName,
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            Text(
                              _svc.displayName.value,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                _nameCtrl.text = _svc.displayName.value;
                                setState(() => _editingName = true);
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(Icons.edit_rounded, size: 14, color: VyseColors.textFaint),
                              ),
                            ),
                          ],
                        ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF4ADE80).withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFF4ADE80).withValues(alpha: .35)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_rounded, size: 11, color: Color(0xFF4ADE80)),
                      SizedBox(width: 4),
                      Text(
                        'AES-256-GCM',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF4ADE80)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                PillButton(
                  label: 'Copy Friend Code',
                  icon: Icons.copy_rounded,
                  primary: true,
                  onTap: _copyMyCode,
                ),
                PillButton(
                  label: 'QR Code',
                  icon: Icons.qr_code_2_rounded,
                  onTap: _showQrDialog,
                ),
              ],
            ),
          ],
        ),
      );

  Widget _buildAddCard() => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: VyseColors.surface.withValues(alpha: .72),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: VyseColors.ink.withValues(alpha: .08)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Add a friend', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeCtrl,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Paste friend code (VYSE-F1-...)',
                      hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 12.5),
                      filled: true,
                      fillColor: VyseColors.bg.withValues(alpha: .65),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: VyseColors.ink.withValues(alpha: .12)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: VyseColors.ink.withValues(alpha: .12)),
                      ),
                    ),
                    onSubmitted: (_) => _submitAddFriend(),
                  ),
                ),
                const SizedBox(width: 8),
                PillButton(
                  label: _adding ? 'Sending…' : 'Add',
                  icon: Icons.person_add_alt_1_rounded,
                  primary: true,
                  onTap: _submitAddFriend,
                ),
              ],
            ),
            if (_statusMsg != null) ...[
              const SizedBox(height: 8),
              Text(
                _statusMsg!,
                style: TextStyle(
                  fontSize: 12,
                  color: _statusError ? const Color(0xFFF87171) : const Color(0xFF4ADE80),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      );

  Widget _sectionLabel(String text) => Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.1,
          color: VyseColors.textFaint,
        ),
      );

  Widget _buildIncomingTile(PeerFriend f) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: VyseColors.accent.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: VyseColors.accent.withValues(alpha: .35)),
        ),
        child: Row(
          children: [
            _Avatar(name: f.name, online: true),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  Text('Wants to connect privately', style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.check_circle_rounded, color: Color(0xFF4ADE80)),
              tooltip: 'Accept',
              onPressed: () => _svc.acceptFriend(f.peerId),
            ),
            IconButton(
              icon: const Icon(Icons.cancel_rounded, color: Color(0xFFF87171)),
              tooltip: 'Decline',
              onPressed: () => _svc.removeFriend(f.peerId),
            ),
          ],
        ),
      );

  Widget _buildOutgoingTile(PeerFriend f) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: VyseColors.surface.withValues(alpha: .65),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: VyseColors.ink.withValues(alpha: .08)),
        ),
        child: Row(
          children: [
            _Avatar(name: f.name, online: false),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  Text('Waiting for acceptance…', style: TextStyle(fontSize: 11.5, color: VyseColors.textFaint)),
                ],
              ),
            ),
            TextButton(
              onPressed: () => _svc.removeFriend(f.peerId),
              child: const Text('Cancel', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      );

  Widget _buildFriendTile(PeerFriend f, {required bool selected}) {
    final lastMsg = _svc.messages.value[f.peerId]?.lastOrNull;
    final typing = _svc.typingFriends.value.contains(f.peerId);
    final subtitle = typing
        ? 'Typing…'
        : (f.watchingTitle != null && f.watchingTitle!.isNotEmpty)
            ? 'Watching ${f.watchingTitle}'
            : (lastMsg != null ? lastMsg.text : (f.isOnline ? 'Online' : 'Offline · Encrypted chat ready'));

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Pressable(
        onTap: () => _selectFriend(f.peerId),
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? VyseColors.accent.withValues(alpha: .16)
                : VyseColors.surface.withValues(alpha: hovered ? .95 : .7),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? VyseColors.accent.withValues(alpha: .55) : VyseColors.ink.withValues(alpha: .08),
            ),
          ),
          child: Row(
            children: [
              _Avatar(name: f.name, online: f.isOnline),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (f.unread > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: VyseColors.accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${f.unread}',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.black),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: typing
                            ? VyseColors.accent
                            : (f.watchingTitle != null ? const Color(0xFF4ADE80) : VyseColors.textDim),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline_rounded, size: 17, color: VyseColors.textFaint),
                tooltip: 'Remove friend',
                onPressed: () => _svc.removeFriend(f.peerId),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyFriends() => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: VyseColors.surface.withValues(alpha: .45),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: VyseColors.ink.withValues(alpha: .06)),
        ),
        child: Text(
          'No friends added yet. Copy your Friend Code above and send it to a friend — once connected, you can chat privately with end-to-end encryption and invite each other straight from the video player right edge.',
          style: TextStyle(fontSize: 12.5, height: 1.5, color: VyseColors.textDim),
        ),
      );

  Widget _buildChatPlaceholder() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.forum_rounded, size: 42, color: VyseColors.textFaint.withValues(alpha: .6)),
              const SizedBox(height: 14),
              const Text('Private Encrypted Chat', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                'Pick a friend on the left to start chatting.\nMessages stay saved locally and encrypt end-to-end with ECDH P-256 + AES-256-GCM.\nWhile watching any movie or episode, hover the right edge of the player to invite friends to watch in sync.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, height: 1.5, color: VyseColors.textDim),
              ),
            ],
          ),
        ),
      );
}

/// Reusable live E2E-encrypted chat pane (used both inside Party and inside the Player edge drawer).
class PeerChatPane extends StatefulWidget {
  const PeerChatPane({super.key, required this.friend, this.onBack, this.compact = false});

  final PeerFriend friend;
  final VoidCallback? onBack;
  final bool compact;

  @override
  State<PeerChatPane> createState() => _PeerChatPaneState();
}

class _PeerChatPaneState extends State<PeerChatPane> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  Timer? _typingDebounce;
  bool _sentTyping = false;
  int _lastCount = 0;

  PeerFriendsService get _svc => PeerFriendsService.instance;

  @override
  void initState() {
    super.initState();
    _svc.setOpenChat(widget.friend.peerId);
  }

  @override
  void didUpdateWidget(covariant PeerChatPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.friend.peerId != widget.friend.peerId) {
      _svc.setOpenChat(widget.friend.peerId);
      _lastCount = 0;
    }
  }

  @override
  void dispose() {
    _typingDebounce?.cancel();
    if (_sentTyping) unawaited(_svc.sendTyping(widget.friend.peerId, active: false));
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onChanged(String val) {
    final hasText = val.trim().isNotEmpty;
    if (hasText && !_sentTyping) {
      _sentTyping = true;
      unawaited(_svc.sendTyping(widget.friend.peerId, active: true));
    }
    _typingDebounce?.cancel();
    _typingDebounce = Timer(const Duration(seconds: 2), () {
      if (_sentTyping) {
        _sentTyping = false;
        unawaited(_svc.sendTyping(widget.friend.peerId, active: false));
      }
    });
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    _typingDebounce?.cancel();
    if (_sentTyping) {
      _sentTyping = false;
      unawaited(_svc.sendTyping(widget.friend.peerId, active: false));
    }
    await _svc.sendChatMessage(widget.friend.peerId, text);
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  static String _fmtTime(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ap = dt.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ap';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_svc.messages, _svc.typingFriends, _svc.friends]),
      builder: (context, _) {
        final liveFriend = _svc.friendById(widget.friend.peerId) ?? widget.friend;
        final chatList = _svc.messages.value[liveFriend.peerId] ?? const [];
        final isTyping = _svc.typingFriends.value.contains(liveFriend.peerId);
        if (chatList.length != _lastCount) {
          _lastCount = chatList.length;
          _scrollToBottom();
        }
        final safety = _svc.isReady ? _svc.safetyCodeFor(liveFriend) : '';

        return Column(
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(widget.compact ? 10 : 16, 10, widget.compact ? 10 : 16, 10),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: VyseColors.ink.withValues(alpha: .08))),
              ),
              child: Row(
                children: [
                  if (widget.onBack != null) ...[
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded, size: 19),
                      onPressed: widget.onBack,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    ),
                    const SizedBox(width: 6),
                  ],
                  _Avatar(name: liveFriend.name, online: liveFriend.isOnline, size: widget.compact ? 30 : 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          liveFriend.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: widget.compact ? 13.5 : 15, fontWeight: FontWeight.w800),
                        ),
                        Row(
                          children: [
                            const Icon(Icons.lock_rounded, size: 11, color: Color(0xFF4ADE80)),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                isTyping
                                    ? 'Typing…'
                                    : (safety.isNotEmpty ? 'E2E encrypted · $safety' : 'End-to-end encrypted'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isTyping ? VyseColors.accent : VyseColors.textFaint,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: chatList.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          'Messages with ${liveFriend.name} are end-to-end encrypted.\nSay hi — your history stays saved so you can always come back to it.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, height: 1.5, color: VyseColors.textDim),
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollCtrl,
                      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 10 : 16, vertical: 12),
                      itemCount: chatList.length,
                      itemBuilder: (_, i) {
                        final msg = chatList[i];
                        final mine = _svc.isReady && msg.fromPeerId == _svc.myPeerId;
                        final isInvite = msg.inviteTitle != null;
                        return Align(
                          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            constraints: BoxConstraints(maxWidth: widget.compact ? 230 : 420),
                            decoration: BoxDecoration(
                              color: isInvite
                                  ? VyseColors.violet.withValues(alpha: .22)
                                  : (mine ? VyseColors.accent.withValues(alpha: .22) : VyseColors.bg.withValues(alpha: .85)),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isInvite
                                    ? VyseColors.violet.withValues(alpha: .45)
                                    : (mine
                                        ? VyseColors.accent.withValues(alpha: .4)
                                        : VyseColors.ink.withValues(alpha: .08)),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                              children: [
                                if (isInvite)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 3),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.live_tv_rounded, size: 13, color: VyseColors.accent),
                                        const SizedBox(width: 5),
                                        Text(
                                          'WATCH TOGETHER',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.9,
                                            color: VyseColors.accent,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                Text(msg.text, style: const TextStyle(fontSize: 13.5, height: 1.35)),
                                const SizedBox(height: 3),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _fmtTime(msg.timestampMs),
                                      style: TextStyle(fontSize: 10, color: VyseColors.textFaint),
                                    ),
                                    if (mine) ...[
                                      const SizedBox(width: 4),
                                      Icon(
                                        msg.read ? Icons.done_all_rounded : Icons.done_rounded,
                                        size: 12,
                                        color: msg.read ? const Color(0xFF4ADE80) : VyseColors.textFaint,
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(widget.compact ? 8 : 12, 8, widget.compact ? 8 : 12, 10),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: VyseColors.ink.withValues(alpha: .08))),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      onChanged: _onChanged,
                      onSubmitted: (_) => _send(),
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Message ${liveFriend.name}…',
                        hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 12.5),
                        filled: true,
                        fillColor: VyseColors.bg.withValues(alpha: .72),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: VyseColors.ink.withValues(alpha: .1)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: VyseColors.ink.withValues(alpha: .1)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: VyseColors.accent,
                      foregroundColor: Colors.black,
                    ),
                    icon: const Icon(Icons.send_rounded, size: 17),
                    tooltip: 'Send encrypted message',
                    onPressed: _send,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.online, this.size = 36});
  final String name;
  final bool online;
  final double size;

  @override
  Widget build(BuildContext context) {
    final letter = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [VyseColors.accent.withValues(alpha: .85), VyseColors.violet.withValues(alpha: .85)],
            ),
          ),
          alignment: Alignment.center,
          child: Text(letter, style: TextStyle(fontSize: size * .44, fontWeight: FontWeight.w800, color: Colors.white)),
        ),
        Positioned(
          right: -1,
          bottom: -1,
          child: Container(
            width: size * .31,
            height: size * .31,
            decoration: BoxDecoration(
              color: online ? const Color(0xFF4ADE80) : const Color(0xFF6B7280),
              shape: BoxShape.circle,
              border: Border.all(color: VyseColors.bg, width: 2),
            ),
          ),
        ),
      ],
    );
  }
}
