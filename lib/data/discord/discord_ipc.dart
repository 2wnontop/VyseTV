// Discord's local RPC, the way its desktop app takes Rich Presence: frames over a named pipe
// (Windows) or a Unix socket (macOS, Linux), each an 8-byte header (op and length, little-endian)
// and a JSON body. Plain dart:io, no plugin.
//
// Only what a status needs: the handshake with the application's id, SET_ACTIVITY, and PING.
// Discord answers every frame it is sent, so the pipe is used one request at a time: a frame
// goes out, its answer is read. Nothing here ever throws past [DiscordRpc]: a Discord that is
// not running, quits or answers strangely is a closed connection, tried again later.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The kinds of frame.
abstract final class DiscordOp {
  static const handshake = 0;
  static const frame = 1;
  static const close = 2;
  static const ping = 3;
  static const pong = 4;
}

/// One frame read off the pipe.
class DiscordFrame {
  const DiscordFrame(this.op, this.body);
  final int op;
  final Map<String, dynamic> body;

  @override
  String toString() => 'DiscordFrame($op, $body)';
}

/// The bytes of a frame: op and length (little-endian), then the JSON.
Uint8List encodeDiscordFrame(int op, Map<String, dynamic> body) {
  final json = utf8.encode(jsonEncode(body));
  final out = Uint8List(8 + json.length);
  ByteData.sublistView(out)
    ..setUint32(0, op, Endian.little)
    ..setUint32(4, json.length, Endian.little);
  out.setRange(8, out.length, json);
  return out;
}

/// A frame's op and the length of its body, from its first eight bytes.
(int, int) decodeDiscordHeader(List<int> header) {
  final b = ByteData.sublistView(Uint8List.fromList(header.sublist(0, 8)));
  return (b.getUint32(0, Endian.little), b.getUint32(4, Endian.little));
}

/// Discord's end of the connection went away, or said something we can't use.
class DiscordClosed implements Exception {
  const DiscordClosed(this.reason, {this.code});
  final String reason;
  final int? code;

  @override
  String toString() => 'DiscordClosed(${code ?? '-'}: $reason)';
}

/// Discord refused a command (bad payload and the like). The connection stays open.
class DiscordRefused implements Exception {
  const DiscordRefused(this.code, this.message);
  final int code;
  final String message;

  @override
  String toString() => 'DiscordRefused($code: $message)';
}

/// The bytes going both ways: a pipe on Windows, a socket elsewhere, a stand-in in tests.
abstract class DiscordPipe {
  Future<void> write(Uint8List bytes);

  /// Exactly [n] bytes; [DiscordClosed] once the other end has gone.
  Future<Uint8List> read(int n);

  Future<void> close();
}

/// Where Discord listens on this computer, in the order to try.
List<String> discordEndpoints({required bool windows, Map<String, String> env = const {}}) {
  // (\\?\pipe\..., as Discord writes it: dart:io takes \\.\pipe\... for a network path and
  // never finds it)
  if (windows) return [for (var i = 0; i < 10; i++) '\\\\?\\pipe\\discord-ipc-$i'];
  final bases = <String>[];
  for (final k in const ['XDG_RUNTIME_DIR', 'TMPDIR', 'TMP', 'TEMP']) {
    final v = env[k];
    if (v != null && v.isNotEmpty) bases.add(v.endsWith('/') && v.length > 1 ? v.substring(0, v.length - 1) : v);
  }
  bases.add('/tmp');
  // Discord itself, then the sandboxed builds one folder deeper (Flatpak, Snap, Vesktop's Flatpak)
  const deeper = [
    '',
    '/app/com.discordapp.Discord',
    '/app/com.discordapp.DiscordCanary',
    '/app/com.discordapp.DiscordPTB',
    '/snap.discord',
    '/snap.discord-canary',
    '/.flatpak/dev.vencord.Vesktop/xdg-run',
  ];
  final out = <String>[];
  for (var i = 0; i < 10; i++) {
    for (final base in bases) {
      for (final d in deeper) {
        final p = '$base$d/discord-ipc-$i';
        if (!out.contains(p)) out.add(p);
      }
    }
  }
  return out;
}

/// Opens the first endpoint Discord answers on, or null when it isn't running.
typedef DiscordOpener = Future<DiscordPipe?> Function();

Future<DiscordPipe?> openDiscordPipe() async {
  final windows = Platform.isWindows;
  for (final path in discordEndpoints(windows: windows, env: Platform.environment)) {
    try {
      if (windows) {
        // (CreateFile on a pipe that exists; it can't make one, so a missing pipe fails at once)
        final f = await File(path).open(mode: FileMode.append);
        return FileDiscordPipe(f);
      }
      if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.unixDomainSock) continue;
      final s = await Socket.connect(InternetAddress(path, type: InternetAddressType.unix), 0, timeout: const Duration(seconds: 2));
      return SocketDiscordPipe(s);
    } catch (_) {
      // not this one
    }
  }
  return null;
}

/// Windows: the named pipe as a file, one operation at a time (dart:io runs each on its own
/// worker thread, so a slow answer never holds up the app).
class FileDiscordPipe implements DiscordPipe {
  FileDiscordPipe(this._f);
  final RandomAccessFile _f;
  bool _closed = false;

  @override
  Future<void> write(Uint8List bytes) async {
    if (_closed) throw const DiscordClosed('closed');
    try {
      await _f.writeFrom(bytes);
    } on FileSystemException catch (e) {
      throw DiscordClosed('write: ${e.osError?.message ?? e.message}');
    }
  }

  @override
  Future<Uint8List> read(int n) async {
    final out = BytesBuilder(copy: false);
    while (out.length < n) {
      if (_closed) throw const DiscordClosed('closed');
      final Uint8List chunk;
      try {
        chunk = await _f.read(n - out.length);
      } on FileSystemException catch (e) {
        throw DiscordClosed('read: ${e.osError?.message ?? e.message}');
      }
      if (chunk.isEmpty) throw const DiscordClosed('pipe ended');
      out.add(chunk);
    }
    return out.takeBytes();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _f.close();
    } catch (_) {}
  }
}

/// A Unix socket (or any byte stream): what arrives is kept until it is read.
class SocketDiscordPipe implements DiscordPipe {
  SocketDiscordPipe(this._socket) {
    _sub = _socket.listen(_add, onError: (Object _) => _end(), onDone: _end, cancelOnError: true);
  }

  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final _buffer = BytesBuilder(copy: false);
  int _want = 0;
  Completer<Uint8List>? _waiting;
  bool _ended = false;

  void _add(Uint8List data) {
    _buffer.add(data);
    _serve();
  }

  void _end() {
    _ended = true;
    final w = _waiting;
    _waiting = null;
    if (w != null && !w.isCompleted) w.completeError(const DiscordClosed('socket ended'));
  }

  void _serve() {
    final w = _waiting;
    if (w == null || _buffer.length < _want) return;
    final all = _buffer.takeBytes();
    _buffer.add(Uint8List.sublistView(all, _want));
    _waiting = null;
    w.complete(Uint8List.fromList(Uint8List.sublistView(all, 0, _want)));
  }

  @override
  Future<Uint8List> read(int n) {
    if (_waiting != null) return Future.error(StateError('one read at a time'));
    if (_buffer.length < n && _ended) return Future.error(const DiscordClosed('socket ended'));
    final c = _waiting = Completer<Uint8List>();
    _want = n;
    _serve();
    return c.future;
  }

  @override
  Future<void> write(Uint8List bytes) async {
    if (_ended) throw const DiscordClosed('socket ended');
    try {
      _socket.add(bytes);
      await _socket.flush();
    } catch (e) {
      throw DiscordClosed('write: $e');
    }
  }

  @override
  Future<void> close() async {
    _ended = true;
    try {
      await _sub.cancel();
      _socket.destroy();
    } catch (_) {}
  }
}

/// One connection to Discord: the handshake, then commands one at a time.
class DiscordRpc {
  DiscordRpc._(this._pipe, this.timeout);

  final DiscordPipe _pipe;
  final Duration timeout;
  bool _open = true;
  int _nonce = 0;

  /// Commands wait their turn: the pipe carries one request and its answer at a time.
  Future<void> _queue = Future.value();

  bool get isOpen => _open;

  /// Opens a pipe with [open] and shakes hands as application [clientId]. Null when Discord
  /// isn't running or won't have us (a wrong id is closed with code 4000).
  static Future<DiscordRpc?> connect(String clientId, {DiscordOpener open = openDiscordPipe, Duration timeout = const Duration(seconds: 6)}) async {
    final DiscordPipe? pipe;
    try {
      pipe = await open();
    } catch (_) {
      return null;
    }
    if (pipe == null) return null;
    final rpc = DiscordRpc._(pipe, timeout);
    try {
      await pipe.write(encodeDiscordFrame(DiscordOp.handshake, {'v': 1, 'client_id': clientId}));
      final ready = await rpc._readAnswer(null).timeout(timeout);
      if (ready['evt'] != 'READY') throw DiscordClosed('no READY: ${ready['evt']}');
      return rpc;
    } catch (_) {
      await rpc.close();
      return null;
    }
  }

  /// Reads frames until the answer: the first FRAME after a handshake ([nonce] null), else the
  /// FRAME carrying [nonce]. PINGs are answered on the way.
  Future<Map<String, dynamic>> _readAnswer(String? nonce) async {
    while (true) {
      final f = await _readFrame();
      switch (f.op) {
        case DiscordOp.ping:
          await _pipe.write(encodeDiscordFrame(DiscordOp.pong, f.body));
        case DiscordOp.close:
          _open = false;
          throw DiscordClosed('${f.body['message'] ?? 'closed by Discord'}', code: (f.body['code'] as num?)?.toInt());
        case DiscordOp.frame:
          if (nonce == null || f.body['nonce'] == nonce) return f.body;
        default:
          // (a PONG, or something newer: not the answer)
      }
    }
  }

  Future<DiscordFrame> _readFrame() async {
    final (op, length) = decodeDiscordHeader(await _pipe.read(8));
    if (length > 1 << 20) throw const DiscordClosed('frame too large');
    final body = length == 0 ? Uint8List(0) : await _pipe.read(length);
    Object? json;
    try {
      json = body.isEmpty ? const <String, dynamic>{} : jsonDecode(utf8.decode(body));
    } catch (_) {
      throw const DiscordClosed('unreadable frame');
    }
    return DiscordFrame(op, json is Map<String, dynamic> ? json : <String, dynamic>{});
  }

  /// Sends a command and waits for its answer. [DiscordRefused] when Discord said no to it,
  /// [DiscordClosed] when the connection is gone (it is then closed here too).
  Future<Map<String, dynamic>> command(String cmd, Map<String, dynamic> args) {
    final done = Completer<Map<String, dynamic>>();
    _queue = _queue.then((_) async {
      if (!_open) {
        done.completeError(const DiscordClosed('closed'));
        return;
      }
      final nonce = '${DateTime.now().microsecondsSinceEpoch}-${_nonce++}';
      try {
        await _pipe.write(encodeDiscordFrame(DiscordOp.frame, {'cmd': cmd, 'args': args, 'nonce': nonce}));
        final answer = await _readAnswer(nonce).timeout(timeout);
        if (answer['evt'] == 'ERROR') {
          final data = answer['data'];
          final code = data is Map ? (data['code'] as num?)?.toInt() ?? 0 : 0;
          final message = data is Map ? '${data['message'] ?? ''}' : '';
          done.completeError(DiscordRefused(code, message));
        } else {
          done.complete(answer);
        }
      } catch (e) {
        await close();
        done.completeError(e is DiscordClosed ? e : DiscordClosed('$e'));
      }
    });
    return done.future;
  }

  /// What shows on the profile; null clears it.
  Future<void> setActivity(Map<String, dynamic>? activity, {int? pid}) => command('SET_ACTIVITY', {'pid': pid ?? _pid, 'activity': activity});

  static int get _pid {
    try {
      return pid;
    } catch (_) {
      return 0;
    }
  }

  Future<void> close() async {
    _open = false;
    await _pipe.close();
  }
}
