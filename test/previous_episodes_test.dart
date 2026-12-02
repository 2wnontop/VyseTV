import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart';
import 'package:vyse_tv/screens/player/player_episodes.dart';
import 'package:vyse_tv/screens/player/player_page.dart' show PlayerEpisode;

class _FakeEpisodeStore extends EpisodeStore {
  _FakeEpisodeStore(this._seasonsList, this._bySeason)
      : super(const Media(id: 1, title: 'Test Show', overview: '', isTv: true));

  final List<Season> _seasonsList;
  final Map<int, List<EpisodeInfo>> _bySeason;

  @override
  Future<List<Season>> get seasons => Future.value(_seasonsList);

  @override
  Future<List<EpisodeInfo>> season(int n) => Future.value(_bySeason[n] ?? const []);
}

EpisodeInfo _ep(int season, int number) =>
    EpisodeInfo(season, number, 'Episode $number', '', null, 24, DateTime(2024, 1, number.clamp(1, 28)));

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
  });

  group('EpisodeStore.before', () {
    test('moves to previous episode within the same season', () async {
      final store = _FakeEpisodeStore(
        const [Season(1, 'Season 1', 3, '2024', null)],
        {1: [_ep(1, 1), _ep(1, 2), _ep(1, 3)]},
      );
      final prev = await store.before(const PlayerEpisode(season: 1, number: 3));
      expect(prev?.season, 1);
      expect(prev?.number, 2);
    });

    test('crosses back into the last episode of the previous season', () async {
      final store = _FakeEpisodeStore(
        const [
          Season(1, 'Season 1', 2, '2023', null),
          Season(2, 'Season 2', 2, '2024', null),
        ],
        {
          1: [_ep(1, 1), _ep(1, 2)],
          2: [_ep(2, 1), _ep(2, 2)],
        },
      );
      final prev = await store.before(const PlayerEpisode(season: 2, number: 1));
      expect(prev?.season, 1);
      expect(prev?.number, 2);
    });

    test('skips an empty earlier season when going backwards', () async {
      final store = _FakeEpisodeStore(
        const [
          Season(1, 'Season 1', 2, '2022', null),
          Season(2, 'Season 2', 0, '2023', null),
          Season(3, 'Season 3', 1, '2024', null),
        ],
        {
          1: [_ep(1, 1), _ep(1, 2)],
          2: const [],
          3: [_ep(3, 1)],
        },
      );
      final prev = await store.before(const PlayerEpisode(season: 3, number: 1));
      expect(prev?.season, 1);
      expect(prev?.number, 2);
    });

    test('returns null on first episode of season 1 or anime episode 1', () async {
      final store = _FakeEpisodeStore(
        const [Season(1, 'Season 1', 2, '2024', null)],
        {1: [_ep(1, 1), _ep(1, 2)]},
      );
      expect(await store.before(const PlayerEpisode(season: 1, number: 1)), isNull);

      final animeStore = _FakeEpisodeStore(
        const [Season(0, 'Episodes', 3, '2024', null)],
        {0: [_ep(0, 1), _ep(0, 2), _ep(0, 3)]},
      );
      expect(await animeStore.before(const PlayerEpisode(season: 0, number: 1)), isNull);
      final animePrev = await animeStore.before(const PlayerEpisode(season: 0, number: 3));
      expect(animePrev?.number, 2);
    });

    test('handles missing episode numbers gracefully', () async {
      final store = _FakeEpisodeStore(
        const [Season(0, 'Episodes', 3, '2024', null)],
        {0: [_ep(0, 1), _ep(0, 5), _ep(0, 10)]},
      );
      final prev = await store.before(const PlayerEpisode(season: 0, number: 8));
      expect(prev?.number, 5);
    });

    test('handles unsorted episode lists from metadata addons', () async {
      final store = _FakeEpisodeStore(
        const [
          Season(2, 'Season 2', 2, '2024', null),
          Season(1, 'Season 1', 3, '2023', null),
        ],
        {
          1: [_ep(1, 3), _ep(1, 1), _ep(1, 2)],
          2: [_ep(2, 2), _ep(2, 1)],
        },
      );
      final prevInSeason = await store.before(const PlayerEpisode(season: 1, number: 3));
      expect(prevInSeason?.number, 2);
      final prevCrossSeason = await store.before(const PlayerEpisode(season: 2, number: 1));
      expect(prevCrossSeason?.season, 1);
      expect(prevCrossSeason?.number, 3);
    });
  });

  group('AnimeEpisodeStore.shown', () {
    test('includes previous, current, and future episodes instead of hiding earlier ones', () {
      const anime = Anime(id: 1, english: 'Long Anime', episodes: 100);
      final store = AnimeEpisodeStore(anime);
      final all = [for (var i = 1; i <= 100; i++) _ep(0, i)];
      final visible = store.shown(all, const PlayerEpisode(season: 0, number: 50));
      expect(visible.length, 100);
      expect(visible.first.number, 1);
      expect(visible[48].number, 49);
      expect(visible.last.number, 100);
    });
  });

  group('EpisodesPanel & player docks', () {
    testWidgets('EpisodesPanel shows previous episodes and lets you pick one', (tester) async {
      tester.view.physicalSize = const Size(520, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final store = _FakeEpisodeStore(
        const [Season(0, 'Episodes', 40, '2024', null)],
        {0: [for (var i = 1; i <= 40; i++) _ep(0, i)]},
      );

      EpisodeInfo? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: EpisodesPanel(
              store: store,
              current: const PlayerEpisode(season: 0, number: 5),
              onPick: (e) => picked = e,
              onClose: () {},
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(tester.takeException(), isNull);
      expect(find.text('Episode 4'), findsWidgets);
      await tester.ensureVisible(find.text('Episode 4').first);
      await tester.tap(find.text('Episode 4').first);
      await tester.pump();
      expect(picked?.number, 4);
    });

    testWidgets('PlayerDock, TvDock, and PhoneTools render Previous button cleanly', (tester) async {
      var prevCount = 0;
      var nextCount = 0;

      // Desktop dock
      tester.view.physicalSize = const Size(1000, 120);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: PlayerDock(
              paused: false,
              seekSeconds: 10,
              volume: 100,
              subtitlesOn: true,
              onPause: () {},
              onBack: () {},
              onForward: () {},
              onVolume: (_) {},
              onSubtitles: () {},
              onAudio: () {},
              onSpeed: () {},
              onSources: () {},
              onSettings: () {},
              onEpisodes: () {},
              onPrev: () => prevCount++,
              onNext: () => nextCount++,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Previous episode (P)'));
      await tester.tap(find.byTooltip('Next episode (N)'));
      expect(prevCount, 1);
      expect(nextCount, 1);

      // Narrow phone dock (iPhone SE portrait width)
      tester.view.physicalSize = const Size(375, 120);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: PhoneTools(
              subtitlesOn: true,
              onSubtitles: () {},
              onAudio: () {},
              onSettings: () {},
              onEpisodes: () {},
              onPrev: () => prevCount++,
              onNext: () => nextCount++,
              onShape: () {},
              onRotate: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Previous episode'));
      expect(prevCount, 2);

      // TV dock
      tester.view.physicalSize = const Size(1280, 120);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: TvDock(
              paused: false,
              subtitlesOn: true,
              onPause: () {},
              onSubtitles: () {},
              onAudio: () {},
              onSources: () {},
              onSettings: () {},
              onEpisodes: () {},
              onPrev: () => prevCount++,
              onNext: () => nextCount++,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Previous episode (P)'));
      expect(prevCount, 3);
    });

    testWidgets('EpisodesPanel scrolls straight to Episode 150 in a 200-episode anime and lets you pick 149', (tester) async {
      tester.view.physicalSize = const Size(520, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final store = _FakeEpisodeStore(
        const [Season(0, 'Episodes', 200, '2024', null)],
        {0: [for (var i = 1; i <= 200; i++) _ep(0, i)]},
      );

      EpisodeInfo? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: EpisodesPanel(
              store: store,
              current: const PlayerEpisode(season: 0, number: 150),
              onPick: (e) => picked = e,
              onClose: () {},
            ),
          ),
        ),
      );
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(tester.takeException(), isNull);
      expect(find.text('Episode 150'), findsWidgets);
      expect(find.text('Episode 149'), findsWidgets);
      await tester.ensureVisible(find.text('Episode 149').first);
      await tester.tap(find.text('Episode 149').first);
      await tester.pump();
      expect(picked?.number, 149);
    });

    testWidgets('PlayerDock has zero overlap between skip buttons and right capsule across window widths', (tester) async {
      for (final width in [620.0, 690.0, 860.0, 930.0, 1200.0]) {
        tester.view.physicalSize = Size(width, 120);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: PlayerDock(
                paused: false,
                seekSeconds: 10,
                volume: 100,
                subtitlesOn: true,
                onPause: () {},
                onBack: () {},
                onForward: () {},
                onVolume: (_) {},
                onSubtitles: () {},
                onAudio: () {},
                onSpeed: () {},
                onSources: () {},
                onSettings: () {},
                onEpisodes: () {},
                onPrev: () {},
                onNext: () {},
                onFullscreen: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'Failed at width $width');

        final prevRect = tester.getRect(find.byTooltip('Previous episode (P)'));
        final playRect = tester.getRect(find.byTooltip('Play / pause (Space)'));
        expect(prevRect.left, greaterThan(playRect.right), reason: 'Overlapped play at width $width');
        final fwd = find.byTooltip('Forward 10s');
        if (fwd.evaluate().isNotEmpty) {
          final fwdRect = tester.getRect(fwd);
          expect(prevRect.left, greaterThanOrEqualTo(fwdRect.right), reason: 'Overlapped skip forward at width $width');
        }
      }
    });
  });
}
