// Your Discord status from VyseTV (desktop only): what you watch, listen to and read, the part
// of the app you're in, and a public Party you're in. It keeps itself up to date quietly:
// connects when the Discord app is there (also when Discord starts or restarts later), sends
// only real changes (a new title, episode, song or chapter, pause and play, a seek), at most one
// update every few seconds (Discord takes 5 per 20 s), and lets the timestamps run the progress
// bars in between. Nothing here is ever shown to you as an error.
//
// What each state says: discord_activity.dart. Settings > Account > Discord has its switches.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../app_settings.dart';
import '../audiobooks/audiobook_player.dart';
import '../music/music_player.dart';
import '../party/rooms.dart';
import '../party/voice.dart';
import '../playback/audio_focus.dart';
import 'discord_activity.dart';
import 'discord_ipc.dart';
import 'discord_status.dart';

/// Opens a connection to Discord (DiscordRpc.connect; a stand-in in tests).
typedef DiscordConnect = Future<DiscordRpc?> Function();

class DiscordPresence {
  DiscordPresence({
    required this.snapshot,
    required this.changes,
    required this.on,
    required this.titles,
    DiscordConnect? connect,
    DateTime Function()? now,
    ValueNotifier<bool>? linked,
    this.gap = const Duration(seconds: 4),
    this.retry = const Duration(seconds: 15),
    this.tick = const Duration(seconds: 10),
    this.settle = const Duration(milliseconds: 300),
  })  : _connect = connect ?? (() => DiscordRpc.connect(VyseDiscord.clientId)),
        _now = now ?? (() => clock.now()),
        linked = linked ?? ValueNotifier<bool>(false);

  /// What is on right now.
  final PresenceSnapshot Function() snapshot;

  /// Fires when any of it may have changed.
  final Listenable changes;

  /// Show on Discord, and Show titles (Settings).
  final ValueListenable<bool> on;
  final ValueListenable<bool> titles;

  /// Whether Discord is connected (Settings says so under the switch).
  final ValueNotifier<bool> linked;

  /// The least time between two updates (Discord takes 5 every 20 seconds).
  final Duration gap;

  /// How often to look for Discord again while it isn't there.
  final Duration retry;

  /// How often the state is looked at anyway (a seek in a song, a pause that has gone on long).
  final Duration tick;

  /// Changes in a burst are sent as one.
  final Duration settle;

  final DiscordConnect _connect;
  final DateTime Function() _now;

  DiscordRpc? _rpc;
  bool _started = false;
  bool _connecting = false;
  bool _busy = false;

  /// This Discord refused the full activity once: only the older fields from then on.
  bool _basic = false;

  Map<String, dynamic>? _want;
  Map<String, dynamic>? _sent;
  DateTime _lastSend = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _settleTimer, _gapTimer, _retryTimer, _tickTimer;

  /// The activity last sent (null: none showing). For tests and Settings.
  Map<String, dynamic>? get shown => _sent;

  void start() {
    if (_started) return;
    _started = true;
    changes.addListener(_changed);
    on.addListener(_changed);
    titles.addListener(_changed);
    _tickTimer = Timer.periodic(tick, (_) => _recompute());
    _recompute();
  }

  /// Clears the status and lets go of Discord.
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    changes.removeListener(_changed);
    on.removeListener(_changed);
    titles.removeListener(_changed);
    for (final t in [_settleTimer, _gapTimer, _retryTimer, _tickTimer]) {
      t?.cancel();
    }
    final rpc = _rpc;
    _rpc = null;
    linked.value = false;
    if (rpc == null) return;
    try {
      if (_sent != null && rpc.isOpen) await rpc.setActivity(null);
    } catch (_) {}
    _sent = null;
    await rpc.close();
  }

  void _changed() {
    _settleTimer?.cancel();
    _settleTimer = Timer(settle, _recompute);
  }

  void _recompute() {
    if (!_started) return;
    Map<String, dynamic>? want;
    if (on.value) {
      try {
        want = discordActivity(snapshot(), titles: titles.value, now: _now());
      } catch (_) {
        want = null; // (something on screen we couldn't read: nothing rather than nonsense)
      }
    }
    _want = want;
    _pump();
  }

  void _pump() {
    if (!_started || _busy) return;
    final rpc = _rpc;
    if (rpc == null || !rpc.isOpen) {
      if (rpc != null) _lost();
      if (on.value) _connectSoon();
      return;
    }
    if (!on.value) {
      // switched off: the status goes, and so does the connection
      _busy = true;
      unawaited(() async {
        try {
          if (_sent != null) await rpc.setActivity(null);
        } catch (_) {}
        await rpc.close();
        _rpc = null;
        _sent = null;
        linked.value = false;
        _busy = false;
      }());
      return;
    }
    final want = _want;
    if (sameDiscordActivity(want, _sent)) return;
    final wait = _lastSend.add(gap).difference(_now());
    if (wait > Duration.zero) {
      _gapTimer?.cancel();
      _gapTimer = Timer(wait, _pump);
      return;
    }
    _busy = true;
    unawaited(_send(rpc, want));
  }

  Future<void> _send(DiscordRpc rpc, Map<String, dynamic>? want) async {
    try {
      await rpc.setActivity(want == null ? null : (_basic ? basicDiscordActivity(want) : want));
      _sent = want;
    } on DiscordRefused {
      if (!_basic && want != null) {
        // an older Discord, without the newer fields: once more with the ones it knows
        _basic = true;
        try {
          await rpc.setActivity(basicDiscordActivity(want));
        } catch (_) {}
      }
      _sent = want; // (refused or not, not sent again until it changes)
    } catch (_) {
      _lost();
    } finally {
      _lastSend = _now();
      _busy = false;
    }
    _pump(); // (something newer may have come in meanwhile)
  }

  void _lost() {
    final rpc = _rpc;
    _rpc = null;
    _sent = null;
    linked.value = false;
    if (rpc != null) unawaited(rpc.close());
  }

  void _connectSoon() {
    if (!_started || _connecting || (_retryTimer?.isActive ?? false)) return;
    _connecting = true;
    unawaited(_tryConnect());
  }

  Future<void> _tryConnect() async {
    DiscordRpc? rpc;
    try {
      rpc = await _connect();
    } catch (_) {}
    _connecting = false;
    if (!_started || !on.value) {
      await rpc?.close();
      return;
    }
    if (rpc == null) {
      _retryTimer = Timer(retry, _pump); // Discord isn't open (yet)
      return;
    }
    _rpc = rpc;
    _sent = null; // a fresh connection shows nothing until told
    linked.value = true;
    _pump();
  }

  // ───────── the app's own ─────────

  static DiscordPresence? _app;

  /// Whether the app's status is connected to Discord (Settings > Account > Discord).
  static final connected = ValueNotifier<bool>(false);

  /// Starts VyseTV's status for this run. Desktop only: anywhere else nothing is made at all.
  static void startForApp() {
    if (!DiscordStatus.here || _app != null) return;
    // (never from a test run, which may say it is Windows: the real Discord on that computer
    // would get the test's status)
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    final inputs = _AppInputs();
    _app = DiscordPresence(
      snapshot: inputs.read,
      changes: inputs.changes,
      on: AppSettings.discord,
      titles: AppSettings.discordTitles,
      linked: connected,
    )..start();
  }
}

/// Two activities say the same, give or take a few seconds of clock (a bar that runs on as it
/// should is not a change; a seek is).
bool sameDiscordActivity(Map<String, dynamic>? a, Map<String, dynamic>? b, {int slackMs = 3000}) {
  if (a == null || b == null) return a == null && b == null;
  final ta = a['timestamps'], tb = b['timestamps'];
  final ra = Map<String, dynamic>.of(a)..remove('timestamps');
  final rb = Map<String, dynamic>.of(b)..remove('timestamps');
  if (jsonEncode(ra) != jsonEncode(rb)) return false;
  if (ta is! Map || tb is! Map) return ta == null && tb == null;
  for (final k in const ['start', 'end']) {
    final x = ta[k], y = tb[k];
    if ((x == null) != (y == null)) return false;
    if (x is num && y is num && (x - y).abs() > slackMs) return false;
  }
  return true;
}

/// Reads what is on from the app's own players and Party, and the pages' reports.
class _AppInputs {
  final _started = clock.now();
  final _music = MusicPlayer.instance;
  final _books = AudiobookPlayer.instance;

  late final Listenable changes = Listenable.merge([
    DiscordStatus.changes,
    _music,
    _books,
    AudioFocus.owner,
    Rooms.mine,
    Voice.state,
    Voice.inCall,
  ]);

  // how long a song or a book has been paused, and the voice call going on
  Object? _songKey, _bookKey;
  DateTime? _songPaused, _bookPaused, _callSince;

  PresenceSnapshot read() {
    final now = clock.now();
    final owner = AudioFocus.owner.value;
    final song = identical(owner, _books) ? null : _song(now);
    final book = identical(owner, _music) ? null : _book(now);
    return PresenceSnapshot(
      started: _started,
      section: DiscordStatus.section.value,
      inSettings: DiscordStatus.inSettings.value,
      video: DiscordStatus.video.value,
      channel: DiscordStatus.channel.value,
      reading: DiscordStatus.reading.value,
      song: song,
      book: book,
      party: _party(now),
    );
  }

  NowSong? _song(DateTime now) {
    final t = _music.current;
    if (t == null) {
      _songKey = null;
      return null;
    }
    // (while the next song loads it is neither: not "Paused")
    final paused = !_music.playing && !_music.buffering && !_music.resolving;
    final key = '${t.id}#${_music.index}';
    if (key != _songKey) {
      _songKey = key;
      _songPaused = null;
    }
    if (!paused) {
      _songPaused = null;
    } else {
      _songPaused ??= now;
    }
    return NowSong(
      title: t.title,
      artist: t.artist,
      album: t.album,
      image: discordImage(t.coverUrl),
      position: _music.position.value,
      duration: _music.duration.value,
      paused: paused,
      pausedAt: _songPaused,
      at: now,
    );
  }

  NowBook? _book(DateTime now) {
    final b = _books.book;
    if (b == null) {
      _bookKey = null;
      return null;
    }
    final paused = !_books.playing && !_books.buffering && !_books.loading;
    final key = '${b.uuid}#${_books.chapter}';
    if (key != _bookKey) {
      _bookKey = key;
      _bookPaused = null;
    }
    if (!paused) {
      _bookPaused = null;
    } else {
      _bookPaused ??= now;
    }
    return NowBook(
      title: b.title,
      author: b.author,
      image: discordImage(b.coverImage),
      chapter: _books.chapter,
      chapters: _books.chapters.length,
      chapterTitle: _books.currentChapter?.title,
      position: _books.position.value,
      duration: _books.duration.value,
      paused: paused,
      pausedAt: _bookPaused,
      at: now,
    );
  }

  NowParty? _party(DateTime now) {
    final inCall = Voice.state.value == VoiceState.on;
    if (!inCall) _callSince = null;
    final p = discordParty(Rooms.mine.value, inCall: inCall, callSize: Voice.inCall.value.length, since: _callSince ?? now);
    if (p != null && inCall) _callSince ??= now;
    return p;
  }
}

/// Your room for the status, only when it is a public one: a private room gives nothing at all
/// (not its name, its size, nor that you're in a call).
NowParty? discordParty(PartyRoom? room, {required bool inCall, int callSize = 0, DateTime? since}) {
  if (room == null || room.private) return null;
  return NowParty(
    id: room.id,
    name: room.name,
    members: room.size,
    limit: room.limit,
    inCall: inCall ? math.max(1, callSize) : 0,
    since: inCall ? since : null,
  );
}
