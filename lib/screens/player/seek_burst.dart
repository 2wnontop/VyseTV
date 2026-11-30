// VyseTV. A run of skips as the video engine gets it, and a picture that does not come back after
// a seek.
//
// Every press used to go straight to the engine as its own exact seek: ten taps on a skip button
// were ten seeks, and a TV remote's Right held down sent one on every key repeat (about twenty a
// second). Each seek flushes the video decoder (Media3 resets its renderers and releases its
// AudioTrack on every flush; mpv flushes MediaCodec), cancels the piece being fetched and, on an
// mpv fMP4 stream, reopens the whole stream. Testers: "if you skip too much or fast forward
// multiple times, and same with rewind, the player gets stuck at a black screen".
//
// Good players do it the way [SeekBurst] does: the bar follows every press at once, and the
// engine gets one seek, to where the presses ended, once they pause (Kodi after 750 ms, Jellyfin's
// Android TV app after 800 ms, Media3's own time bar after 1 s). Here the first press of a run
// still goes at once, so a single skip is as quick as before.
import 'dart:async';

/// Hands the engine one seek at a time, the newest target winning.
///
/// - A press while nothing is moving goes to the engine at once.
/// - Presses that follow while that seek is still on its way, or within [quiet] of the press
///   before, only move the target (the caller shows it on the bar).
/// - Once the presses have paused for [quiet], and the seek before has landed ([landed]: the
///   engine showed its first frame there) or [settleCap] has gone by, the newest target goes,
///   once.
class SeekBurst {
  SeekBurst(this._send, {this.quiet = const Duration(milliseconds: 500), this.settleCap = const Duration(seconds: 3)});

  final void Function(Duration to) _send;

  /// How long the presses must pause before the target they ended on goes.
  final Duration quiet;

  /// How long a seek may take to land before the next one goes anyway.
  final Duration settleCap;

  Duration? _pending; // where the presses are now, not yet handed over
  Duration? _sent; // the last target handed over
  bool _inFlight = false; // handed over and not landed yet
  Timer? _pressing; // runs for [quiet] after each press
  Timer? _landing; // runs for [settleCap] after each seek handed over

  /// Where the presses have got to and the engine has not been sent yet; null when nothing waits.
  Duration? get pending => _pending;

  /// A seek was handed over and the engine has not shown its first frame there yet.
  bool get inFlight => _inFlight;

  /// A seek to [to] is asked for (a skip, a key, the bar, a chapter).
  void request(Duration to) {
    final calm = !_inFlight && _pending == null && _pressing == null;
    _pressing?.cancel();
    _pressing = Timer(quiet, () {
      _pressing = null;
      _check();
    });
    if (calm) return _go(to);
    _pending = to;
  }

  /// The engine has shown its first frame since the last seek it was handed (mpv's
  /// playback-restart; Media3's first rendered frame, which it says the same way).
  void landed() {
    if (!_inFlight) return;
    _inFlight = false;
    _landing?.cancel();
    _landing = null;
    _check();
  }

  /// A new video, or the page is going: nothing waits any more.
  void cancel() {
    _pressing?.cancel();
    _landing?.cancel();
    _pressing = _landing = null;
    _pending = _sent = null;
    _inFlight = false;
  }

  void _check() {
    final to = _pending;
    if (to == null || _pressing != null || _inFlight) return;
    _pending = null;
    // (the presses came back to where the engine already went)
    if (to == _sent) return;
    _go(to);
  }

  void _go(Duration to) {
    _inFlight = true;
    _sent = to;
    _landing?.cancel();
    _landing = Timer(settleCap, () {
      _landing = null;
      _inFlight = false;
      _check();
    });
    _send(to);
  }
}

/// After a seek reaches the engine, waits for the engine's first frame there.
///
/// A seek can leave a TV's or a phone's video decoder hung: it takes the video and gives back
/// nothing, and the screen stays black (mpv-android #147 on Amlogic boxes; androidx/media#894 and
/// #1984 on Fire TV). The picture is taken to be stuck once, for [after], [stuckNow] has said so
/// (the player is playing, not loading, the video waits in its buffer past the seek, and the clock
/// has not moved on) with no frame since the seek ([frame]). It is then sought again just before
/// the same spot, which flushes the decoder; if that brings nothing either, the video is opened
/// again there ([reopen]), which gives it a new decoder. Then the watch gives up.
class FrozenPictureWatch {
  FrozenPictureWatch({
    required this.stuckNow,
    required this.reseek,
    required this.reopen,
    this.after = const Duration(seconds: 5),
    this.tick = const Duration(seconds: 1),
    this.limit = const Duration(seconds: 60),
  });

  /// Whether this moment counts toward a stuck picture, for a seek to the given spot.
  final bool Function(Duration to) stuckNow;

  /// Seeks the engine (only the engine) to the given spot again.
  final void Function(Duration at) reseek;

  /// Opens the video again at the given spot.
  final void Function(Duration at) reopen;

  /// How long the picture may be stuck before something is done.
  final Duration after;
  final Duration tick;

  /// How long one seek is watched at most (an engine that never says it showed a frame is not
  /// watched for ever).
  final Duration limit;

  /// How far before the spot the second seek goes: never the very spot the engine is at (Media3
  /// does nothing for a seek to where it already is, and so flushes nothing).
  static const nudge = Duration(milliseconds: 250);

  Duration? _to;
  int _tries = 0;
  Duration _stuck = Duration.zero;
  Duration _age = Duration.zero;
  Timer? _timer;
  bool _recovering = false;

  /// How many times the picture has been brought back for the seek being watched (0, 1 or 2).
  int get tries => _tries;

  /// Whether a seek is being watched.
  bool get watching => _to != null;

  /// A seek to [to] went to the engine.
  void sent(Duration to) {
    _to = to;
    _stuck = Duration.zero;
    _age = Duration.zero;
    if (!_recovering) _tries = 0;
    _timer ??= Timer.periodic(tick, (_) => _check());
  }

  /// The engine showed a frame: the picture is back.
  void frame() => stop();

  /// Nothing to watch any more (a new video, the page is going).
  void stop() {
    _timer?.cancel();
    _timer = null;
    _to = null;
    _tries = 0;
    _stuck = Duration.zero;
    _age = Duration.zero;
  }

  void _check() {
    final to = _to;
    if (to == null) return stop();
    _age += tick;
    if (_age > limit) return stop();
    if (!stuckNow(to)) return;
    _stuck += tick;
    if (_stuck < after) return;
    _stuck = Duration.zero;
    _tries++;
    _recovering = true;
    try {
      if (_tries == 1) {
        reseek(to > nudge ? to - nudge : Duration.zero);
      } else if (_tries == 2) {
        reopen(to);
      } else {
        stop();
      }
    } finally {
      _recovering = false;
    }
  }
}
