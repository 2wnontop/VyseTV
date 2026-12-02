import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../app_settings.dart';
import '../catalog/tmdb.dart' show Media;
import 'peer_crypto.dart';

const _uuid = Uuid();

enum PeerFriendStatus { accepted, incoming, outgoing }

class PeerFriend {
  const PeerFriend({
    required this.peerId,
    required this.name,
    required this.publicKeyB64,
    required this.status,
    required this.addedAtMs,
    this.lastSeenMs = 0,
    this.watchingTitle,
    this.unread = 0,
  });

  final String peerId;
  final String name;
  final String publicKeyB64;
  final PeerFriendStatus status;
  final int addedAtMs;
  final int lastSeenMs;
  final String? watchingTitle;
  final int unread;

  Uint8List get publicKey => PeerCrypto.decodeBase64Url(publicKeyB64);

  bool get isOnline =>
      status == PeerFriendStatus.accepted &&
      lastSeenMs > 0 &&
      DateTime.now().millisecondsSinceEpoch - lastSeenMs < 75000;

  PeerFriend copyWith({
    String? name,
    PeerFriendStatus? status,
    int? lastSeenMs,
    String? watchingTitle,
    bool clearWatching = false,
    int? unread,
  }) =>
      PeerFriend(
        peerId: peerId,
        name: name ?? this.name,
        publicKeyB64: publicKeyB64,
        status: status ?? this.status,
        addedAtMs: addedAtMs,
        lastSeenMs: lastSeenMs ?? this.lastSeenMs,
        watchingTitle: clearWatching ? null : (watchingTitle ?? this.watchingTitle),
        unread: unread ?? this.unread,
      );

  Map<String, dynamic> toJson() => {
        'peerId': peerId,
        'name': name,
        'publicKeyB64': publicKeyB64,
        'status': status.name,
        'addedAtMs': addedAtMs,
        'unread': unread,
      };

  static PeerFriend? fromJson(Map<String, dynamic> j) {
    try {
      final statusName = (j['status'] as String?) ?? 'accepted';
      final status = PeerFriendStatus.values.firstWhere(
        (s) => s.name == statusName,
        orElse: () => PeerFriendStatus.accepted,
      );
      final pk = (j['publicKeyB64'] as String?) ?? '';
      if (pk.isEmpty) return null;
      return PeerFriend(
        peerId: (j['peerId'] as String?) ?? PeerCrypto.peerIdFromPublicKey(PeerCrypto.decodeBase64Url(pk)),
        name: (j['name'] as String?) ?? 'Friend',
        publicKeyB64: pk,
        status: status,
        addedAtMs: (j['addedAtMs'] as num?)?.toInt() ?? 0,
        unread: (j['unread'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

class PeerChatMessage {
  const PeerChatMessage({
    required this.id,
    required this.friendId,
    required this.fromPeerId,
    required this.text,
    required this.timestampMs,
    this.read = false,
    this.inviteTitle,
    this.invitePositionSec,
  });

  final String id;
  final String friendId;
  final String fromPeerId;
  final String text;
  final int timestampMs;
  final bool read;
  final String? inviteTitle;
  final double? invitePositionSec;

  PeerChatMessage copyWith({bool? read}) => PeerChatMessage(
        id: id,
        friendId: friendId,
        fromPeerId: fromPeerId,
        text: text,
        timestampMs: timestampMs,
        read: read ?? this.read,
        inviteTitle: inviteTitle,
        invitePositionSec: invitePositionSec,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'friendId': friendId,
        'fromPeerId': fromPeerId,
        'text': text,
        'timestampMs': timestampMs,
        'read': read,
        if (inviteTitle != null) 'inviteTitle': inviteTitle,
        if (invitePositionSec != null) 'invitePositionSec': invitePositionSec,
      };

  static PeerChatMessage? fromJson(Map<String, dynamic> j) {
    try {
      return PeerChatMessage(
        id: j['id'] as String,
        friendId: j['friendId'] as String,
        fromPeerId: j['fromPeerId'] as String,
        text: (j['text'] ?? '') as String,
        timestampMs: (j['timestampMs'] as num).toInt(),
        read: j['read'] == true,
        inviteTitle: j['inviteTitle'] as String?,
        invitePositionSec: (j['invitePositionSec'] as num?)?.toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

class PeerWatchInvite {
  const PeerWatchInvite({
    required this.id,
    required this.sessionId,
    required this.fromPeerId,
    required this.fromName,
    required this.media,
    this.season,
    this.episode,
    this.episodeName,
    required this.positionSeconds,
    required this.receivedAtMs,
  });

  final String id;
  final String sessionId;
  final String fromPeerId;
  final String fromName;
  final Media media;
  final int? season;
  final int? episode;
  final String? episodeName;
  final double positionSeconds;
  final int receivedAtMs;

  String get formattedPosition {
    final total = positionSeconds.round().clamp(0, 86400);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }

  String get displayTitle {
    if (episode == null) return media.title;
    final code = (season == null || season == 0)
        ? 'E$episode'
        : 'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';
    return '${media.title} · $code';
  }
}

enum PeerSyncPhase { inviting, waitingForFriend, waitingForGo, synced }

class PeerWatchSession {
  const PeerWatchSession({
    required this.sessionId,
    required this.friendId,
    required this.friendName,
    required this.isInitiator,
    required this.media,
    this.season,
    this.episode,
    this.episodeName,
    required this.targetPositionSec,
    required this.phase,
    this.friendBuffering = false,
  });

  final String sessionId;
  final String friendId;
  final String friendName;
  final bool isInitiator;
  final Media media;
  final int? season;
  final int? episode;
  final String? episodeName;
  final double targetPositionSec;
  final PeerSyncPhase phase;
  final bool friendBuffering;

  PeerWatchSession copyWith({
    Media? media,
    int? season,
    int? episode,
    String? episodeName,
    double? targetPositionSec,
    PeerSyncPhase? phase,
    bool? friendBuffering,
  }) =>
      PeerWatchSession(
        sessionId: sessionId,
        friendId: friendId,
        friendName: friendName,
        isInitiator: isInitiator,
        media: media ?? this.media,
        season: season ?? this.season,
        episode: episode ?? this.episode,
        episodeName: episodeName ?? this.episodeName,
        targetPositionSec: targetPositionSec ?? this.targetPositionSec,
        phase: phase ?? this.phase,
        friendBuffering: friendBuffering ?? this.friendBuffering,
      );
}

enum PeerSyncAction { go, play, pause, seek, skip, speed, episode, buffering, heartbeat, leave }

class PeerSyncCommand {
  const PeerSyncCommand({
    required this.sessionId,
    required this.friendId,
    required this.friendName,
    required this.action,
    this.position = 0,
    this.playing = false,
    this.rate = 1,
    this.goDelayMs = 0,
    this.buffering = false,
    this.label,
    this.media,
    this.season,
    this.episode,
    this.episodeName,
  });

  final String sessionId;
  final String friendId;
  final String friendName;
  final PeerSyncAction action;
  final double position;
  final bool playing;
  final double rate;
  final int goDelayMs;
  final bool buffering;
  final String? label;
  final Media? media;
  final int? season;
  final int? episode;
  final String? episodeName;
}

/// Abstract relay transport (default: [NtfyPeerTransport]; tests inject an in-memory bus).
abstract class PeerTransport {
  Future<void> publish(String topic, String body, {required bool cache});
  void subscribe(Set<String> topics, {required int sinceEpochSec, required void Function(String topic, String body, int timeSec) onMessage});
  void dispose();
}

/// Multiplexed WebSocket + HTTP POST transport backed by ntfy (default `https://ntfy.sh`).
/// Every message body is already AES-256-GCM encrypted before reaching this transport.
class NtfyPeerTransport implements PeerTransport {
  NtfyPeerTransport({String baseUrl = 'https://ntfy.sh'}) : _baseUrl = _normalizeBase(baseUrl);

  String _baseUrl;
  WebSocketChannel? _ws;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _reconnectTimer;
  int _backoffSec = 2;
  Set<String> _topics = const {};
  int _sinceSec = 0;
  void Function(String topic, String body, int timeSec)? _onMessage;
  bool _disposed = false;

  static String _normalizeBase(String url) {
    var u = url.trim();
    if (u.isEmpty) u = 'https://ntfy.sh';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  void updateBaseUrl(String url) {
    final next = _normalizeBase(url);
    if (next == _baseUrl) return;
    _baseUrl = next;
    if (_topics.isNotEmpty) _connect();
  }

  @override
  Future<void> publish(String topic, String body, {required bool cache}) async {
    try {
      await http
          .post(
            Uri.parse('$_baseUrl/$topic'),
            headers: {
              'Content-Type': 'text/plain; charset=utf-8',
              'Cache': cache ? 'yes' : 'no',
            },
            body: body,
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  @override
  void subscribe(
    Set<String> topics, {
    required int sinceEpochSec,
    required void Function(String topic, String body, int timeSec) onMessage,
  }) {
    _onMessage = onMessage;
    _sinceSec = sinceEpochSec;
    if (setEquals(_topics, topics) && _ws != null) return;
    _topics = Set<String>.from(topics);
    _connect();
  }

  void _connect() {
    _reconnectTimer?.cancel();
    _wsSub?.cancel();
    _ws?.sink.close();
    _ws = null;
    if (_disposed || _topics.isEmpty) return;

    final wsBase = _baseUrl.startsWith('https://')
        ? 'wss://${_baseUrl.substring(8)}'
        : (_baseUrl.startsWith('http://') ? 'ws://${_baseUrl.substring(7)}' : 'wss://$_baseUrl');
    final joined = _topics.join(',');
    final sinceParam = _sinceSec > 0 ? '?since=$_sinceSec' : '?since=12h';
    final uri = Uri.parse('$wsBase/$joined/ws$sinceParam');

    try {
      final channel = WebSocketChannel.connect(uri);
      _ws = channel;
      _wsSub = channel.stream.listen(
        (raw) {
          _backoffSec = 2;
          if (raw is! String) return;
          try {
            final j = jsonDecode(raw);
            if (j is! Map) return;
            if (j['event'] != 'message') return;
            final topic = j['topic'] as String?;
            final msg = j['message'] as String?;
            final time = (j['time'] as num?)?.toInt() ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
            if (topic != null && msg != null) {
              if (time > _sinceSec) _sinceSec = time;
              _onMessage?.call(topic, msg, time);
            }
          } catch (_) {}
        },
        onDone: _scheduleReconnect,
        onError: (_) => _scheduleReconnect(),
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _topics.isEmpty) return;
    _ws = null;
    _reconnectTimer?.cancel();
    final delay = Duration(seconds: _backoffSec);
    _backoffSec = (_backoffSec * 2).clamp(2, 16);
    _reconnectTimer = Timer(delay, _connect);
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _wsSub?.cancel();
    _ws?.sink.close();
    _ws = null;
  }
}

/// Manages local E2E identity, Private Friends, persistent encrypted live chat, incoming Watch
/// Together invites, and bidirectional synchronized playback sessions.
class PeerFriendsService {
  PeerFriendsService({PeerTransport? transport, String storagePrefix = 'peerFriends'})
      : _transport = transport ?? NtfyPeerTransport(),
        _prefix = storagePrefix;

  static final instance = PeerFriendsService();

  final PeerTransport _transport;
  final String _prefix;

  SharedPreferences? _prefs;
  PeerKeyPair? _keyPair;
  bool _initialized = false;

  final displayName = ValueNotifier<String>('VyseTV User');
  final friends = ValueNotifier<List<PeerFriend>>(const []);
  final messages = ValueNotifier<Map<String, List<PeerChatMessage>>>(const {});
  final typingFriends = ValueNotifier<Set<String>>(const {});
  final activeSession = ValueNotifier<PeerWatchSession?>(null);
  final incomingInvite = ValueNotifier<PeerWatchInvite?>(null);
  final totalUnread = ValueNotifier<int>(0);

  final _syncCommands = StreamController<PeerSyncCommand>.broadcast();
  Stream<PeerSyncCommand> get syncCommands => _syncCommands.stream;

  final _toastMessages = StreamController<({String friendName, String text})>.broadcast();
  Stream<({String friendName, String text})> get chatNotifications => _toastMessages.stream;

  final _seenIds = <String>{};
  final _aesCache = <String, Uint8List>{};
  final _topicToFriendId = <String, String>{};
  final _typingTimers = <String, Timer>{};
  Timer? _presenceTimer;
  Timer? _inviteExpiryTimer;
  String? _openChatFriendId;
  String? _currentlyWatchingTitle;
  int _lastRelaySyncSec = 0;

  PeerKeyPair get keyPair {
    final kp = _keyPair;
    if (kp == null) throw StateError('PeerFriendsService not initialized');
    return kp;
  }

  bool get isReady => _initialized && _keyPair != null;
  String get myPeerId => keyPair.peerId;
  String get myFriendCode => PeerCrypto.encodeFriendCode(name: displayName.value, publicKey: keyPair.publicKey);

  /// Stops live relay subscriptions and timers while preserving saved friends and chat history.
  /// Called when the user disables the temporary Private Friends plugin in Settings > About.
  void pause() {
    if (!_initialized) return;
    _initialized = false;
    _presenceTimer?.cancel();
    _presenceTimer = null;
    _inviteExpiryTimer?.cancel();
    _inviteExpiryTimer = null;
    for (final t in _typingTimers.values) {
      t.cancel();
    }
    _typingTimers.clear();
    typingFriends.value = const {};
    incomingInvite.value = null;
    activeSession.value = null;
    _transport.subscribe(const {}, sinceEpochSec: 0, onMessage: (_, _, _) {});
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _prefs = await SharedPreferences.getInstance();

    final savedPriv = _prefs!.getString('$_prefix.priv');
    final savedPub = _prefs!.getString('$_prefix.pub');
    var kp = PeerKeyPair.fromBase64(savedPriv, savedPub);
    if (kp == null) {
      kp = PeerCrypto.generateKeyPair();
      await _prefs!.setString('$_prefix.priv', kp.privateKeyB64);
      await _prefs!.setString('$_prefix.pub', kp.publicKeyB64);
    }
    _keyPair = kp;

    final savedName = _prefs!.getString('$_prefix.name')?.trim();
    final appName = AppSettings.displayName.value.trim();
    displayName.value = (savedName != null && savedName.isNotEmpty)
        ? savedName
        : (appName.isNotEmpty ? appName : 'VyseTV User');

    _lastRelaySyncSec = _prefs!.getInt('$_prefix.lastSyncSec') ?? 0;

    // Load persisted friends
    final rawFriends = _prefs!.getString('$_prefix.friends');
    if (rawFriends != null && rawFriends.isNotEmpty) {
      try {
        final list = (jsonDecode(rawFriends) as List)
            .cast<Map<String, dynamic>>()
            .map(PeerFriend.fromJson)
            .nonNulls
            .toList();
        friends.value = list;
      } catch (_) {}
    }

    // Load persisted chat history
    final rawMessages = _prefs!.getString('$_prefix.messages');
    if (rawMessages != null && rawMessages.isNotEmpty) {
      try {
        final decoded = (jsonDecode(rawMessages) as Map).cast<String, dynamic>();
        final loaded = <String, List<PeerChatMessage>>{};
        for (final entry in decoded.entries) {
          final items = (entry.value as List)
              .cast<Map<String, dynamic>>()
              .map(PeerChatMessage.fromJson)
              .nonNulls
              .toList();
          for (final m in items) {
            _seenIds.add(m.id);
          }
          loaded[entry.key] = items;
        }
        messages.value = loaded;
      } catch (_) {}
    }

    _initialized = true;
    _recomputeUnread();
    _refreshSubscriptions();

    _presenceTimer?.cancel();
    _presenceTimer = Timer.periodic(const Duration(seconds: 25), (_) => _broadcastPresence());
    unawaited(_broadcastPresence());
  }

  void dispose() {
    _presenceTimer?.cancel();
    _inviteExpiryTimer?.cancel();
    for (final t in _typingTimers.values) {
      t.cancel();
    }
    _typingTimers.clear();
    _transport.dispose();
    _syncCommands.close();
    _toastMessages.close();
  }

  Future<void> setDisplayName(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    displayName.value = clean;
    await _prefs?.setString('$_prefix.name', clean);
    unawaited(_broadcastPresence());
  }

  void setOpenChat(String? friendId) {
    _openChatFriendId = friendId;
    if (friendId != null) {
      markChatRead(friendId);
    }
  }

  void setCurrentlyWatching(String? title) {
    if (_currentlyWatchingTitle == title) return;
    _currentlyWatchingTitle = title;
    unawaited(_broadcastPresence());
  }

  Uint8List _aesKeyFor(PeerFriend friend) =>
      _aesCache[friend.peerId] ??= PeerCrypto.deriveSharedAesKey(keyPair.privateKey, friend.publicKey);

  String pairTopicFor(PeerFriend friend) => PeerCrypto.derivePairTopic(keyPair.privateKey, friend.publicKey);

  String safetyCodeFor(PeerFriend friend) => PeerCrypto.safetyCode(keyPair.publicKey, friend.publicKey);

  PeerFriend? friendById(String peerId) => friends.value.where((f) => f.peerId == peerId).firstOrNull;

  void _refreshSubscriptions() {
    if (!_initialized || _keyPair == null) return;
    _topicToFriendId.clear();
    final topics = <String>{keyPair.inboxTopic};
    for (final f in friends.value) {
      final t = pairTopicFor(f);
      _topicToFriendId[t] = f.peerId;
      topics.add(t);
    }
    _transport.subscribe(
      topics,
      sinceEpochSec: _lastRelaySyncSec,
      onMessage: _onRawMessage,
    );
  }

  Future<void> _persistFriends() async {
    await _prefs?.setString('$_prefix.friends', jsonEncode([for (final f in friends.value) f.toJson()]));
  }

  Future<void> _persistMessages() async {
    final map = <String, dynamic>{
      for (final e in messages.value.entries)
        e.key: [for (final m in e.value.length > 300 ? e.value.sublist(e.value.length - 300) : e.value) m.toJson()],
    };
    await _prefs?.setString('$_prefix.messages', jsonEncode(map));
  }

  void _recomputeUnread() {
    var sum = 0;
    for (final f in friends.value) {
      if (f.status == PeerFriendStatus.incoming) sum++;
      sum += f.unread;
    }
    totalUnread.value = sum;
  }

  Future<void> _sendToFriend(PeerFriend friend, Map<String, dynamic> payload, {required bool cache}) async {
    final aesKey = _aesKeyFor(friend);
    final ct = PeerCrypto.encryptJson(payload, aesKey);
    final envelope = jsonEncode({'v': 1, 'from': myPeerId, 'ct': ct});
    await _transport.publish(pairTopicFor(friend), envelope, cache: cache);
  }

  /// Adds a friend from their `VYSE-F1-...` Friend Code and sends an E2E-encrypted request.
  Future<({bool ok, String message})> addFriendByCode(String code) async {
    if (!_initialized) await initialize();
    final parsed = PeerCrypto.parseFriendCode(code);
    if (parsed == null) return (ok: false, message: 'Invalid Friend Code. Ask your friend to copy it from Party.');
    if (parsed.peerId == myPeerId) return (ok: false, message: "That's your own Friend Code.");

    final existing = friendById(parsed.peerId);
    if (existing != null) {
      if (existing.status == PeerFriendStatus.incoming) {
        await acceptFriend(existing.peerId);
        return (ok: true, message: 'Accepted ${existing.name} as a friend!');
      }
      if (existing.status == PeerFriendStatus.accepted) {
        return (ok: false, message: '${existing.name} is already in your friends list.');
      }
      // Re-send outgoing request cleanly
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final friend = PeerFriend(
      peerId: parsed.peerId,
      name: parsed.name,
      publicKeyB64: parsed.publicKeyB64,
      status: PeerFriendStatus.outgoing,
      addedAtMs: now,
    );
    friends.value = [
      for (final f in friends.value)
        if (f.peerId != friend.peerId) f,
      friend,
    ];
    await _persistFriends();
    _recomputeUnread();
    _refreshSubscriptions();

    final aesKey = PeerCrypto.deriveSharedAesKey(keyPair.privateKey, parsed.publicKey);
    final payload = {
      'id': _uuid.v4(),
      'type': 'friend_hello',
      'from': myPeerId,
      'name': displayName.value,
      'pk': keyPair.publicKeyB64,
      'ts': now,
    };
    final ct = PeerCrypto.encryptJson(payload, aesKey);
    final envelope = jsonEncode({'v': 1, 'pk': keyPair.publicKeyB64, 'ct': ct});
    await _transport.publish(parsed.inboxTopic, envelope, cache: true);
    return (ok: true, message: 'Friend request sent to ${parsed.name}.');
  }

  Future<void> acceptFriend(String peerId) async {
    final existing = friendById(peerId);
    if (existing == null) return;
    final updated = existing.copyWith(status: PeerFriendStatus.accepted, lastSeenMs: DateTime.now().millisecondsSinceEpoch);
    _replaceFriend(updated);
    await _persistFriends();
    _recomputeUnread();
    _refreshSubscriptions();

    await _sendToFriend(
      updated,
      {
        'id': _uuid.v4(),
        'type': 'friend_accept',
        'from': myPeerId,
        'name': displayName.value,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: true,
    );
    unawaited(_broadcastPresence());
  }

  Future<void> removeFriend(String peerId) async {
    final existing = friendById(peerId);
    if (existing == null) return;
    if (activeSession.value?.friendId == peerId) {
      await leaveWatchSession();
    }
    unawaited(_sendToFriend(
      existing,
      {'id': _uuid.v4(), 'type': 'friend_remove', 'from': myPeerId, 'ts': DateTime.now().millisecondsSinceEpoch},
      cache: true,
    ));
    friends.value = [for (final f in friends.value) if (f.peerId != peerId) f];
    _aesCache.remove(peerId);
    await _persistFriends();
    _recomputeUnread();
    _refreshSubscriptions();
  }

  void _replaceFriend(PeerFriend updated) {
    friends.value = [
      for (final f in friends.value) f.peerId == updated.peerId ? updated : f,
    ];
  }

  // ───────────────────────── Encrypted Live Chat ─────────────────────────

  Future<PeerChatMessage?> sendChatMessage(String friendId, String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return null;
    final friend = friendById(friendId);
    if (friend == null || friend.status != PeerFriendStatus.accepted) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    final msg = PeerChatMessage(
      id: _uuid.v4(),
      friendId: friendId,
      fromPeerId: myPeerId,
      text: clean,
      timestampMs: now,
    );
    _appendMessage(friendId, msg);
    await _sendToFriend(
      friend,
      {
        'id': msg.id,
        'type': 'chat',
        'from': myPeerId,
        'text': clean,
        'ts': now,
      },
      cache: true,
    );
    return msg;
  }

  Future<void> sendTyping(String friendId, {required bool active}) async {
    final friend = friendById(friendId);
    if (friend == null || friend.status != PeerFriendStatus.accepted) return;
    await _sendToFriend(
      friend,
      {'id': _uuid.v4(), 'type': 'typing', 'from': myPeerId, 'active': active, 'ts': DateTime.now().millisecondsSinceEpoch},
      cache: false,
    );
  }

  void markChatRead(String friendId) {
    final friend = friendById(friendId);
    if (friend == null) return;
    if (friend.unread > 0) {
      _replaceFriend(friend.copyWith(unread: 0));
      unawaited(_persistFriends());
      _recomputeUnread();
    }
    unawaited(_sendToFriend(
      friend,
      {'id': _uuid.v4(), 'type': 'chat_read', 'from': myPeerId, 'upToTs': DateTime.now().millisecondsSinceEpoch},
      cache: false,
    ));
  }

  void _appendMessage(String friendId, PeerChatMessage msg) {
    if (!_seenIds.add(msg.id)) return;
    final current = Map<String, List<PeerChatMessage>>.from(messages.value);
    final list = <PeerChatMessage>[...(current[friendId] ?? const <PeerChatMessage>[]), msg]
      ..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
    current[friendId] = list;
    messages.value = current;
    unawaited(_persistMessages());
  }

  Future<void> _broadcastPresence() async {
    if (!_initialized) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final f in friends.value) {
      if (f.status != PeerFriendStatus.accepted) continue;
      unawaited(_sendToFriend(
        f,
        {
          'id': _uuid.v4(),
          'type': 'presence',
          'from': myPeerId,
          'name': displayName.value,
          if (_currentlyWatchingTitle != null) 'watching': _currentlyWatchingTitle,
          'ts': now,
        },
        cache: false,
      ));
    }
  }

  // ───────────────────────── Watch Together Invites & Bidirectional Sync ─────────────────────────

  static Map<String, dynamic> encodeMedia(Media m) => {
        'id': m.id,
        'title': m.title,
        'tv': m.isTv,
        'overview': m.overview,
        'poster_path': m.posterPath,
        'backdrop_path': m.backdropPath,
        'vote_average': m.rating,
        'genre_ids': m.genreIds,
        'date': m.date.isNotEmpty ? m.date : (m.year ?? ''),
        if (m.anime) 'anime': true,
        ...m.addonFields,
      };

  static Media decodeMedia(Map<String, dynamic> j) {
    final tv = j['tv'] == true;
    final date = (j['date'] ?? '') as String;
    return Media.fromJson({...j, tv ? 'first_air_date' : 'release_date': date}, tv: tv);
  }

  /// Sends a live "Ask to watch together" invite to [friendId] at the exact [positionSeconds].
  Future<PeerWatchSession?> sendWatchInvite({
    required String friendId,
    required Media media,
    int? season,
    int? episode,
    String? episodeName,
    required double positionSeconds,
  }) async {
    final friend = friendById(friendId);
    if (friend == null || friend.status != PeerFriendStatus.accepted) return null;

    final sessionId = _uuid.v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final session = PeerWatchSession(
      sessionId: sessionId,
      friendId: friend.peerId,
      friendName: friend.name,
      isInitiator: true,
      media: media,
      season: season,
      episode: episode,
      episodeName: episodeName,
      targetPositionSec: positionSeconds,
      phase: PeerSyncPhase.inviting,
    );
    activeSession.value = session;

    final inv = PeerWatchInvite(
      id: _uuid.v4(),
      sessionId: sessionId,
      fromPeerId: myPeerId,
      fromName: displayName.value,
      media: media,
      season: season,
      episode: episode,
      episodeName: episodeName,
      positionSeconds: positionSeconds,
      receivedAtMs: now,
    );

    // Also record in chat history so both friends can look back at it.
    _appendMessage(
      friend.peerId,
      PeerChatMessage(
        id: 'inv_${inv.id}',
        friendId: friend.peerId,
        fromPeerId: myPeerId,
        text: 'Asked to watch ${inv.displayTitle} at ${inv.formattedPosition}',
        timestampMs: now,
        inviteTitle: inv.displayTitle,
        invitePositionSec: positionSeconds,
      ),
    );

    await _sendToFriend(
      friend,
      {
        'id': inv.id,
        'type': 'watch_invite',
        'sessionId': sessionId,
        'from': myPeerId,
        'fromName': displayName.value,
        'media': encodeMedia(media),
        'season': ?season,
        'episode': ?episode,
        'episodeName': ?episodeName,
        'position': positionSeconds,
        'ts': now,
      },
      cache: false,
    );
    return session;
  }

  /// Accepts an incoming Watch Together invite and enters the synced session (ready-barrier).
  Future<PeerWatchSession?> acceptIncomingInvite(PeerWatchInvite invite) async {
    _inviteExpiryTimer?.cancel();
    if (incomingInvite.value?.id == invite.id) incomingInvite.value = null;

    final friend = friendById(invite.fromPeerId);
    if (friend == null) return null;

    final session = PeerWatchSession(
      sessionId: invite.sessionId,
      friendId: friend.peerId,
      friendName: friend.name,
      isInitiator: false,
      media: invite.media,
      season: invite.season,
      episode: invite.episode,
      episodeName: invite.episodeName,
      targetPositionSec: invite.positionSeconds,
      phase: PeerSyncPhase.waitingForGo,
    );
    activeSession.value = session;

    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'watch_accept',
        'sessionId': invite.sessionId,
        'from': myPeerId,
        'fromName': displayName.value,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
    return session;
  }

  Future<void> declineIncomingInvite(PeerWatchInvite invite) async {
    _inviteExpiryTimer?.cancel();
    if (incomingInvite.value?.id == invite.id) incomingInvite.value = null;
    final friend = friendById(invite.fromPeerId);
    if (friend == null) return;
    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'watch_decline',
        'sessionId': invite.sessionId,
        'from': myPeerId,
        'fromName': displayName.value,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
  }

  /// Called by the player once video has finished loading at [positionSeconds] during Ready-Barrier.
  Future<void> notifyPlayerReady(double positionSeconds) async {
    final s = activeSession.value;
    if (s == null) return;
    final friend = friendById(s.friendId);
    if (friend == null) return;
    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'sync_ready',
        'sessionId': s.sessionId,
        'from': myPeerId,
        'position': positionSeconds,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
  }

  /// Sends the synchronized GO signal (both players start at the exact same moment).
  Future<void> sendSyncGo(double positionSeconds, {int goDelayMs = 550}) async {
    final s = activeSession.value;
    if (s == null) return;
    final friend = friendById(s.friendId);
    if (friend == null) return;
    activeSession.value = s.copyWith(phase: PeerSyncPhase.synced, targetPositionSec: positionSeconds);
    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'sync_go',
        'sessionId': s.sessionId,
        'from': myPeerId,
        'position': positionSeconds,
        'goDelayMs': goDelayMs,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
  }

  /// Sends bidirectional playback sync events (play, pause, seek, skip intro/outro, speed, heartbeat).
  Future<void> sendSyncAction({
    required PeerSyncAction action,
    required double position,
    required bool playing,
    double rate = 1.0,
    String? label,
  }) async {
    final s = activeSession.value;
    if (s == null || s.phase != PeerSyncPhase.synced) return;
    final friend = friendById(s.friendId);
    if (friend == null) return;
    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'sync_state',
        'sessionId': s.sessionId,
        'from': myPeerId,
        'fromName': displayName.value,
        'action': action.name,
        'position': position,
        'playing': playing,
        'rate': rate,
        'label': ?label,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
  }

  Future<void> sendBuffering({required bool buffering, required double position}) async {
    final s = activeSession.value;
    if (s == null || s.phase != PeerSyncPhase.synced) return;
    final friend = friendById(s.friendId);
    if (friend == null) return;
    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'sync_buffering',
        'sessionId': s.sessionId,
        'from': myPeerId,
        'fromName': displayName.value,
        'buffering': buffering,
        'position': position,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
  }

  /// Synchronizes switching to another episode (Next / Prev / Episodes drawer / Autoplay Next).
  Future<void> sendEpisodeChange({
    required Media media,
    int? season,
    int? episode,
    String? episodeName,
  }) async {
    final s = activeSession.value;
    if (s == null) return;
    final friend = friendById(s.friendId);
    if (friend == null) return;
    activeSession.value = s.copyWith(
      media: media,
      season: season,
      episode: episode,
      episodeName: episodeName,
      targetPositionSec: 0,
      phase: PeerSyncPhase.waitingForFriend,
      friendBuffering: false,
    );
    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'sync_episode',
        'sessionId': s.sessionId,
        'from': myPeerId,
        'fromName': displayName.value,
        'media': encodeMedia(media),
        'season': ?season,
        'episode': ?episode,
        'episodeName': ?episodeName,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
  }

  Future<void> leaveWatchSession() async {
    final s = activeSession.value;
    if (s == null) return;
    activeSession.value = null;
    final friend = friendById(s.friendId);
    if (friend == null) return;
    await _sendToFriend(
      friend,
      {
        'id': _uuid.v4(),
        'type': 'sync_leave',
        'sessionId': s.sessionId,
        'from': myPeerId,
        'fromName': displayName.value,
        'ts': DateTime.now().millisecondsSinceEpoch,
      },
      cache: false,
    );
  }

  // ───────────────────────── Incoming Encrypted Packet Router ─────────────────────────

  void _onRawMessage(String topic, String body, int timeSec) {
    if (!_initialized || _keyPair == null) return;
    if (timeSec > _lastRelaySyncSec) {
      _lastRelaySyncSec = timeSec;
      unawaited(_prefs?.setInt('$_prefix.lastSyncSec', _lastRelaySyncSec));
    }

    Map<String, dynamic> env;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return;
      env = decoded;
    } catch (_) {
      return;
    }

    final ct = env['ct'] as String?;
    if (ct == null || ct.isEmpty) return;

    // 1. Personal Inbox (incoming encrypted friend request)
    if (topic == keyPair.inboxTopic) {
      final pkB64 = env['pk'] as String?;
      if (pkB64 == null || pkB64.isEmpty) return;
      try {
        final senderPub = PeerCrypto.decodeBase64Url(pkB64);
        if (senderPub.length != 33) return;
        final aesKey = PeerCrypto.deriveSharedAesKey(keyPair.privateKey, senderPub);
        final payload = PeerCrypto.decryptJson(ct, aesKey);
        if (payload == null) return;
        final expectedId = PeerCrypto.peerIdFromPublicKey(senderPub);
        if (payload['from'] != expectedId || expectedId == myPeerId) return;
        _handleInboxPayload(payload, pkB64);
      } catch (_) {}
      return;
    }

    // 2. Private Friend Pair Topic
    final friendId = _topicToFriendId[topic];
    if (friendId == null) return;
    if (env['from'] == myPeerId) return;
    final friend = friendById(friendId);
    if (friend == null) return;

    final payload = PeerCrypto.decryptJson(ct, _aesKeyFor(friend));
    if (payload == null || payload['from'] != friend.peerId) return;

    final id = payload['id'] as String?;
    if (id != null && !_seenIds.add(id)) return;

    _handleFriendPayload(friend, payload);
  }

  void _handleInboxPayload(Map<String, dynamic> payload, String senderPkB64) {
    final id = payload['id'] as String?;
    if (id != null && !_seenIds.add(id)) return;
    if (payload['type'] != 'friend_hello') return;

    final senderId = payload['from'] as String;
    final senderName = ((payload['name'] as String?) ?? 'Friend').trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = friendById(senderId);

    if (existing != null) {
      if (existing.status == PeerFriendStatus.outgoing) {
        // Mutual add: automatically become accepted friends!
        unawaited(acceptFriend(senderId));
      } else if (existing.status == PeerFriendStatus.accepted && senderName.isNotEmpty && senderName != existing.name) {
        _replaceFriend(existing.copyWith(name: senderName, lastSeenMs: now));
        unawaited(_persistFriends());
      }
      return;
    }

    final incoming = PeerFriend(
      peerId: senderId,
      name: senderName.isEmpty ? 'Friend' : senderName,
      publicKeyB64: senderPkB64,
      status: PeerFriendStatus.incoming,
      addedAtMs: now,
      lastSeenMs: now,
    );
    friends.value = [incoming, ...friends.value];
    unawaited(_persistFriends());
    _recomputeUnread();
    _refreshSubscriptions();
  }

  void _handleFriendPayload(PeerFriend friend, Map<String, dynamic> p) {
    final type = p['type'] as String? ?? '';
    final now = DateTime.now().millisecondsSinceEpoch;

    // Any authenticated packet from an accepted friend refreshes their online presence.
    if (friend.status == PeerFriendStatus.accepted) {
      final newName = (p['name'] as String?)?.trim();
      final watching = p.containsKey('watching') ? (p['watching'] as String?) : friend.watchingTitle;
      _replaceFriend(friend.copyWith(
        name: (newName != null && newName.isNotEmpty) ? newName : friend.name,
        lastSeenMs: now,
        watchingTitle: watching,
        clearWatching: p.containsKey('watching') && p['watching'] == null,
      ));
    }

    switch (type) {
      case 'friend_accept':
        final name = (p['name'] as String?)?.trim();
        _replaceFriend(friend.copyWith(
          name: (name != null && name.isNotEmpty) ? name : friend.name,
          status: PeerFriendStatus.accepted,
          lastSeenMs: now,
        ));
        unawaited(_persistFriends());
        _recomputeUnread();
        unawaited(_broadcastPresence());

      case 'friend_remove':
        if (activeSession.value?.friendId == friend.peerId) {
          activeSession.value = null;
        }
        friends.value = [for (final f in friends.value) if (f.peerId != friend.peerId) f];
        _aesCache.remove(friend.peerId);
        unawaited(_persistFriends());
        _recomputeUnread();
        _refreshSubscriptions();

      case 'presence':
        break;

      case 'typing':
        final active = p['active'] == true;
        _typingTimers.remove(friend.peerId)?.cancel();
        final set = Set<String>.from(typingFriends.value);
        if (active) {
          set.add(friend.peerId);
          _typingTimers[friend.peerId] = Timer(const Duration(seconds: 4), () {
            final next = Set<String>.from(typingFriends.value)..remove(friend.peerId);
            typingFriends.value = next;
          });
        } else {
          set.remove(friend.peerId);
        }
        typingFriends.value = set;

      case 'chat_read':
        final upTo = (p['upToTs'] as num?)?.toInt() ?? now;
        final current = Map<String, List<PeerChatMessage>>.from(messages.value);
        final list = current[friend.peerId];
        if (list != null) {
          current[friend.peerId] = [
            for (final m in list)
              if (m.fromPeerId == myPeerId && m.timestampMs <= upTo && !m.read) m.copyWith(read: true) else m,
          ];
          messages.value = current;
          unawaited(_persistMessages());
        }

      case 'chat':
        final text = (p['text'] as String?)?.trim() ?? '';
        if (text.isEmpty) return;
        final msg = PeerChatMessage(
          id: (p['id'] as String?) ?? _uuid.v4(),
          friendId: friend.peerId,
          fromPeerId: friend.peerId,
          text: text,
          timestampMs: (p['ts'] as num?)?.toInt() ?? now,
        );
        // Clear typing indicator on message arrival
        _typingTimers.remove(friend.peerId)?.cancel();
        if (typingFriends.value.contains(friend.peerId)) {
          typingFriends.value = Set<String>.from(typingFriends.value)..remove(friend.peerId);
        }
        final current = Map<String, List<PeerChatMessage>>.from(messages.value);
        final list = <PeerChatMessage>[...(current[friend.peerId] ?? const <PeerChatMessage>[]), msg]
          ..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
        current[friend.peerId] = list;
        messages.value = current;
        unawaited(_persistMessages());

        if (_openChatFriendId == friend.peerId) {
          markChatRead(friend.peerId);
        } else {
          final latest = friendById(friend.peerId) ?? friend;
          _replaceFriend(latest.copyWith(unread: latest.unread + 1));
          unawaited(_persistFriends());
          _recomputeUnread();
          _toastMessages.add((friendName: latest.name, text: text));
        }

      case 'watch_invite':
        final ts = (p['ts'] as num?)?.toInt() ?? now;
        if ((now - ts).abs() > 90000) return; // Ignore stale invites
        final mediaJson = p['media'];
        if (mediaJson is! Map) return;
        final media = decodeMedia(mediaJson.cast<String, dynamic>());
        final invite = PeerWatchInvite(
          id: (p['id'] as String?) ?? _uuid.v4(),
          sessionId: (p['sessionId'] as String?) ?? _uuid.v4(),
          fromPeerId: friend.peerId,
          fromName: (p['fromName'] as String?)?.trim().isNotEmpty == true ? p['fromName'] as String : friend.name,
          media: media,
          season: (p['season'] as num?)?.toInt(),
          episode: (p['episode'] as num?)?.toInt(),
          episodeName: p['episodeName'] as String?,
          positionSeconds: (p['position'] as num?)?.toDouble() ?? 0,
          receivedAtMs: now,
        );
        _appendMessage(
          friend.peerId,
          PeerChatMessage(
            id: 'inv_${invite.id}',
            friendId: friend.peerId,
            fromPeerId: friend.peerId,
            text: 'Asked to watch ${invite.displayTitle} at ${invite.formattedPosition}',
            timestampMs: ts,
            inviteTitle: invite.displayTitle,
            invitePositionSec: invite.positionSeconds,
          ),
        );
        incomingInvite.value = invite;
        _inviteExpiryTimer?.cancel();
        _inviteExpiryTimer = Timer(const Duration(seconds: 60), () {
          if (incomingInvite.value?.id == invite.id) incomingInvite.value = null;
        });

      case 'watch_accept':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        activeSession.value = s.copyWith(phase: PeerSyncPhase.waitingForFriend);
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: PeerSyncAction.pause,
          position: s.targetPositionSec,
          playing: false,
          label: '${friend.name} accepted — waiting to load',
        ));

      case 'watch_decline':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        activeSession.value = null;
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: PeerSyncAction.leave,
          label: '${friend.name} declined the invite',
        ));

      case 'sync_ready':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        final targetPos = (p['position'] as num?)?.toDouble() ?? s.targetPositionSec;
        activeSession.value = s.copyWith(phase: PeerSyncPhase.synced, targetPositionSec: targetPos);
        const goDelay = 550;
        unawaited(sendSyncGo(targetPos, goDelayMs: goDelay));
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: PeerSyncAction.go,
          position: targetPos,
          playing: true,
          goDelayMs: goDelay,
          label: 'Starting together with ${friend.name}',
        ));

      case 'sync_go':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        final targetPos = (p['position'] as num?)?.toDouble() ?? s.targetPositionSec;
        final delay = (p['goDelayMs'] as num?)?.toInt() ?? 450;
        activeSession.value = s.copyWith(phase: PeerSyncPhase.synced, targetPositionSec: targetPos, friendBuffering: false);
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: PeerSyncAction.go,
          position: targetPos,
          playing: true,
          goDelayMs: (delay - 100).clamp(0, 1200),
          label: 'Starting together with ${friend.name}',
        ));

      case 'sync_state':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        final actionName = p['action'] as String? ?? '';
        final action = PeerSyncAction.values.where((a) => a.name == actionName).firstOrNull;
        if (action == null) return;
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: action,
          position: (p['position'] as num?)?.toDouble() ?? 0,
          playing: p['playing'] == true,
          rate: (p['rate'] as num?)?.toDouble() ?? 1.0,
          label: p['label'] as String?,
        ));

      case 'sync_buffering':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        final buf = p['buffering'] == true;
        activeSession.value = s.copyWith(friendBuffering: buf);
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: PeerSyncAction.buffering,
          buffering: buf,
          position: (p['position'] as num?)?.toDouble() ?? 0,
          playing: !buf,
          label: buf ? 'Waiting for ${friend.name} to buffer…' : '${friend.name} is ready',
        ));

      case 'sync_episode':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        final mediaJson = p['media'];
        final media = mediaJson is Map ? decodeMedia(mediaJson.cast<String, dynamic>()) : s.media;
        final season = (p['season'] as num?)?.toInt();
        final episode = (p['episode'] as num?)?.toInt();
        final epName = p['episodeName'] as String?;
        activeSession.value = s.copyWith(
          media: media,
          season: season,
          episode: episode,
          episodeName: epName,
          targetPositionSec: 0,
          phase: PeerSyncPhase.waitingForGo,
          friendBuffering: false,
        );
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: PeerSyncAction.episode,
          media: media,
          season: season,
          episode: episode,
          episodeName: epName,
          label: '${friend.name} switched episode',
        ));

      case 'sync_leave':
        final s = activeSession.value;
        if (s == null || s.sessionId != p['sessionId']) return;
        activeSession.value = null;
        _syncCommands.add(PeerSyncCommand(
          sessionId: s.sessionId,
          friendId: friend.peerId,
          friendName: friend.name,
          action: PeerSyncAction.leave,
          label: '${friend.name} left the watch session',
        ));
    }
  }
}
