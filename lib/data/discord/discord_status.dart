// What the pages tell the Discord status: the section on screen (the shell), the video in the
// player, the channel in Live TV, the manga in the reader. Plain notifiers, cheap to fill;
// on a phone or a TV nothing reads them and the pages don't even fill them ([here]).

import 'package:flutter/foundation.dart';

import '../../core/layout.dart' show isDesktopNative;
import 'discord_activity.dart';

export 'discord_activity.dart' show NowWatching, NowChannel, NowReading, discordImage;

/// One thing shown by whoever showed it last (two players can be open: a room's and the
/// small window). Each owner takes its own off when it closes.
class PresenceSlot<T extends Object> extends ChangeNotifier {
  final _by = <Object, T>{};

  T? get value => _by.isEmpty ? null : _by.values.last;

  void show(Object owner, T v) {
    _by.remove(owner); // (to the end: the latest is the one shown)
    _by[owner] = v;
    notifyListeners();
  }

  void hide(Object owner) {
    if (_by.remove(owner) == null) return;
    notifyListeners();
  }

  void clear() {
    if (_by.isEmpty) return;
    _by.clear();
    notifyListeners();
  }
}

abstract final class DiscordStatus {
  /// Discord's desktop app takes a status from apps on the same computer: Windows, macOS and
  /// Linux. Phones and TVs (an LG or a Samsung says Linux too) have no way to set one.
  static bool get here => debugHere ?? isDesktopNative;

  @visibleForTesting
  static bool? debugHere;

  /// The navbar section on screen, by id (core/nav_sections.dart).
  static final section = ValueNotifier<String>('home');

  /// Settings is open over it.
  static final inSettings = ValueNotifier<bool>(false);

  static final video = PresenceSlot<NowWatching>();
  static final channel = PresenceSlot<NowChannel>();
  static final reading = PresenceSlot<NowReading>();

  /// Everything the pages report, for whoever wants to know when it changes.
  static final Listenable changes = Listenable.merge([section, inSettings, video, channel, reading]);
}
