import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/nav.dart' show rootNavigatorKey;
import '../data/app_settings.dart';
import '../widgets/common.dart' show showToast;
import 'dpad_navigator.dart' show observeSimulatedKeyEvent;
import 'input_mode_tracker.dart';

/// Canonical gamepad buttons reported by the native `vyse/gamepad` platform bridges
/// (macOS/iOS GameController, Windows XInput + HID, Linux joystick, Android MotionEvent).
enum GamepadButton {
  up,
  down,
  left,
  right,
  a,
  b,
  x,
  y,
  lb,
  rb,
  lt,
  rt,
  start,
  select;

  static GamepadButton? fromWire(String? raw) => switch (raw) {
        'up' => GamepadButton.up,
        'down' => GamepadButton.down,
        'left' => GamepadButton.left,
        'right' => GamepadButton.right,
        'a' => GamepadButton.a,
        'b' => GamepadButton.b,
        'x' => GamepadButton.x,
        'y' => GamepadButton.y,
        'lb' => GamepadButton.lb,
        'rb' => GamepadButton.rb,
        'lt' => GamepadButton.lt,
        'rt' => GamepadButton.rt,
        'start' => GamepadButton.start,
        'select' => GamepadButton.select,
        _ => null,
      };

  bool get isDirection => this == up || this == down || this == left || this == right;

  bool get repeatable => isDirection || this == lt || this == rt;

  GamepadButton? get opposite => switch (this) {
        up => down,
        down => up,
        left => right,
        right => left,
        _ => null,
      };
}

/// Converts raw analog stick coordinates (`x` in `[-1, 1]`, `y` in `[-1, 1]` where `+y` is up)
/// into glitch-free cardinal directions using deadzone hysteresis and dominant-axis locking.
class GamepadStickMapper {
  GamepadStickMapper({this.engageThreshold = 0.55, this.releaseThreshold = 0.35});

  final double engageThreshold;
  final double releaseThreshold;

  GamepadButton? _active;
  GamepadButton? get active => _active;

  /// Updates the stick position and returns `(released, pressed)` transitions.
  (GamepadButton? released, GamepadButton? pressed) update(double x, double y) {
    final ax = x.abs();
    final ay = y.abs();
    final prev = _active;

    if (prev != null) {
      final stillHeld = switch (prev) {
        GamepadButton.right => x >= releaseThreshold && ax >= ay * 0.7,
        GamepadButton.left => x <= -releaseThreshold && ax >= ay * 0.7,
        GamepadButton.up => y >= releaseThreshold && ay >= ax * 0.7,
        GamepadButton.down => y <= -releaseThreshold && ay >= ax * 0.7,
        _ => false,
      };
      if (stillHeld) return (null, null);
    }

    GamepadButton? next;
    if (ax >= engageThreshold || ay >= engageThreshold) {
      if (ax >= ay) {
        next = x > 0 ? GamepadButton.right : GamepadButton.left;
      } else {
        next = y > 0 ? GamepadButton.up : GamepadButton.down;
      }
    }

    if (next == prev) return (null, null);
    _active = next;
    return (prev, next);
  }

  GamepadButton? reset() {
    final prev = _active;
    _active = null;
    return prev;
  }
}

/// Bridges Xbox One / Series, PlayStation 4 / 5, Switch Pro, and generic controllers into
/// VyseTV's D-pad focus engine and media transport shortcuts without glitches or stuck repeats.
class GamepadService with WidgetsBindingObserver {
  GamepadService._();
  static final instance = GamepadService._();

  static const channel = MethodChannel('vyse/gamepad');

  static const initialRepeatDelay = Duration(milliseconds: 360);
  static const repeatInterval = Duration(milliseconds: 95);

  /// Name of the currently connected controller, if any.
  final connectedController = ValueNotifier<String?>(null);

  final _pressed = <GamepadButton>{};
  final _repeatTimers = <GamepadButton, Timer>{};
  final _stick = GamepadStickMapper();

  bool _attached = false;
  bool _dispatching = false;
  void Function(KeyEvent event)? _testDispatcher;

  /// Replaces the low-level key dispatcher in unit/widget tests.
  @visibleForTesting
  void setTestDispatcher(void Function(KeyEvent event)? dispatcher) => _testDispatcher = dispatcher;

  @visibleForTesting
  Set<GamepadButton> get pressedButtons => Set.unmodifiable(_pressed);

  static (PhysicalKeyboardKey, LogicalKeyboardKey) keyMappingFor(GamepadButton button) => switch (button) {
        GamepadButton.up => (PhysicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp),
        GamepadButton.down => (PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown),
        GamepadButton.left => (PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft),
        GamepadButton.right => (PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight),
        GamepadButton.a => (PhysicalKeyboardKey.gameButtonA, LogicalKeyboardKey.gameButtonA),
        GamepadButton.b => (PhysicalKeyboardKey.gameButtonB, LogicalKeyboardKey.gameButtonB),
        GamepadButton.x => (PhysicalKeyboardKey.gameButtonX, LogicalKeyboardKey.gameButtonX),
        GamepadButton.y => (PhysicalKeyboardKey.mediaPlayPause, LogicalKeyboardKey.mediaPlayPause),
        GamepadButton.start => (PhysicalKeyboardKey.mediaPlayPause, LogicalKeyboardKey.mediaPlayPause),
        GamepadButton.select => (PhysicalKeyboardKey.contextMenu, LogicalKeyboardKey.contextMenu),
        GamepadButton.lb => (PhysicalKeyboardKey.mediaTrackPrevious, LogicalKeyboardKey.mediaTrackPrevious),
        GamepadButton.rb => (PhysicalKeyboardKey.mediaTrackNext, LogicalKeyboardKey.mediaTrackNext),
        GamepadButton.lt => (PhysicalKeyboardKey.mediaRewind, LogicalKeyboardKey.mediaRewind),
        GamepadButton.rt => (PhysicalKeyboardKey.mediaFastForward, LogicalKeyboardKey.mediaFastForward),
      };

  void attach() {
    if (_attached) return;
    _attached = true;
    channel.setMethodCallHandler(_onChannelCall);
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_translateHardwareGamepadKey);
    AppSettings.gameController.addListener(_onSettingChanged);
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    releaseAll();
    channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_translateHardwareGamepadKey);
    AppSettings.gameController.removeListener(_onSettingChanged);
  }

  void _onSettingChanged() {
    if (!AppSettings.gameController.value) releaseAll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      releaseAll();
    }
  }

  Future<void> _onChannelCall(MethodCall call) async {
    switch (call.method) {
      case 'event':
        final args = call.arguments;
        if (args is Map) {
          final button = GamepadButton.fromWire(args['button'] as String?);
          final down = args['down'] == true;
          if (button != null) handleButton(button, down: down);
        }
      case 'stick':
        final args = call.arguments;
        if (args is Map) {
          final x = (args['x'] as num?)?.toDouble() ?? 0;
          final y = (args['y'] as num?)?.toDouble() ?? 0;
          handleStick(x, y);
        }
      case 'reset':
        releaseAll();
      case 'connection':
        final args = call.arguments;
        if (args is Map) {
          final connected = args['connected'] == true;
          final name = (args['name'] as String?)?.trim();
          if (!connected) {
            releaseAll();
            connectedController.value = null;
          } else {
            connectedController.value = (name != null && name.isNotEmpty) ? name : 'Game Controller';
          }
          _notifyConnection(connected: connected, name: name);
        }
    }
  }

  void _notifyConnection({required bool connected, String? name}) {
    if (!AppSettings.gameController.value) return;
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final label = (name != null && name.isNotEmpty) ? name : 'Game controller';
    showToast(
      ctx,
      Text(connected ? '$label connected' : '$label disconnected', style: const TextStyle(fontSize: 13)),
      icon: Icons.sports_esports_rounded,
    );
  }

  /// Translates raw Android/TV hardware gamepad keys that Flutter delivers directly to
  /// [HardwareKeyboard] (L1/R1/L2/R2/Y/Start) into the same media transport events.
  bool _translateHardwareGamepadKey(KeyEvent event) {
    if (_dispatching || !AppSettings.gameController.value) return false;
    final mapped = switch (event.logicalKey) {
      LogicalKeyboardKey.gameButtonY || LogicalKeyboardKey.gameButtonStart => GamepadButton.start,
      LogicalKeyboardKey.gameButtonLeft1 => GamepadButton.lb,
      LogicalKeyboardKey.gameButtonRight1 => GamepadButton.rb,
      LogicalKeyboardKey.gameButtonLeft2 => GamepadButton.lt,
      LogicalKeyboardKey.gameButtonRight2 => GamepadButton.rt,
      _ => null,
    };
    if (mapped == null) return false;
    if (event is KeyDownEvent) {
      scheduleMicrotask(() => handleButton(mapped, down: true));
    } else if (event is KeyUpEvent) {
      scheduleMicrotask(() => handleButton(mapped, down: false));
    }
    return true;
  }

  /// Processes a normalized left-stick position (`x`, `y` in `[-1, 1]`, `+y` = up).
  void handleStick(double x, double y) {
    if (!AppSettings.gameController.value) return;
    final (released, pressed) = _stick.update(x, y);
    if (released != null) handleButton(released, down: false);
    if (pressed != null) handleButton(pressed, down: true);
  }

  /// Processes a normalized gamepad button press or release.
  void handleButton(GamepadButton button, {required bool down}) {
    if (!AppSettings.gameController.value) {
      if (!down && _pressed.contains(button)) _releaseButton(button);
      return;
    }

    if (down) {
      // Opposite directional key must release cleanly before the new direction engages.
      final opp = button.opposite;
      if (opp != null && _pressed.contains(opp)) {
        _releaseButton(opp);
      }
      if (!_pressed.add(button)) return;

      if (button.isDirection || button == GamepadButton.a || button == GamepadButton.b || button == GamepadButton.x) {
        InputModeTracker.reportNonPointerInput();
      }
      _sendKey(button, isDown: true);
      if (button.repeatable) _armRepeat(button);
    } else {
      _releaseButton(button);
    }
  }

  void _releaseButton(GamepadButton button) {
    _repeatTimers.remove(button)?.cancel();
    if (!_pressed.remove(button)) return;
    _sendKey(button, isDown: false);
  }

  void _armRepeat(GamepadButton button) {
    _repeatTimers.remove(button)?.cancel();
    _repeatTimers[button] = Timer(initialRepeatDelay, () {
      if (!_pressed.contains(button) || !AppSettings.gameController.value) return;
      _sendKey(button, isRepeat: true);
      _repeatTimers[button] = Timer.periodic(repeatInterval, (t) {
        if (!_pressed.contains(button) || !AppSettings.gameController.value) {
          t.cancel();
          _repeatTimers.remove(button);
          return;
        }
        _sendKey(button, isRepeat: true);
      });
    });
  }

  /// Releases every currently held button and cancels all repeat timers (called on disconnect,
  /// focus loss, app backgrounding, or when controller input is turned off).
  void releaseAll() {
    _stick.reset();
    for (final timer in _repeatTimers.values) {
      timer.cancel();
    }
    _repeatTimers.clear();
    for (final button in _pressed.toList()) {
      _pressed.remove(button);
      _sendKey(button, isDown: false);
    }
  }

  void _sendKey(GamepadButton button, {bool isDown = false, bool isRepeat = false}) {
    final (physical, logical) = keyMappingFor(button);
    final stamp = Duration(microseconds: DateTime.now().microsecondsSinceEpoch);

    final KeyEvent event;
    if (isRepeat) {
      event = KeyRepeatEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: stamp,
        deviceType: ui.KeyEventDeviceType.gamepad,
      );
    } else if (isDown) {
      event = KeyDownEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: stamp,
        synthesized: true,
        deviceType: ui.KeyEventDeviceType.gamepad,
      );
    } else {
      event = KeyUpEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: stamp,
        synthesized: true,
        deviceType: ui.KeyEventDeviceType.gamepad,
      );
    }

    final testDispatcher = _testDispatcher;
    if (testDispatcher != null) {
      testDispatcher(event);
      return;
    }

    // Keep HardwareKeyboard's pressed-key invariants strictly intact so Flutter never asserts
    // on duplicate KeyDown or unmatched KeyUp (e.g. if the same arrow key is held on keyboard).
    final pressedNow = HardwareKeyboard.instance.physicalKeysPressed.contains(physical);
    if (isDown && pressedNow) return;
    if ((isRepeat || !isDown) && !pressedNow) return;

    _dispatching = true;
    try {
      HardwareKeyboard.instance.handleKeyEvent(event);
      observeSimulatedKeyEvent(event);
      // FocusManager binds to keyEventManager.keyMessageHandler in Flutter's engine.
      // ignore: deprecated_member_use
      final handler = ServicesBinding.instance.keyEventManager.keyMessageHandler;
      // ignore: deprecated_member_use
      handler?.call(KeyMessage(<KeyEvent>[event], null));
    } finally {
      _dispatching = false;
    }
  }
}
