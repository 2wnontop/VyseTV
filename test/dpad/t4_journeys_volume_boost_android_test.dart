// The volume boost on a phone: a swipe up on the right of the picture goes past 100% to 130%,
// the swipe's level reading it in the accent, its bar marked at 100%. On an Android TV the player
// still shows no volume of its own (the remote sets it), and nothing there goes past 100%.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/core/theme.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/data/sources/film_sources/source_settings.dart';
import 'package:vyse_tv/screens/party/party_live_player.dart';
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/screens/player/volume_slider.dart';

import 'harness.dart';

/// The volumes mpv was given, in order.
List<double> volumes() => [
  for (final c in Bed.videoCalls)
    if (c.startsWith('setProperty {name: volume,')) double.parse(RegExp(r'value: ([\d.]+)').firstMatch(c)![1]!),
];

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(); // (a phone; the TV test below says it is one)
  });
  late FakeRoute route;
  setUp(() {
    debugFilmSources = [
      FilmSource(id: 'first', name: 'First', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/film.mkv', type: 'mkv')]),
    ];
    route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host == 'files.test' ? const FakeReply(206, [0, 0, 0, 0], type: 'video/x-matroska') : route(method, uri);
  });
  tearDown(() {
    debugFilmSources = null;
    Bed.http.route = route;
  });

  Future<void> leave(WidgetTester t) async {
    await Bed.closePlayer(t);
    t.takeException(); // (Continue watching hears the progress saved as the player closes)
    await t.pump(const Duration(seconds: 31)); // (the film sources' timers)
  }

  /// The swipe's level, while it shows: its number (by what it says to a screen reader) and bar.
  Finder hudNumber() => find.byWidgetPredicate((w) => w is Text && (w.semanticsLabel ?? '').startsWith('Volume '));

  testWidgets('a swipe up on the right goes past 100%: the level reads it in the accent, its bar marked at 100%; it stops at 130%', (t) async {
    PlayerPage.debugTouch = true;
    addTearDown(() => PlayerPage.debugTouch = null);
    Bed.videoCalls.clear();
    await Bed.openPlayer(t);
    await Bed.videoProperty(t, 'duration', 6000.0);
    await Bed.videoProperty(t, 'pause', false);
    await Bed.videoProperty(t, 'paused-for-cache', false);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 260)));
    await Bed.videoProperty(t, 'time-pos', 100.0);
    await t.pump(const Duration(seconds: 5)); // (the controls hide)
    expect(Bed.videoCalls, contains('setProperty {name: volume-max, value: 130}'));
    expect(volumes(), [80.0]);

    final size = t.view.physicalSize / t.view.devicePixelRatio;
    final finger = await t.startGesture(Offset(size.width * .8, size.height * .75));
    await finger.moveBy(const Offset(0, -30)); // (past the slop: the swipe starts)
    await t.pump(const Duration(milliseconds: 16));
    // 130 points of volume over 70% of the height: 35 more (80 to 115) is about 159 points up
    final perPoint = size.height * .7 / 130;
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(Offset(0, -35 * perPoint / 10));
      await t.pump(const Duration(milliseconds: 16));
    }
    final boosted = volumes().last;
    expect(boosted, inInclusiveRange(108, 122), reason: 'past 100%: ${volumes()}');
    expect(hudNumber(), findsOneWidget);
    final number = t.widget<Text>(hudNumber());
    expect(number.data, '${boosted.round()}%');
    expect(number.style?.color, VyseColors.accent, reason: 'the boost reads in the accent');
    final bar = t.widget<LevelBar>(find.byType(LevelBar));
    expect(bar.mark, closeTo(100 / 130, 1e-9), reason: 'the bar is marked at 100%');
    expect(bar.value, closeTo(boosted / 130, 1e-9));
    await Bed.picture(t, 'volume/boost_swipe');

    // on, far past the top
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, -60));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(volumes().last, 130.0, reason: 'it stops at 130%');
    expect(volumes().every((v) => v <= 130), isTrue);
    expect(t.widget<Text>(hudNumber()).data, '130%');
    await finger.up();
    await t.pump(const Duration(seconds: 1));
    expect(hudNumber(), findsNothing, reason: 'the level goes once the finger is off');

    // and back down past 100%: back in white
    final again = await t.startGesture(Offset(size.width * .8, size.height * .3));
    await again.moveBy(const Offset(0, 30));
    await t.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 10; i++) {
      await again.moveBy(Offset(0, 50 * perPoint / 10));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(volumes().last, lessThan(100));
    expect(t.widget<Text>(hudNumber()).style?.color, isNot(VyseColors.accent));
    await again.up();
    await t.pump(const Duration(seconds: 1));
    await leave(t);
  }, variant: OnScreens([Screens.phone]));

  testWidgets('an Android TV: still no volume of its own in the player, and nothing there goes past 100%', (t) async {
    TvDetectionService.setForceTVSync(true);
    addTearDown(() => TvDetectionService.setForceTVSync(false));
    expect(PlatformDetector.isTV(), isTrue);
    Bed.videoCalls.clear();
    await Bed.openPlayer(t);
    expect(find.byType(VolumeSlider), findsNothing, reason: 'no volume slider');
    expect(find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Mute')), findsNothing, reason: 'no mute key');
    expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
    expect(volumes(), everyElement(lessThanOrEqualTo(100)), reason: 'the player plays at full: 100');
    await leave(t);

    // the room's live player: Up on its picture stays at 100% on a TV
    Bed.videoCalls.clear();
    await t.pumpWidget(Bed.app(Material(
      color: Colors.black,
      child: PartyLivePlayer(url: 'http://files.test/live.m3u8', title: 'Live', onExpand: () {}, full: true),
    )));
    await Bed.settle(t, rounds: 4);
    expect(find.byType(VolumeSlider), findsNothing);
    await Bed.up(t, times: 3);
    expect(volumes(), isNotEmpty);
    expect(volumes(), everyElement(lessThanOrEqualTo(100)), reason: '${volumes()}');
    await t.pumpWidget(const SizedBox());
    await Bed.settle(t, rounds: 4);
  }, variant: OnScreens([Screens.tv]));
}
