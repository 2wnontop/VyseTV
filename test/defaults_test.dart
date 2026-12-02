import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/anime/anime_sources.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/catalog/content_warning.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/data/catalog/franchise.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/party/peer_crypto.dart';
import 'package:vyse_tv/data/party/peer_friends.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart' as sub;
import 'package:vyse_tv/data/updates/plugin_release.dart';
import 'package:vyse_tv/data/updates/update_signature.dart';
import 'package:vyse_tv/data/updates/updater.dart';
import 'package:vyse_tv/dpad/gamepad_service.dart';
import 'package:vyse_tv/screens/player/content_warning_overlay.dart';
import 'package:vyse_tv/screens/player/friends_edge_drawer.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart';
import 'package:vyse_tv/screens/player/player_episodes.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';
import 'package:vyse_tv/screens/player/tv_menus.dart';
import 'package:vyse_tv/screens/player/video_brightness.dart';
import 'package:vyse_tv/screens/search/search_page.dart' show SearchFilterBar;
import 'package:vyse_tv/widgets/dialogs/update_dialog.dart';

sub.SubtitleTrack _track(
  String id,
  String provider,
  String release, {
  String lang = 'en',
  String language = 'English',
  String format = 'vtt',
  bool translated = false,
}) =>
    sub.SubtitleTrack(
      id: id,
      provider: provider,
      lang: lang,
      language: language,
      release: release,
      url: 'https://example.com/$id.$format',
      format: format,
      translated: translated,
    );

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
    AppSettings.animePreferredServer.set('');
    AppSettings.animeAudio.set('');
    AppSettings.animeCaptionProvider.set('');
    AppSettings.filmPreferredServer.set('');
    AppSettings.filmAudio.set('');
    AppSettings.filmSubtitleSource.set('');
    AppSettings.autoSubtitles.set(true);
    AppSettings.subtitleLanguage.set('English');
    AppSettings.audioDelayMs.set(0);
    AppSettings.audioChannels.set('original');
    AppSettings.volumeLevelling.set(false);
    AppSettings.audioPassthrough.set(false);
  });

  group('animeServerOrder & siblingServerForAudio', () {
    final nonAdult = [for (final s in animeServers) if (!s.adult) s];

    test('pins preferred server regardless of audioLang and isolates dub/sub batches', () {
      final order = animeServerOrder(nonAdult, preferredServer: 'MegaPlay Dub', audioLang: 'English');
      expect(order.pinned?.name, 'MegaPlay Dub');
      expect(order.primary.every((s) => s.audio == 'English'), isTrue);
      expect(order.primary.any((s) => s.name == 'MegaPlay Dub'), isFalse);
      expect(order.fallback.every((s) => s.audio == null), isTrue);
      expect(order.fallback.isNotEmpty, isTrue);
    });

    test('still pins preferred dub server even when audioLang is Japanese', () {
      final order = animeServerOrder(nonAdult, preferredServer: 'MegaPlay Dub', audioLang: '');
      expect(order.pinned?.name, 'MegaPlay Dub');
      expect(order.primary.every((s) => s.audio == null), isTrue);
      expect(order.fallback, isEmpty);
    });

    test('auto mode has no pinned server and keeps primary/fallback separated', () {
      final order = animeServerOrder(nonAdult, preferredServer: '', audioLang: 'English');
      expect(order.pinned, isNull);
      expect(order.primary.map((s) => s.name), containsAll(['MegaPlay Dub', '123Anime Dub', 'ReCloud Dub']));
      expect(order.primary.every((s) => s.audio == 'English'), isTrue);
      expect(order.fallback.every((s) => s.audio == null), isTrue);
    });

    test('Hindi dub isolates Hindi primary with Japanese fallback', () {
      final order = animeServerOrder(nonAdult, preferredServer: '', audioLang: 'Hindi');
      expect(order.pinned, isNull);
      expect(order.primary.map((s) => s.name), ['DesiDubAnime']);
      expect(order.fallback.every((s) => s.audio == null), isTrue);
    });

    test('unknown preferredServer falls back gracefully to audioLang order', () {
      final order = animeServerOrder(nonAdult, preferredServer: 'NonExistentServer', audioLang: 'English');
      expect(order.pinned, isNull);
      expect(order.primary.every((s) => s.audio == 'English'), isTrue);
    });

    test('treats literal Japanese audioLang identically to empty string', () {
      final order = animeServerOrder(nonAdult, preferredServer: '', audioLang: 'Japanese');
      expect(order.pinned, isNull);
      expect(order.primary.every((s) => s.audio == null), isTrue);
      expect(order.fallback, isEmpty);
    });

    test('AppSettings.initialize and syncApply normalize literal Japanese to empty string', () async {
      SharedPreferences.setMockInitialValues({'anime.audio': 'Japanese'});
      await AppSettings.initialize();
      expect(AppSettings.animeAudio.value, '');

      await AppSettings.syncApply('anime.audio', {'v': 'Japanese'});
      expect(AppSettings.animeAudio.value, '');

      await AppSettings.syncApply('anime.audio', {'v': 'English'});
      expect(AppSettings.animeAudio.value, 'English');
    });

    test('siblingServerForAudio maps sub <-> dub counterparts and returns null when none exists', () {
      expect(siblingServerForAudio(nonAdult, 'MegaPlay Dub', ''), 'MegaPlay');
      expect(siblingServerForAudio(nonAdult, 'MegaPlay', 'English'), 'MegaPlay Dub');
      expect(siblingServerForAudio(nonAdult, 'ReCloud Dub', ''), 'ReCloud');
      expect(siblingServerForAudio(nonAdult, 'ReCloud', 'English'), 'ReCloud Dub');
      expect(siblingServerForAudio(nonAdult, '123Anime Dub', ''), '123Anime');
      expect(siblingServerForAudio(nonAdult, '123Anime', 'English'), '123Anime Dub');
      expect(siblingServerForAudio(nonAdult, 'MegaPlay Dub', 'English'), 'MegaPlay Dub');
      expect(siblingServerForAudio(nonAdult, 'AnimeHeaven', 'English'), isNull);
      expect(siblingServerForAudio(nonAdult, 'DesiDubAnime', ''), isNull);
      expect(siblingServerForAudio(nonAdult, '', 'English'), isNull);
    });
  });

  group('audioLangCodes & matchesAudioLanguage', () {
    test('returns expected ISO codes for Japanese, English, and Hindi', () {
      expect(audioLangCodes(''), containsAll(['ja', 'jpn', 'japanese']));
      expect(audioLangCodes('Japanese'), containsAll(['ja', 'jpn', 'japanese']));
      expect(audioLangCodes('English'), containsAll(['en', 'eng', 'english']));
      expect(audioLangCodes('Hindi'), containsAll(['hi', 'hin', 'hindi']));
    });

    test('matches embedded tracks by ISO language code or title', () {
      expect(matchesAudioLanguage('eng', null, 'English'), isTrue);
      expect(matchesAudioLanguage('en', 'English', 'English'), isTrue);
      expect(matchesAudioLanguage('jpn', 'Japanese', 'English'), isFalse);
      expect(matchesAudioLanguage('und', 'English Dub', 'English'), isTrue);
      expect(matchesAudioLanguage('und', 'Dubbed', 'English'), isFalse); // avoid false positive on unrelated words
      expect(matchesAudioLanguage('und', 'Dub', 'English'), isTrue);
      expect(matchesAudioLanguage('jpn', null, ''), isTrue);
      expect(matchesAudioLanguage('ja', null, 'Japanese'), isTrue);
      expect(matchesAudioLanguage('und', 'JPN Stereo', ''), isTrue);
      expect(matchesAudioLanguage('eng', 'English', ''), isFalse);
      expect(matchesAudioLanguage(null, null, 'English'), isFalse);
      expect(matchesAudioLanguage('hin', null, 'Hindi'), isTrue);
    });
  });

  group('subtitle preference encoding, parsing & matching', () {
    final ep1Tracks = [
      _track('rcd-0', 'ReCloud Dub', 'Signs & Songs'),
      _track('rcd-1', 'ReCloud Dub', ''),
      _track('rcd-2', 'ReCloud Dub', 'AI'),
      _track('rc-0', 'ReCloud', 'Signs & Songs'),
      _track('rc-1', 'ReCloud', ''),
      _track('rc-2', 'ReCloud', 'AI'),
      _track('mp-0', 'MegaPlay', 'English Dialogue · Redc4t'),
      _track('mp-1', 'MegaPlay', 'English Signs & Songs · Redc4t'),
    ];

    test('display names match native Subtitles tab formatting', () {
      expect(subtitleTrackName(ep1Tracks[0], ep1Tracks), 'Signs & Songs');
      expect(subtitleTrackName(ep1Tracks[1], ep1Tracks), 'English 2');
      expect(subtitleTrackName(ep1Tracks[2], ep1Tracks), 'AI');
      expect(subtitleTrackName(ep1Tracks[3], ep1Tracks), 'Signs & Songs');
      expect(subtitleTrackName(ep1Tracks[4], ep1Tracks), 'English 5');
      expect(subtitleTrackName(ep1Tracks[5], ep1Tracks), 'AI');
      expect(subtitleTrackName(ep1Tracks[6], ep1Tracks), 'English Dialogue · Redc4t');
      expect(subtitleTrackName(ep1Tracks[7], ep1Tracks), 'English Signs & Songs · Redc4t');
    });

    test('strips extensions and normalizes language-only release names', () {
      expect(subtitleReleaseOf('English.vtt', 'English'), '');
      expect(subtitleReleaseOf('Signs & Songs.srt', 'English'), 'Signs & Songs');
      expect(subtitleReleaseOf('  AI.ASS  ', 'English'), 'AI');
    });

    test('handles pipe characters inside release names cleanly', () {
      final weird = [_track('w-0', 'MegaPlay', 'Dialogue | Clean')];
      final key = subtitleTrackPrefKey(weird, 0);
      expect(key, 'MegaPlay|Dialogue | Clean');
      final parsed = parseSubtitlePref(key);
      expect(parsed.provider, 'MegaPlay');
      expect(parsed.release, 'Dialogue | Clean');
      expect(parsed.dupIndex, 0);
      expect(bestSubtitleForPref(weird, key)?.rank, 0);
    });

    test('subtitlePrefLabel formats readable summaries', () {
      expect(subtitlePrefLabel(''), '');
      expect(subtitlePrefLabel('ReCloud'), 'ReCloud');
      expect(subtitlePrefLabel('ReCloud|'), 'ReCloud');
      expect(subtitlePrefLabel('ReCloud|AI'), 'AI (ReCloud)');
      expect(subtitlePrefLabel('MegaPlay|English Dialogue · Redc4t'), 'English Dialogue · Redc4t (MegaPlay)');
    });

    test('plain track key survives different list ordering on next episode', () {
      final key = subtitleTrackPrefKey(ep1Tracks, 4); // "English 5" from ReCloud
      expect(key, 'ReCloud|');

      // On episode 2, ReCloud arrives BEFORE ReCloud Dub so plain English is now "English 2"
      final ep2Tracks = [
        _track('rc-0', 'ReCloud', 'Signs & Songs'),
        _track('rc-1', 'ReCloud', ''),
        _track('rc-2', 'ReCloud', 'AI'),
        _track('rcd-0', 'ReCloud Dub', 'Signs & Songs'),
        _track('rcd-1', 'ReCloud Dub', ''),
      ];
      final match = bestSubtitleForPref(ep2Tracks, key);
      expect(match, isNotNull);
      expect(match!.rank, 0);
      expect(match.track.id, 'rc-1');
      expect(match.track.provider, 'ReCloud');
      expect(match.track.release, '');
    });

    test('bidirectional sibling fallback upgrades when exact provider arrives', () {
      // Case 1: User prefers ReCloud|AI, only ReCloud Dub has arrived so far
      final partialDubOnly = [
        _track('rcd-0', 'ReCloud Dub', 'Signs & Songs'),
        _track('rcd-2', 'ReCloud Dub', 'AI'),
      ];
      final first = bestSubtitleForPref(partialDubOnly, 'ReCloud|AI');
      expect(first?.track.id, 'rcd-2');
      expect(first?.rank, 5);

      // ReCloud arrives later -> rank 0 beats rank 5!
      final full = [
        ...partialDubOnly,
        _track('rc-0', 'ReCloud', 'Signs & Songs'),
        _track('rc-2', 'ReCloud', 'AI'),
      ];
      final upgraded = bestSubtitleForPref(full, 'ReCloud|AI');
      expect(upgraded?.track.id, 'rc-2');
      expect(upgraded?.rank, 0);
      expect(upgraded!.rank < first!.rank, isTrue);

      // Case 2: User prefers ReCloud Dub|Signs & Songs, only ReCloud has arrived so far
      final partialSubOnly = [
        _track('rc-0', 'ReCloud', 'Signs & Songs'),
        _track('rc-2', 'ReCloud', 'AI'),
      ];
      final first2 = bestSubtitleForPref(partialSubOnly, 'ReCloud Dub|Signs & Songs');
      expect(first2?.track.id, 'rc-0');
      expect(first2?.rank, 5);
      final upgraded2 = bestSubtitleForPref(full, 'ReCloud Dub|Signs & Songs');
      expect(upgraded2?.track.id, 'rcd-0');
      expect(upgraded2?.rank, 0);
    });

    test('non-translated track beats auto-translated track with same provider & release', () {
      final mixed = [
        _track('t-1', 'ReCloud', 'AI', translated: true),
        _track('t-2', 'ReCloud', 'AI', translated: false),
      ];
      final match = bestSubtitleForPref(mixed, 'ReCloud|AI');
      expect(match?.track.id, 't-2');
      expect(match?.rank, 1); // dupIndex 1 non-translated (rank 1) beats dupIndex 0 translated (rank 2)
    });

    test('fansub prefix fallback prefers matching dialogue type on another anime', () {
      final otherAnime = [
        _track('mp-0', 'MegaPlay', 'English Signs & Songs · SubsPlease'),
        _track('mp-1', 'MegaPlay', 'English Dialogue · SubsPlease'),
      ];
      final match = bestSubtitleForPref(otherAnime, 'MegaPlay|English Dialogue · Redc4t');
      expect(match?.track.id, 'mp-1');
      expect(match?.rank, 4);
    });

    test('legacy provider-only preference still matches', () {
      final match = bestSubtitleForPref(ep1Tracks, 'ReCloud');
      expect(match?.track.provider, 'ReCloud');
      expect(match?.rank, 0);
    });

    test('duplicate provider+release tracks get distinct keys and rank properly', () {
      final dupTracks = [
        _track('a', 'ReCloud', ''),
        _track('b', 'ReCloud', ''),
        _track('c', 'ReCloud', ''),
      ];
      expect(subtitleTrackPrefKey(dupTracks, 0), 'ReCloud|');
      expect(subtitleTrackPrefKey(dupTracks, 1), 'ReCloud||#1');
      expect(subtitleTrackPrefKey(dupTracks, 2), 'ReCloud||#2');
      expect(bestSubtitleForPref(dupTracks, 'ReCloud||#2')?.track.id, 'c');
      expect(bestSubtitleForPref(dupTracks, 'ReCloud||#2')?.rank, 0);
    });
  });

  group('DefaultsPane widget', () {
    Future<void> settleFrames(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    testWidgets('shows all 4 compact dropdowns, keeps headers visible while expanded, and updates live', (tester) async {
      String? pickedServer;
      String? pickedAudio;
      String? pickedAudioTrack;
      sub.SubtitleTrack? pickedSub;
      var subsTurnedOff = false;

      final tracks = [
        _track('rcd-0', 'ReCloud Dub', 'Signs & Songs'),
        _track('rcd-1', 'ReCloud Dub', ''),
        _track('rc-2', 'ReCloud', 'AI'),
        _track('mp-0', 'MegaPlay', 'English Dialogue · Redc4t'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 580,
              height: 440,
              child: DefaultsPane(
                isAnime: true,
                serverSetting: AppSettings.animePreferredServer,
                audioSetting: AppSettings.animeAudio,
                subtitleSetting: AppSettings.animeCaptionProvider,
                servers: const [
                  (id: 'MegaPlay', name: 'MegaPlay', audio: null, note: 'Japanese audio · subtitles'),
                  (id: 'MegaPlay Dub', name: 'MegaPlay Dub', audio: 'English', note: 'English dub · subtitles'),
                  (id: 'ReCloud', name: 'ReCloud', audio: null, note: 'Japanese audio · subtitles'),
                ],
                currentServerId: 'MegaPlay Dub',
                audioTracks: const [
                  (id: '1', title: 'Japanese', detail: 'Stereo · AAC', language: 'jpn', current: false),
                  (id: '2', title: 'English', detail: 'Stereo · AAC', language: 'eng', current: true),
                ],
                soundControls: [
                  MenuToggle(
                    title: 'Volume levelling',
                    value: AppSettings.volumeLevelling.value,
                    onChanged: AppSettings.volumeLevelling.set,
                  ),
                ],
                subtitleTracks: tracks,
                activeSubtitleId: 'rc-2',
                onServerChanged: (s) => pickedServer = s,
                onAudioChanged: (a) => pickedAudio = a,
                onAudioTrackSelected: (id) => pickedAudioTrack = id,
                onSubtitleChanged: (t) => pickedSub = t,
                onSubtitlesOff: () => subsTurnedOff = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      void expectAllHeadersVisible() {
        for (final h in ['Preferred Server', 'Audio', 'Subtitle Source', 'Sound']) {
          final rect = tester.getRect(find.text(h));
          expect(rect.top >= 0 && rect.bottom <= 440, isTrue, reason: '$h must stay visible without outer scrolling (rect=$rect)');
        }
      }

      // All 4 headers visible and collapsed initially
      expectAllHeadersVisible();
      expect(find.text('MegaPlay Dub'), findsNothing);
      expect(find.text('English Dialogue · Redc4t'), findsNothing);

      // 1. Expand Preferred Server and select MegaPlay Dub
      await tester.tap(find.text('Preferred Server'));
      await settleFrames(tester);
      expectAllHeadersVisible();
      expect(find.text('Playing'), findsOneWidget);
      await tester.tap(find.text('MegaPlay Dub'));
      await settleFrames(tester);
      expect(AppSettings.animePreferredServer.value, 'MegaPlay Dub');
      expect(pickedServer, 'MegaPlay Dub');
      expect(find.byType(LiveBars), findsOneWidget);

      // Tapping an open dropdown header smoothly collapses it and removes inner rows from tree
      await tester.tap(find.text('Preferred Server'));
      await settleFrames(tester);
      expect(find.text('Use the default order'), findsNothing);

      // 2. Expand Audio -> shows both language & stream tracks while keeping all 4 headers visible
      await tester.tap(find.text('Audio'));
      await settleFrames(tester);
      expectAllHeadersVisible();
      expect(find.text('DEFAULT LANGUAGE'), findsOneWidget);
      expect(find.text('CURRENT STREAM TRACKS'), findsOneWidget);
      await tester.tap(find.text('English').first);
      await settleFrames(tester);
      expect(AppSettings.animeAudio.value, 'English');
      expect(pickedAudio, 'English');

      // Tap Japanese -> stores '' (never 'Japanese')
      await tester.tap(find.text('Japanese').first);
      await settleFrames(tester);
      expect(AppSettings.animeAudio.value, '');
      expect(pickedAudio, 'Japanese');

      // Scroll inside Audio dropdown to tap embedded stream track
      await tester.ensureVisible(find.text('Stereo · AAC').last);
      await settleFrames(tester);
      await tester.tap(find.text('Stereo · AAC').last);
      await settleFrames(tester);
      expect(pickedAudioTrack, '2');

      // 3. Expand Subtitle Source -> shows individual tracks with Active, provider & format tags
      await tester.tap(find.text('Subtitle Source'));
      await settleFrames(tester);
      expectAllHeadersVisible();
      expect(find.text('Signs & Songs'), findsOneWidget);
      expect(find.text('English 2'), findsOneWidget);
      expect(find.text('AI'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('English Dialogue · Redc4t'), findsOneWidget);
      expect(find.text('From ReCloud Dub'), findsNWidgets(2));
      expect(find.text('From ReCloud'), findsOneWidget);
      expect(find.text('From MegaPlay'), findsOneWidget);

      await tester.ensureVisible(find.text('AI'));
      await settleFrames(tester);
      await tester.tap(find.text('AI'));
      await settleFrames(tester);
      expect(AppSettings.animeCaptionProvider.value, 'ReCloud|AI');
      expect(AppSettings.autoSubtitles.value, isTrue);
      expect(pickedSub?.id, 'rc-2');

      // Tap Off -> disables autoSubtitles
      await tester.ensureVisible(find.text('Off'));
      await settleFrames(tester);
      await tester.tap(find.text('Off'));
      await settleFrames(tester);
      expect(AppSettings.autoSubtitles.value, isFalse);
      expect(subsTurnedOff, isTrue);

      // Tap Auto -> re-enables autoSubtitles and clears specific preference
      await tester.ensureVisible(find.text('Auto'));
      await settleFrames(tester);
      await tester.tap(find.text('Auto'));
      await settleFrames(tester);
      expect(AppSettings.autoSubtitles.value, isTrue);
      expect(AppSettings.animeCaptionProvider.value, '');
      expect(pickedSub, isNull);

      // 4. Expand Sound -> shows Sound controls
      await tester.tap(find.text('Sound'));
      await settleFrames(tester);
      expectAllHeadersVisible();
      expect(find.text('Volume levelling'), findsOneWidget);
    });

    testWidgets('shows saved fallback row for missing or legacy defaults and handles tight windows without overflow', (tester) async {
      AppSettings.animeCaptionProvider.set('MegaPlay|English Dialogue · Redc4t');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 360,
              child: DefaultsPane(
                isAnime: true,
                serverSetting: AppSettings.animePreferredServer,
                audioSetting: AppSettings.animeAudio,
                subtitleSetting: AppSettings.animeCaptionProvider,
                servers: const [
                  (id: 'ReCloud Dub', name: 'ReCloud Dub', audio: 'English', note: 'English dub · subtitles'),
                ],
                subtitleTracks: const [],
                subtitlesLoading: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Subtitle Source'));
      await settleFrames(tester);

      expect(find.text('English Dialogue · Redc4t'), findsOneWidget);
      expect(find.text('Saved default · not in this episode'), findsOneWidget);
      expect(find.text('From MegaPlay'), findsOneWidget);
      expect(find.text('No English subtitles found for this one'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows loading state when subtitles are loading and hides Sound card when empty', (tester) async {
      AppSettings.animeCaptionProvider.set('ReCloud|AI');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 520,
              height: 400,
              child: DefaultsPane(
                isAnime: true,
                serverSetting: AppSettings.animePreferredServer,
                audioSetting: AppSettings.animeAudio,
                subtitleSetting: AppSettings.animeCaptionProvider,
                servers: const [
                  (id: 'ReCloud Dub', name: 'ReCloud Dub', audio: 'English', note: 'English dub · subtitles'),
                ],
                soundControls: const [],
                subtitleTracks: const [],
                subtitlesLoading: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Preferred Server'), findsOneWidget);
      expect(find.text('Audio'), findsOneWidget);
      expect(find.text('Subtitle Source'), findsOneWidget);
      expect(find.text('Sound'), findsNothing);

      await tester.tap(find.text('Subtitle Source'));
      await settleFrames(tester);

      expect(find.text('Saved default · loading…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('works for regular shows and movies without clobbering anime defaults', (tester) async {
      AppSettings.animePreferredServer.set('ReCloud Dub');
      AppSettings.animeAudio.set('English');
      AppSettings.animeCaptionProvider.set('ReCloud|AI');

      String? pickedFilmSource;
      String? pickedFilmAudio;
      sub.SubtitleTrack? pickedFilmSub;

      final filmTracks = [
        _track('os-1', 'OpenSubtitles', 'Show.S01E01.1080p.WEB', format: 'srt'),
        _track('vdrk-1', 'Vdrk', 'English', format: 'vtt'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 580,
              height: 440,
              child: DefaultsPane(
                isAnime: false,
                serverSetting: AppSettings.filmPreferredServer,
                audioSetting: AppSettings.filmAudio,
                subtitleSetting: AppSettings.filmSubtitleSource,
                servers: const [
                  (id: 'movy', name: 'Movy', audio: null, note: '17 servers'),
                  (id: 'cinejoy', name: 'Cinejoy', audio: null, note: 'Direct streams'),
                ],
                currentServerId: 'movy',
                audioLanguages: const ['English', 'Spanish'],
                subtitleTracks: filmTracks,
                onServerChanged: (id) => pickedFilmSource = id,
                onAudioChanged: (lang) => pickedFilmAudio = lang,
                onSubtitleChanged: (t) => pickedFilmSub = t,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Preferred Source'), findsOneWidget);
      expect(find.text('Audio'), findsOneWidget);
      expect(find.text('Subtitle Source'), findsOneWidget);

      await tester.tap(find.text('Preferred Source'));
      await settleFrames(tester);
      await tester.tap(find.text('Cinejoy'));
      await settleFrames(tester);
      expect(AppSettings.filmPreferredServer.value, 'cinejoy');
      expect(pickedFilmSource, 'cinejoy');

      await tester.tap(find.text('Audio'));
      await settleFrames(tester);
      expect(find.text('Original'), findsWidgets);
      await tester.tap(find.text('Spanish'));
      await settleFrames(tester);
      expect(AppSettings.filmAudio.value, 'Spanish');
      expect(pickedFilmAudio, 'Spanish');

      await tester.tap(find.text('Subtitle Source'));
      await settleFrames(tester);
      await tester.ensureVisible(find.text('Show.S01E01.1080p.WEB'));
      await settleFrames(tester);
      await tester.tap(find.text('Show.S01E01.1080p.WEB'));
      await settleFrames(tester);
      expect(AppSettings.filmSubtitleSource.value, 'OpenSubtitles|Show.S01E01.1080p.WEB');
      expect(pickedFilmSub?.id, 'os-1');

      // On the next episode (different release filename), OpenSubtitles still wins over Vdrk
      final nextEpTracks = [
        _track('vdrk-2', 'Vdrk', 'English', format: 'vtt'),
        _track('os-2', 'OpenSubtitles', 'Show.S01E02.1080p.WEB', format: 'srt'),
      ];
      final nextMatch = bestSubtitleForPref(nextEpTracks, AppSettings.filmSubtitleSource.value);
      expect(nextMatch?.track.id, 'os-2');

      // Anime settings remained completely untouched
      expect(AppSettings.animePreferredServer.value, 'ReCloud Dub');
      expect(AppSettings.animeAudio.value, 'English');
      expect(AppSettings.animeCaptionProvider.value, 'ReCloud|AI');
    });

    testWidgets('TV layout renders TvDock Defaults button and TvRail DefaultsPane cleanly', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var openedDefaults = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Stack(
              children: [
                Align(
                  alignment: Alignment.bottomLeft,
                  child: TvDock(
                    paused: false,
                    subtitlesOn: true,
                    onPause: () {},
                    onSubtitles: () {},
                    onAudio: () {},
                    onSources: () {},
                    onDefaults: () => openedDefaults = true,
                    onSettings: () {},
                  ),
                ),
                TvMenuScreen(
                  child: TvMenuFrame(
                    title: 'Defaults',
                    child: TvMenuScope(
                      child: DefaultsPane(
                        isAnime: true,
                        serverSetting: AppSettings.animePreferredServer,
                        audioSetting: AppSettings.animeAudio,
                        subtitleSetting: AppSettings.animeCaptionProvider,
                        servers: const [
                          (id: 'ReCloud Dub', name: 'ReCloud Dub', audio: 'English', note: 'HLS'),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await settleFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(TvRail), findsOneWidget);
      expect(find.text('ANIME DEFAULTS'), findsOneWidget);
      expect(find.text('Preferred Server'), findsOneWidget);
      expect(find.byTooltip('Defaults'), findsOneWidget);

      await tester.tap(find.text('Preferred Server'));
      await settleFrames(tester);
      await tester.tap(find.text('ReCloud Dub'));
      await settleFrames(tester);
      expect(AppSettings.animePreferredServer.value, 'ReCloud Dub');
      expect(openedDefaults, isFalse);
    });

    testWidgets('shows only available sources/audio and marks missing saved defaults clearly', (tester) async {
      AppSettings.filmPreferredServer.set('cinejoy');
      AppSettings.filmAudio.set('Spanish');

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 580,
              height: 440,
              child: DefaultsPane(
                isAnime: false,
                serverSetting: AppSettings.filmPreferredServer,
                audioSetting: AppSettings.filmAudio,
                subtitleSetting: AppSettings.filmSubtitleSource,
                savedServerLabel: 'Cinejoy',
                currentServerId: 'movy',
                servers: const [
                  (id: 'movy', name: 'Movy', audio: null, note: '17 servers'),
                ],
                audioLanguages: const ['English'],
              ),
            ),
          ),
        ),
      );
      await settleFrames(tester);

      // Summary pill uses friendly savedServerLabel
      expect(find.text('Cinejoy'), findsOneWidget);

      await tester.tap(find.text('Preferred Source'));
      await settleFrames(tester);
      expect(find.text('Movy'), findsOneWidget);
      expect(find.text('RiveStream'), findsNothing);
      expect(find.text('Saved default · not available on this episode'), findsOneWidget);

      await tester.tap(find.text('Audio'));
      await settleFrames(tester);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Spanish'), findsWidgets);
      expect(find.text('Saved default · not available on this episode'), findsOneWidget);
    });

    testWidgets('Auto PiP toggle updates AppSettings.autoPip live and PipActiveOverlay exits PiP', (tester) async {
      AppSettings.autoPip.set(true);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 580,
              height: 440,
              child: DefaultsPane(
                serverSetting: AppSettings.animePreferredServer,
                audioSetting: AppSettings.animeAudio,
                subtitleSetting: AppSettings.animeCaptionProvider,
                showAutoPip: true,
                servers: const [
                  (id: 'MegaPlay', name: 'MegaPlay', audio: null, note: 'Sub'),
                ],
              ),
            ),
          ),
        ),
      );
      await settleFrames(tester);

      expect(find.text('Auto PiP'), findsOneWidget);
      expect(find.text('On'), findsOneWidget);
      await tester.tap(find.text('Auto PiP'));
      await settleFrames(tester);
      expect(AppSettings.autoPip.value, isFalse);
      expect(find.text('Off'), findsOneWidget);

      var exited = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: PipActiveOverlay(onExit: () => exited = true),
          ),
        ),
      );
      await settleFrames(tester);

      expect(find.text('Playing in Picture-in-Picture'), findsOneWidget);
      await tester.tap(find.text('Return to player'));
      await settleFrames(tester);
      expect(exited, isTrue);
    });

    testWidgets('Auto next countdown stepper updates live and UpNextCard uses custom duration', (tester) async {
      AppSettings.autoNext.set(true);
      AppSettings.autoNextSeconds.set(10);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 580,
              height: 480,
              child: DefaultsPane(
                serverSetting: AppSettings.animePreferredServer,
                audioSetting: AppSettings.animeAudio,
                subtitleSetting: AppSettings.animeCaptionProvider,
                showAutoNext: true,
                servers: const [
                  (id: 'MegaPlay', name: 'MegaPlay', audio: null, note: 'Sub'),
                ],
              ),
            ),
          ),
        ),
      );
      await settleFrames(tester);

      expect(find.text('Auto next'), findsOneWidget);
      expect(find.text('10s'), findsOneWidget);
      await tester.tap(find.byTooltip('Increase countdown'));
      await settleFrames(tester);
      expect(AppSettings.autoNextSeconds.value, 15);
      expect(find.text('15s'), findsOneWidget);

      await tester.tap(find.byTooltip('Decrease countdown'));
      await tester.tap(find.byTooltip('Decrease countdown'));
      await settleFrames(tester);
      expect(AppSettings.autoNextSeconds.value, 5);
      expect(find.text('5s'), findsOneWidget);

      // Verify UpNextCard respects custom countdown duration
      var autoPlayed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: UpNextCard(
              episode: const EpisodeInfo(1, 4, 'Next Episode', '', null, 24, null),
              auto: true,
              countdown: const Duration(seconds: 25),
              onPlay: () => autoPlayed = true,
              onDismiss: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Playing in 25'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      expect(autoPlayed, isFalse);
      await tester.pump(const Duration(seconds: 15));
      expect(autoPlayed, isTrue);
    });
  });

  group('DiscoverQuery OR / AND / NOT genre filtering', () {
    test('cycles off -> OR -> AND -> NOT -> off and tracks activeFilters', () {
      var q = const DiscoverQuery();
      expect(q.genreMode('Action'), GenreFilterMode.off);

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.or);
      expect(q.genres, {'Action'});
      expect(q.activeFilters, 1);

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.and);
      expect(q.genres, isEmpty);
      expect(q.genresAnd, {'Action'});
      expect(q.activeFilters, 1);

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.not);
      expect(q.genresAnd, isEmpty);
      expect(q.genresNot, {'Action'});
      expect(q.activeFilters, 1);

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.off);
      expect(q.activeFilters, 0);
    });

    test('builds exact TMDB with_genres (| for OR, , for AND) and without_genres for NOT', () {
      // Action OR Sci-Fi, NOT Documentary, NOT Romance
      final orNot = const DiscoverQuery(
        type: MediaType.movie,
        genres: {'Action', 'Sci-Fi'},
        genresNot: {'Documentary', 'Romance'},
      );
      final p1 = orNot.params(tv: false, page: 1);
      expect(p1['with_genres']!.split('|').toSet(), {'28', '878'});
      expect(p1['without_genres']!.split(',').toSet(), {'99', '10749'});
      expect(orNot.needsClientGenreFilter, isFalse);

      // Action AND Sci-Fi, NOT Documentary
      final andNot = const DiscoverQuery(
        type: MediaType.movie,
        genresAnd: {'Action', 'Sci-Fi'},
        genresNot: {'Documentary'},
      );
      final p2 = andNot.params(tv: false, page: 1);
      expect(p2['with_genres']!.split(',').toSet(), {'28', '878'});
      expect(p2['without_genres'], '99');
      expect(andNot.needsClientGenreFilter, isFalse);

      // Mixed: (Action OR Sci-Fi) AND Thriller, NOT Documentary
      final mixed = const DiscoverQuery(
        type: MediaType.movie,
        genres: {'Action', 'Sci-Fi'},
        genresAnd: {'Thriller'},
        genresNot: {'Documentary'},
      );
      final p3 = mixed.params(tv: false, page: 1);
      expect(p3['with_genres'], '53');
      expect(p3['without_genres'], '99');
      expect(mixed.needsClientGenreFilter, isTrue);
      expect(mixed.matchesGenres([28, 53], tv: false), isTrue); // Action + Thriller
      expect(mixed.matchesGenres([878, 53], tv: false), isTrue); // Sci-Fi + Thriller
      expect(mixed.matchesGenres([53, 35], tv: false), isFalse); // Thriller + Comedy (no Action/Sci-Fi)
      expect(mixed.matchesGenres([28, 53, 99], tv: false), isFalse); // Documentary excluded
    });

    test('sides and pruneUnavailableGenres handle movie-only genres across OR, AND, NOT', () {
      // Horror (movie-only) OR Comedy (both) keeps both movies and TV
      expect(const DiscoverQuery(genres: {'Horror', 'Comedy'}).sides, [false, true]);
      // Horror alone in OR drops TV
      expect(const DiscoverQuery(genres: {'Horror'}).sides, [false]);
      // Horror AND Comedy drops TV
      expect(const DiscoverQuery(genresAnd: {'Horror', 'Comedy'}).sides, [false]);
      // NOT Horror keeps both movies and TV
      expect(const DiscoverQuery(genresNot: {'Horror'}).sides, [false, true]);

      final pruned = const DiscoverQuery(
        type: MediaType.tv,
        genres: {'Horror', 'Comedy'},
        genresAnd: {'Thriller', 'Drama'},
        genresNot: {'Horror', 'Documentary'},
      ).pruneUnavailableGenres();
      expect(pruned.genres, {'Comedy'});
      expect(pruned.genresAnd, {'Drama'});
      expect(pruned.genresNot, {'Documentary'});
    });

    test('equality distinguishes OR, AND, and NOT modes for the same genre', () {
      const a = DiscoverQuery(genres: {'Action'});
      const b = DiscoverQuery(genresAnd: {'Action'});
      const c = DiscoverQuery(genresNot: {'Action'});
      expect(a == b, isFalse);
      expect(b == c, isFalse);
      expect(a == c, isFalse);
    });

    testWidgets('SearchFilterBar cycles OR/AND/NOT genres, type, sort, and clear cleanly', (tester) async {
      var q = const DiscoverQuery();
      var openedDiscover = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setLocal) => SearchFilterBar(
                  query: q,
                  onChanged: (next) => setLocal(() => q = next),
                  onOpenDiscover: () => openedDiscover = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Movies'));
      await tester.pumpAndSettle();
      expect(q.type, MediaType.movie);

      await tester.tap(find.text('Top rated'));
      await tester.pumpAndSettle();
      expect(q.sort, SortBy.topRated);

      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();
      expect(q.genreMode('Action'), GenreFilterMode.or);

      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();
      expect(q.genreMode('Action'), GenreFilterMode.and);

      await tester.tap(find.text('Action'));
      await tester.pumpAndSettle();
      expect(q.genreMode('Action'), GenreFilterMode.not);

      await tester.tap(find.text('Full filters'));
      await tester.pumpAndSettle();
      expect(openedDiscover, isTrue);

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(q, const DiscoverQuery());
    });

    test('AnimeQuery cycles off -> OR -> AND -> NOT -> off and evaluates genre rules', () {
      var q = const AnimeQuery();
      expect(q.genreMode('Action'), GenreFilterMode.off);

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.or);
      expect(q.genres, {'Action'});

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.and);
      expect(q.genres, isEmpty);
      expect(q.genresAnd, {'Action'});

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.not);
      expect(q.genresNot, {'Action'});

      q = q.cycleGenre('Action');
      expect(q.genreMode('Action'), GenreFilterMode.off);
      expect(q.activeFilters, 0);

      // (Action OR Sci-Fi) AND Fantasy AND NOT Romance
      const combo = AnimeQuery(
        genres: {'Action', 'Sci-Fi'},
        genresAnd: {'Fantasy'},
        genresNot: {'Romance'},
      );
      expect(combo.activeFilters, 4);
      expect(combo.matchesGenres(['Action', 'Fantasy']), isTrue);
      expect(combo.matchesGenres(['Sci-Fi', 'Fantasy']), isTrue);
      expect(combo.matchesGenres(['Comedy', 'Fantasy']), isFalse);
      expect(combo.matchesGenres(['Action', 'Sci-Fi']), isFalse);
      expect(combo.matchesGenres(['Action', 'Fantasy', 'Romance']), isFalse);

      // withoutAdult cleans adult genres from all 3 sets
      const withAdult = AnimeQuery(
        genres: {'Action', 'Hentai'},
        genresAnd: {'Hentai'},
        genresNot: {'Hentai', 'Ecchi'},
      );
      final clean = withAdult.withoutAdult(const {});
      expect(clean.genres, {'Action'});
      expect(clean.genresAnd, isEmpty);
      expect(clean.genresNot, {'Ecchi'});
    });
  });

  group('Complete Franchise', () {
    Media film(
      int id,
      String title,
      String date, {
      List<int> genres = const [27],
      int votes = 1000,
      String? poster = '/p.jpg',
    }) =>
        Media(
          id: id,
          title: title,
          isTv: false,
          posterPath: poster,
          year: date.length >= 4 ? date.substring(0, 4) : null,
          date: date,
          genreIds: genres,
          voteCount: votes,
        );

    test('MediaDetails.fromJson parses collection, keywords, date, and genreIds', () {
      final base = const Media(id: 4488, title: 'Friday the 13th', isTv: false);
      final d = MediaDetails.fromJson(base, {
        'id': 4488,
        'title': 'Friday the 13th',
        'release_date': '1980-05-09',
        'genres': [
          {'id': 27, 'name': 'Horror'},
        ],
        'belongs_to_collection': {
          'id': 9735,
          'name': 'Friday the 13th Collection',
          'poster_path': '/col.jpg',
        },
        'keywords': {
          'keywords': [
            {'id': 1, 'name': 'jason voorhees'},
            {'id': 2, 'name': 'slasher'},
          ],
        },
      });
      expect(d.collection?.id, 9735);
      expect(d.collection?.name, 'Friday the 13th Collection');
      expect(d.keywords.map((k) => k.name), ['jason voorhees', 'slasher']);
      expect(d.media.date, '1980-05-09');
      expect(d.media.year, '1980');
      expect(d.media.genreIds, [27]);
    });

    test('resolves Friday the 13th core collection, 2009 reboot, and Freddy vs. Jason in release order', () async {
      final f1 = film(4488, 'Friday the 13th', '1980-05-09');
      final f2 = film(9725, 'Friday the 13th Part 2', '1981-05-01');
      final f6 = film(10225, 'Friday the 13th Part VI: Jason Lives', '1986-08-01');
      final f10 = film(11470, 'Jason X', '2001-07-24');
      final fvj = film(6466, 'Freddy vs. Jason', '2003-08-15', votes: 2600);
      final reboot = film(13207, 'Friday the 13th', '2009-02-11', votes: 3100);
      final upcoming = film(99999, 'Friday the 13th: Crystal Lake', '', votes: 0);
      final doc = film(88888, 'Friday the 13th: Crystal Lake Memories', '2013-09-13', genres: const [99], votes: 400);
      final fanFilm = film(77777, 'Friday the 13th: Vengeance', '2019-09-13', genres: const [27], votes: 4);

      final source = FranchiseSource(
        fetchCollection: (id) async => id == 9735
            ? FranchiseCollectionData(id: 9735, name: 'Friday the 13th Collection', parts: [f10, f1, f6, f2, upcoming])
            : null,
        searchCollections: (_) async => const [MediaCollection(9735, 'Friday the 13th Collection')],
        searchMovies: (q) async {
          if (q.toLowerCase().contains('vs')) return [fvj];
          return [f1, reboot, doc, fanFilm];
        },
        lookupMovieCollection: (_) async => null,
      );

      final details = MediaDetails(
        media: f1,
        collection: const MediaCollection(9735, 'Friday the 13th Collection'),
        keywords: const [MediaKeyword(1, 'jason voorhees')],
      );
      final franchise = await FranchiseResolver.resolve(details, source: source);
      expect(franchise, isNotNull);
      expect(franchise!.name, 'Friday the 13th');
      expect(franchise.items.map((m) => m.id).toList(), [4488, 9725, 10225, 11470, 6466, 13207, 99999]);
    });

    test('resolves franchise starting from a standalone reboot or crossover without belongs_to_collection', () async {
      final f1 = film(4488, 'Friday the 13th', '1980-05-09');
      final f6 = film(10225, 'Friday the 13th Part VI: Jason Lives', '1986-08-01');
      final f10 = film(11470, 'Jason X', '2001-07-24');
      final reboot = film(13207, 'Friday the 13th', '2009-02-11', votes: 3100);
      final fvj = film(6466, 'Freddy vs. Jason', '2003-08-15', votes: 2600);
      final elm1 = film(377, 'A Nightmare on Elm Street', '1984-11-09');
      final elm2 = film(10014, "A Nightmare on Elm Street Part 2: Freddy's Revenge", '1985-11-01');
      final elm6 = film(11284, "Freddy's Dead: The Final Nightmare", '1991-09-13');
      final halloween = film(948, 'Halloween', '1978-10-24');

      final source = FranchiseSource(
        fetchCollection: (id) async => switch (id) {
          9735 => FranchiseCollectionData(id: 9735, name: 'Friday the 13th Collection', parts: [f1, f6, f10]),
          8581 => FranchiseCollectionData(id: 8581, name: 'A Nightmare on Elm Street Collection', parts: [elm1, elm2, elm6]),
          91361 => FranchiseCollectionData(id: 91361, name: 'Halloween Collection', parts: [halloween]),
          _ => null,
        },
        searchCollections: (q) async =>
            q.toLowerCase().contains('friday') ? const [MediaCollection(9735, 'Friday the 13th Collection')] : const [],
        searchMovies: (q) async => q.toLowerCase().contains('vs') ? [fvj] : [f1, reboot],
        lookupMovieCollection: (id) async => switch (id) {
          4488 => const MediaCollection(9735, 'Friday the 13th Collection'),
          377 => const MediaCollection(8581, 'A Nightmare on Elm Street Collection'),
          948 => const MediaCollection(91361, 'Halloween Collection'),
          _ => null,
        },
      );

      // Opening the 2009 reboot directly still finds the full franchise
      final fromReboot = await FranchiseResolver.resolve(MediaDetails(media: reboot), source: source);
      expect(fromReboot, isNotNull);
      expect(fromReboot!.items.map((m) => m.id).toList(), [4488, 10225, 11470, 6466, 13207]);

      // Opening Freddy vs. Jason directly pulls both connected franchises and ignores Halloween
      final fromCrossover = await FranchiseResolver.resolve(
        MediaDetails(media: fvj, recommendations: [halloween, f1, elm1]),
        source: source,
      );
      expect(fromCrossover, isNotNull);
      final ids = fromCrossover!.items.map((m) => m.id).toList();
      expect(ids, containsAll([4488, 377, 6466]));
      expect(ids, isNot(contains(948)));
      expect(ids, [4488, 377, 10014, 10225, 11284, 11470, 6466]);
    });

    test('merges reboot collections, guards short titles, and returns null for standalone films', () async {
      final h1 = film(948, 'Halloween', '1978-10-24');
      final h2 = film(11281, 'Halloween II', '1981-10-30');
      final rz1 = film(2082, 'Halloween', '2007-08-31');
      final rz2 = film(24150, 'Halloween II', '2009-08-28');

      final halloweenSource = FranchiseSource(
        fetchCollection: (id) async => switch (id) {
          91361 => FranchiseCollectionData(id: 91361, name: 'Halloween Collection', parts: [h1, h2]),
          126209 => FranchiseCollectionData(id: 126209, name: 'Halloween (Rob Zombie) Collection', parts: [rz1, rz2]),
          _ => null,
        },
        searchCollections: (_) async => const [
          MediaCollection(91361, 'Halloween Collection'),
          MediaCollection(126209, 'Halloween (Rob Zombie) Collection'),
        ],
        searchMovies: (_) async => const [],
        lookupMovieCollection: (_) async => null,
      );
      final hal = await FranchiseResolver.resolve(
        MediaDetails(media: h1, collection: const MediaCollection(91361, 'Halloween Collection')),
        source: halloweenSource,
      );
      expect(hal!.items.map((m) => m.id).toList(), [948, 11281, 2082, 24150]);

      // Short franchise title "It" must not falsely pull in "It Follows"
      final it1 = film(346364, 'It', '2017-09-06');
      final it2 = film(474350, 'It Chapter Two', '2019-09-04');
      final itFollows = film(270303, 'It Follows', '2014-05-17', votes: 6000);
      final itSource = FranchiseSource(
        fetchCollection: (_) async => FranchiseCollectionData(id: 477962, name: 'It Collection', parts: [it1, it2]),
        searchCollections: (_) async => const [MediaCollection(477962, 'It Collection')],
        searchMovies: (_) async => [it1, it2, itFollows],
        lookupMovieCollection: (_) async => null,
      );
      final itFranchise = await FranchiseResolver.resolve(
        MediaDetails(media: it1, collection: const MediaCollection(477962, 'It Collection')),
        source: itSource,
      );
      expect(itFranchise!.items.map((m) => m.id).toList(), [346364, 474350]);

      // Standalone movie returns null
      final inception = film(27205, 'Inception', '2010-07-15', genres: const [28, 878]);
      final standalone = await FranchiseResolver.resolve(
        MediaDetails(media: inception),
        source: FranchiseSource(
          fetchCollection: (_) async => null,
          searchCollections: (_) async => const [],
          searchMovies: (_) async => const [],
          lookupMovieCollection: (_) async => null,
        ),
      );
      expect(standalone, isNull);
    });
  });

  group('Content Warning', () {
    test('MediaDetails.fromJson parses TV keywords.results and rating descriptors', () {
      const base = Media(id: 1396, title: 'Breaking Bad', isTv: true);
      final d = MediaDetails.fromJson(base, {
        'id': 1396,
        'name': 'Breaking Bad',
        'first_air_date': '2008-01-20',
        'genres': [
          {'id': 18, 'name': 'Drama'},
          {'id': 80, 'name': 'Crime'},
        ],
        'content_ratings': {
          'results': [
            {
              'iso_3166_1': 'US',
              'rating': 'TV-MA',
              'descriptors': ['Violence', 'Strong Language'],
            },
          ],
        },
        'keywords': {
          'results': [
            {'id': 1, 'name': 'drug cartel'},
            {'id': 2, 'name': 'meth'},
            {'id': 3, 'name': 'murder'},
          ],
        },
      });
      expect(d.certification, 'TV-MA');
      expect(d.ratingDescriptors, containsAll(['Violence', 'Strong Language']));
      expect(d.keywords.map((k) => k.name), containsAll(['drug cartel', 'meth', 'murder']));

      final w = ContentWarningResolver.fromTmdb(d);
      expect(w.rating, 'TV-MA');
      expect(w.levelOf(AdvisoryCategory.violence), AdvisorySeverity.moderate);
      expect(w.levelOf(AdvisoryCategory.profanity), AdvisorySeverity.severe);
      expect(w.levelOf(AdvisoryCategory.alcoholDrugs), AdvisorySeverity.severe);
    });

    test('ContentWarningResolver calibrates R horror, PG-13 action, G family, and anime tags', () {
      // R horror with slasher + nudity + drinking
      final rHorror = ContentWarningResolver.fromTmdb(
        const MediaDetails(
          media: Media(id: 4488, title: 'Friday the 13th', isTv: false),
          certification: 'R',
          genres: ['Horror'],
          keywords: [
            MediaKeyword(1, 'slasher'),
            MediaKeyword(2, 'nudity'),
            MediaKeyword(3, 'drinking'),
          ],
        ),
      );
      expect(rHorror.levelOf(AdvisoryCategory.violence), AdvisorySeverity.severe);
      expect(rHorror.levelOf(AdvisoryCategory.profanity), AdvisorySeverity.moderate);
      expect(rHorror.levelOf(AdvisoryCategory.nudity), AdvisorySeverity.moderate);
      expect(rHorror.levelOf(AdvisoryCategory.alcoholDrugs), AdvisorySeverity.mild);

      // PG-13 caps severities at moderate
      final pg13 = ContentWarningResolver.fromTmdb(
        const MediaDetails(
          media: Media(id: 155, title: 'The Dark Knight', isTv: false),
          certification: 'PG-13',
          genres: ['Action', 'Crime', 'Drama'],
          keywords: [MediaKeyword(1, 'gore'), MediaKeyword(2, 'murder')],
        ),
      );
      expect(pg13.levelOf(AdvisoryCategory.violence), AdvisorySeverity.moderate);
      expect(pg13.levelOf(AdvisoryCategory.profanity), AdvisorySeverity.mild);

      // G family stays empty (no distracting warning)
      final gFamily = ContentWarningResolver.fromTmdb(
        const MediaDetails(
          media: Media(id: 862, title: 'Toy Story', isTv: false),
          certification: 'G',
          genres: ['Animation', 'Family', 'Comedy'],
          keywords: [MediaKeyword(1, 'toys'), MediaKeyword(2, 'friendship')],
        ),
      );
      expect(gFamily.isEmpty, isTrue);

      // Anime crowd-voted tags
      final animeWarn = ContentWarningResolver.fromAnime(
        const Anime(
          id: 16498,
          romaji: 'Shingeki no Kyojin',
          english: 'Attack on Titan',
          genres: ['Action', 'Drama', 'Horror'],
          tags: [
            (name: 'Gore', rank: 90, spoiler: false),
            (name: 'Alcohol', rank: 40, spoiler: false),
          ],
        ),
      );
      expect(animeWarn.rating, 'TV-MA');
      expect(animeWarn.levelOf(AdvisoryCategory.violence), AdvisorySeverity.severe);
      expect(animeWarn.levelOf(AdvisoryCategory.alcoholDrugs), AdvisorySeverity.mild);

      final wholesomeAnime = ContentWarningResolver.fromAnime(
        const Anime(id: 1, romaji: 'Yuru Camp', genres: ['Comedy', 'Slice of Life']),
      );
      expect(wholesomeAnime.isEmpty, isTrue);
    });

    testWidgets('ContentWarningOverlay renders Netflix-style categories and severities cleanly', (tester) async {
      const warning = ContentWarning(
        rating: 'TV-MA',
        levels: {
          AdvisoryCategory.violence: AdvisorySeverity.moderate,
          AdvisoryCategory.profanity: AdvisorySeverity.moderate,
          AdvisoryCategory.nudity: AdvisorySeverity.mild,
          AdvisoryCategory.alcoholDrugs: AdvisorySeverity.mild,
        },
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: ContentWarningOverlay(warning: warning, visible: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CONTENT WARNING'), findsOneWidget);
      expect(find.text('TV-MA'), findsOneWidget);
      expect(find.text('VIOLENCE'), findsOneWidget);
      expect(find.text('PROFANITY'), findsOneWidget);
      expect(find.text('NUDITY'), findsOneWidget);
      expect(find.text('ALCOHOL/DRUGS'), findsOneWidget);
      expect(find.text('moderate'), findsNWidgets(2));
      expect(find.text('mild'), findsNWidgets(2));
      expect(find.byType(IgnorePointer), findsWidgets);

      final opacityWidget = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
      expect(opacityWidget.opacity, 1);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: ContentWarningOverlay(warning: warning, visible: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final hiddenOpacity = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
      expect(hiddenOpacity.opacity, 0);
    });
  });

  group('Game Controller', () {
    test('GamepadStickMapper applies deadzone hysteresis and dominant-axis lock cleanly', () {
      final stick = GamepadStickMapper();
      expect(stick.update(0.3, 0.2), (null, null));
      expect(stick.update(0.5, 0.0), (null, null));

      // Engages right at >= 0.55 and stays held inside hysteresis band (0.42 > 0.35)
      expect(stick.update(0.7, 0.2), (null, GamepadButton.right));
      expect(stick.update(0.42, 0.1), (null, null));

      // Snapping directly to left releases right and presses left atomically
      expect(stick.update(-0.8, 0.0), (GamepadButton.right, GamepadButton.left));

      // Dropping below release threshold (0.35) releases cleanly
      expect(stick.update(-0.2, 0.0), (GamepadButton.left, null));
      expect(stick.active, isNull);

      // Vertical dominant axis wins cleanly
      expect(stick.update(0.25, 0.85), (null, GamepadButton.up));
      expect(stick.reset(), GamepadButton.up);
      expect(stick.active, isNull);
    });

    testWidgets('GamepadService dispatches clean key edges, repeats directions only, and releases all on reset', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.initialize();
      AppSettings.gameController.set(true);

      final events = <KeyEvent>[];
      final gp = GamepadService.instance;
      gp.releaseAll();
      gp.setTestDispatcher(events.add);
      addTearDown(() {
        gp.releaseAll();
        gp.setTestDispatcher(null);
      });

      // Face button A sends KeyDown + KeyUp and never spams repeats when held
      gp.handleButton(GamepadButton.a, down: true);
      await tester.pump(const Duration(milliseconds: 600));
      expect(events.length, 1);
      expect(events.single, isA<KeyDownEvent>());
      expect(events.single.logicalKey, LogicalKeyboardKey.gameButtonA);

      gp.handleButton(GamepadButton.a, down: false);
      expect(events.length, 2);
      expect(events.last, isA<KeyUpEvent>());

      // Opposite direction releases left before pressing right
      events.clear();
      gp.handleButton(GamepadButton.left, down: true);
      gp.handleButton(GamepadButton.right, down: true);
      expect(events.map((e) => (e.runtimeType, e.logicalKey)).toList(), [
        (KeyDownEvent, LogicalKeyboardKey.arrowLeft),
        (KeyUpEvent, LogicalKeyboardKey.arrowLeft),
        (KeyDownEvent, LogicalKeyboardKey.arrowRight),
      ]);

      // Holding right repeats cleanly after initial delay
      await tester.pump(const Duration(milliseconds: 500));
      expect(events.whereType<KeyRepeatEvent>().where((e) => e.logicalKey == LogicalKeyboardKey.arrowRight).isNotEmpty, isTrue);

      // releaseAll cancels repeats and emits KeyUp cleanly
      gp.releaseAll();
      final countAfterRelease = events.length;
      expect(events.last, isA<KeyUpEvent>());
      expect(events.last.logicalKey, LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 400));
      expect(events.length, countAfterRelease);

      // Shoulder/trigger/start mappings
      events.clear();
      for (final btn in const [
        GamepadButton.b,
        GamepadButton.x,
        GamepadButton.y,
        GamepadButton.lb,
        GamepadButton.rb,
        GamepadButton.lt,
        GamepadButton.rt,
        GamepadButton.start,
      ]) {
        gp.handleButton(btn, down: true);
        gp.handleButton(btn, down: false);
      }
      expect(
        events.whereType<KeyDownEvent>().map((e) => e.logicalKey).toList(),
        [
          LogicalKeyboardKey.gameButtonB,
          LogicalKeyboardKey.gameButtonX,
          LogicalKeyboardKey.mediaPlayPause,
          LogicalKeyboardKey.mediaTrackPrevious,
          LogicalKeyboardKey.mediaTrackNext,
          LogicalKeyboardKey.mediaRewind,
          LogicalKeyboardKey.mediaFastForward,
          LogicalKeyboardKey.mediaPlayPause,
        ],
      );

      // Disabling setting ignores new presses
      events.clear();
      AppSettings.gameController.set(false);
      gp.handleButton(GamepadButton.a, down: true);
      expect(events, isEmpty);
      AppSettings.gameController.set(true);
    });

    testWidgets('GamepadService drives real Flutter FocusManager traversal and button activation end-to-end', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.initialize();
      AppSettings.gameController.set(true);

      final gp = GamepadService.instance;
      gp.setTestDispatcher(null);
      gp.releaseAll();
      addTearDown(gp.releaseAll);

      var pressedFirst = 0;
      var pressedSecond = 0;
      final focus1 = FocusNode(debugLabel: 'btn1');
      final focus2 = FocusNode(debugLabel: 'btn2');
      addTearDown(() {
        focus1.dispose();
        focus2.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                ElevatedButton(focusNode: focus1, onPressed: () => pressedFirst++, child: const Text('First')),
                ElevatedButton(focusNode: focus2, onPressed: () => pressedSecond++, child: const Text('Second')),
              ],
            ),
          ),
        ),
      );
      focus1.requestFocus();
      await tester.pump();
      expect(focus1.hasPrimaryFocus, isTrue);

      // Press right on controller -> moves focus to Second button
      gp.handleButton(GamepadButton.right, down: true);
      gp.handleButton(GamepadButton.right, down: false);
      await tester.pump();
      expect(focus2.hasPrimaryFocus, isTrue);

      // Press A / Cross on controller -> activates Second button
      gp.handleButton(GamepadButton.a, down: true);
      gp.handleButton(GamepadButton.a, down: false);
      await tester.pump();
      expect(pressedFirst, 0);
      expect(pressedSecond, 1);
    });
  });

  group('Private Friends, E2E Encrypted Chat & Watch Together Sync', () {
    test('PeerCrypto performs ECDH P-256 + AES-256-GCM and rejects tampering or wrong keys', () {
      final david = PeerCrypto.generateKeyPair();
      final alex = PeerCrypto.generateKeyPair();
      final eve = PeerCrypto.generateKeyPair();

      final keyA = PeerCrypto.deriveSharedAesKey(david.privateKey, alex.publicKey);
      final keyB = PeerCrypto.deriveSharedAesKey(alex.privateKey, david.publicKey);
      final keyEve = PeerCrypto.deriveSharedAesKey(eve.privateKey, alex.publicKey);
      expect(keyA, equals(keyB));
      expect(keyA, isNot(equals(keyEve)));

      final topicA = PeerCrypto.derivePairTopic(david.privateKey, alex.publicKey);
      final topicB = PeerCrypto.derivePairTopic(alex.privateKey, david.publicKey);
      expect(topicA, equals(topicB));
      expect(PeerCrypto.safetyCode(david.publicKey, alex.publicKey), equals(PeerCrypto.safetyCode(alex.publicKey, david.publicKey)));

      final payload = {'type': 'chat', 'text': 'Top secret movie night'};
      final ct1 = PeerCrypto.encryptJson(payload, keyA);
      final ct2 = PeerCrypto.encryptJson(payload, keyA);
      expect(ct1, isNot(equals(ct2))); // fresh random nonce each time
      expect(ct1.contains('Top secret'), isFalse);

      expect(PeerCrypto.decryptJson(ct1, keyB), equals(payload));
      expect(PeerCrypto.decryptJson(ct1, keyEve), isNull);

      // Tampering a byte must fail GCM authentication
      final tamperedBytes = PeerCrypto.decodeBase64Url(ct1);
      tamperedBytes[tamperedBytes.length - 1] ^= 0xff;
      expect(PeerCrypto.decryptJson(PeerCrypto.encodeBase64Url(tamperedBytes), keyB), isNull);

      // Friend code round-trip
      final code = PeerCrypto.encodeFriendCode(name: 'David', publicKey: david.publicKey);
      final parsed = PeerCrypto.parseFriendCode(code);
      expect(parsed, isNotNull);
      expect(parsed!.name, 'David');
      expect(parsed.publicKey, equals(david.publicKey));
      expect(PeerCrypto.parseFriendCode('invalid-code'), isNull);
    });

    test('Two peers exchange encrypted friend requests, persistent chat, 12:34 invite, Ready-Barrier, skip intro, buffering, and episode switch', () async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.initialize();

      final bus = _InMemoryPeerBus();
      final david = PeerFriendsService(transport: bus.createClient(), storagePrefix: 'test_david');
      final alex = PeerFriendsService(transport: bus.createClient(), storagePrefix: 'test_alex');
      addTearDown(() {
        david.dispose();
        alex.dispose();
      });

      await david.initialize();
      await alex.initialize();
      await david.setDisplayName('David');
      await alex.setDisplayName('Alex');

      // 1. Alex adds David via David's Friend Code -> David receives encrypted request & accepts
      final addRes = await alex.addFriendByCode(david.myFriendCode);
      expect(addRes.ok, isTrue);
      expect(david.friends.value.length, 1);
      expect(david.friends.value.first.status, PeerFriendStatus.incoming);
      expect(david.friends.value.first.name, 'Alex');

      await david.acceptFriend(alex.myPeerId);
      expect(david.friends.value.first.status, PeerFriendStatus.accepted);
      expect(alex.friends.value.first.status, PeerFriendStatus.accepted);

      // 2. End-to-end encrypted chat (relay never sees plaintext) + persistence
      await alex.sendChatMessage(david.myPeerId, 'Secret hello from Alex!');
      expect(bus.wireLog.any((raw) => raw.contains('Secret hello')), isFalse);
      expect(david.messages.value[alex.myPeerId]?.last.text, 'Secret hello from Alex!');
      expect(david.friends.value.first.unread, 1);

      // Simulate David reopening the app: friend list & messages persist cleanly
      final davidReloaded = PeerFriendsService(transport: bus.createClient(), storagePrefix: 'test_david');
      addTearDown(davidReloaded.dispose);
      await davidReloaded.initialize();
      expect(davidReloaded.friends.value.first.name, 'Alex');
      expect(davidReloaded.messages.value[alex.myPeerId]?.last.text, 'Secret hello from Alex!');

      // 3. David asks Alex to watch Friday the 13th at 12:34 (754s)
      final davidCmds = <PeerSyncCommand>[];
      final alexCmds = <PeerSyncCommand>[];
      final subD = david.syncCommands.listen(davidCmds.add);
      final subA = alex.syncCommands.listen(alexCmds.add);
      addTearDown(() async {
        await subD.cancel();
        await subA.cancel();
      });

      const movie = Media(id: 4488, title: 'Friday the 13th', isTv: false, year: '1980');
      await david.sendWatchInvite(friendId: alex.myPeerId, media: movie, positionSeconds: 754);

      final invite = alex.incomingInvite.value;
      expect(invite, isNotNull);
      expect(invite!.fromName, 'David');
      expect(invite.media.title, 'Friday the 13th');
      expect(invite.formattedPosition, '12:34');

      // 4. Alex presses Yes -> David waits -> Alex finishes loading & sends Ready -> BOTH get GO at 754s
      await alex.acceptIncomingInvite(invite);
      await Future<void>.delayed(Duration.zero);
      expect(david.activeSession.value?.phase, PeerSyncPhase.waitingForFriend);
      expect(davidCmds.any((c) => c.action == PeerSyncAction.pause), isTrue);

      await alex.notifyPlayerReady(754);
      await Future<void>.delayed(Duration.zero);
      expect(david.activeSession.value?.phase, PeerSyncPhase.synced);
      expect(alex.activeSession.value?.phase, PeerSyncPhase.synced);
      expect(davidCmds.any((c) => c.action == PeerSyncAction.go && c.position == 754), isTrue);
      expect(alexCmds.any((c) => c.action == PeerSyncAction.go && c.position == 754), isTrue);

      // 5. Bidirectional sync: Alex skips intro -> David receives skip command
      await alex.sendSyncAction(action: PeerSyncAction.skip, position: 842, playing: true, label: 'skipped intro');
      await Future<void>.delayed(Duration.zero);
      expect(davidCmds.last.action, PeerSyncAction.skip);
      expect(davidCmds.last.position, 842);
      expect(davidCmds.last.label, 'skipped intro');

      // 6. Buffering auto-wait
      await alex.sendBuffering(buffering: true, position: 850);
      await Future<void>.delayed(Duration.zero);
      expect(davidCmds.last.action, PeerSyncAction.buffering);
      expect(davidCmds.last.buffering, isTrue);

      // 7. Episode switch sync
      const show = Media(id: 1396, title: 'Breaking Bad', isTv: true);
      await david.sendEpisodeChange(media: show, season: 1, episode: 2, episodeName: "Cat's in the Bag...");
      await Future<void>.delayed(Duration.zero);
      expect(alexCmds.last.action, PeerSyncAction.episode);
      expect(alexCmds.last.season, 1);
      expect(alexCmds.last.episode, 2);
    });

    testWidgets('FriendsEdgeDrawer expands from center-right and triggers Ask at live timestamp', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.initialize();

      final svc = PeerFriendsService.instance;
      final alexKp = PeerCrypto.generateKeyPair();
      final alexFriend = PeerFriend(
        peerId: alexKp.peerId,
        name: 'Alex',
        publicKeyB64: alexKp.publicKeyB64,
        status: PeerFriendStatus.accepted,
        addedAtMs: DateTime.now().millisecondsSinceEpoch,
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      );
      final prevFriends = svc.friends.value;
      svc.friends.value = [alexFriend];
      addTearDown(() => svc.friends.value = prevFriends);

      final pos = ValueNotifier<Duration>(const Duration(minutes: 12, seconds: 34));
      addTearDown(pos.dispose);
      PeerFriend? asked;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              children: [
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  child: FriendsEdgeDrawer(
                    title: 'Friday the 13th',
                    position: pos,
                    onAskFriend: (f) async => asked = f,
                    onSyncNow: () {},
                    onLeaveSession: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // By default on desktop, the Friends tab stays completely hidden until cursor enters the right edge.
      expect(find.byIcon(Icons.people_alt_rounded), findsNothing);
      expect(find.text('Watch with Friends'), findsNothing);

      final hoverZone = find.byKey(const ValueKey('friends_edge_hover_zone'));
      expect(hoverZone, findsOneWidget);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(hoverZone));
      await tester.pumpAndSettle();

      expect(find.text('Watch with Friends'), findsOneWidget);
      expect(find.text('12:34'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);

      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      expect(asked?.peerId, alexFriend.peerId);

      // Moving the cursor back away hides the drawer and handle completely again.
      await mouse.moveTo(const Offset(10, 10));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text('Watch with Friends'), findsNothing);
      expect(find.byIcon(Icons.people_alt_rounded), findsNothing);
    });
  });

  group('Video Brightness', () {
    test('clamps brightness range and maps to mpv brightness/gamma and fallback tint', () {
      expect(clampVideoBrightness(20), 50);
      expect(clampVideoBrightness(100), 100);
      expect(clampVideoBrightness(250), 200);

      expect(videoBrightnessMpvProps(100), (brightness: 0, gamma: 0));

      final boosted = videoBrightnessMpvProps(150);
      expect(boosted.brightness, greaterThan(0));
      expect(boosted.gamma, greaterThan(boosted.brightness));

      final maxBoost = videoBrightnessMpvProps(200);
      expect(maxBoost.brightness, 25);
      expect(maxBoost.gamma, 55);

      final dimmed = videoBrightnessMpvProps(50);
      expect(dimmed.brightness, lessThan(0));
      expect(dimmed.gamma, lessThan(0));

      expect(videoBrightnessOverlayTint(100), isNull);
      expect(videoBrightnessOverlayTint(60), isNotNull);
      expect(videoBrightnessOverlayTint(160), isNotNull);
    });

    test('AppSettings.videoBrightness defaults to 100, persists, and clamps invalid stored values', () async {
      AppSettings.videoBrightness.value = AppSettings.videoBrightness.fallback;
      SharedPreferences.setMockInitialValues({});
      await AppSettings.initialize();
      expect(AppSettings.videoBrightness.value, 100);

      SharedPreferences.setMockInitialValues({'device.brightness': 999});
      await AppSettings.initialize();
      expect(AppSettings.videoBrightness.value, 200);

      SharedPreferences.setMockInitialValues({'device.brightness': 10});
      await AppSettings.initialize();
      expect(AppSettings.videoBrightness.value, 50);

      AppSettings.videoBrightness.set(145);
      expect(AppSettings.videoBrightness.value, 145);
      AppSettings.videoBrightness.set(100);
    });

    testWidgets('VideoBrightnessPopover adjusts presets, steppers, reset, and renders HUD', (tester) async {
      var level = 100;
      var closed = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setLocal) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VideoBrightnessPopover(
                    percent: level,
                    onChanged: (next) => setLocal(() => level = next),
                    onClose: () => closed = true,
                  ),
                  VideoBrightnessHud(percent: level),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Reset'), findsNothing);
      await tester.tap(find.text('160%'));
      await tester.pumpAndSettle();
      expect(level, 160);
      expect(find.text('Reset'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pumpAndSettle();
      expect(level, 165);

      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(level, 100);
      expect(find.text('Reset'), findsNothing);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
    });
  });

  group('Plugin Quick Updates', () {
    test('parses GitHub plugin release assets, digests, dates, and rejects untrusted/draft entries', () {
      expect(normalizeReleaseTag('v2.9.0'), '2.9.0');
      expect(normalizeReleaseTag('2.8.1'), '2.8.1');
      expect(parseOfficialPubspecVersion('name: vyse_tv\nversion: 1.0.8+9\n'), '1.0.8');
      expect(parseOfficialPubspecVersion('name: vyse_tv\n'), isNull);
      expect(compareVersions('2.9.0', '2.8.0'), greaterThan(0));
      expect(compareVersions('2.8.0', '2.8.0'), 0);
      expect(Updater.instance.isPlugins, isFalse);
      expect(Updater.plugins.isPlugins, isTrue);
      expect(Updater.instance.label, 'VyseTV');
      expect(Updater.plugins.label, "David's Plugins");

      expect(pluginPlatformKeyForAsset('VyseTV-plugins-macos.dmg'), 'macos');
      expect(pluginPlatformKeyForAsset('VyseTV-plugins-windows-x64.zip'), 'windows-x64');
      expect(pluginPlatformKeyForAsset('VyseTV-plugins-linux-x86_64.AppImage'), 'linux-x64');
      expect(pluginPlatformKeyForAsset('VyseTV-plugins-linux-aarch64.AppImage'), 'linux-arm64');
      expect(pluginPlatformKeyForAsset('VyseTV-plugins-android-arm64.apk'), 'android-arm64-v8a');
      expect(pluginPlatformKeyForAsset('VyseTV-plugins-android-armv7.apk'), 'android-armeabi-v7a');
      expect(pluginPlatformKeyForAsset('VyseTV-plugins-android-x86_64.apk'), 'android-x86_64');
      expect(pluginPlatformKeyForAsset('VyseTV-plugins-ios-unsigned.ipa'), 'ios');
      expect(pluginPlatformKeyForAsset('random.txt'), isNull);

      final fakeSha = 'a' * 64;
      expect(parseAssetSha256('sha256:$fakeSha'), fakeSha);
      expect(parseAssetSha256('invalid'), isNull);

      expect(isTrustedPluginDownloadUrl('https://github.com/2wnontop/davids-vysetv-plugins/releases/download/v2.9.0/VyseTV-plugins-macos.dmg'), isTrue);
      expect(isTrustedPluginDownloadUrl('http://github.com/file.dmg'), isFalse);
      expect(isTrustedPluginDownloadUrl('https://evil.example.com/file.dmg'), isFalse);

      // Drafts and prereleases are ignored
      expect(parseGithubPluginRelease({'draft': true, 'tag_name': 'v9.0.0'}), isNull);
      expect(parseGithubPluginRelease({'prerelease': true, 'tag_name': 'v9.0.0'}), isNull);

      final info = parseGithubPluginRelease({
        'tag_name': 'v2.9.0',
        'name': "David's VyseTV Plugins (v2.9.0)",
        'published_at': '2026-12-03T10:15:00Z',
        'html_url': 'https://github.com/2wnontop/davids-vysetv-plugins/releases/tag/v2.9.0',
        'body': '## What is new\n- **Video brightness** boost\n- Hover-only [Friends](https://github.com/2wnontop/davids-vysetv-plugins)',
        'assets': [
          {
            'name': 'VyseTV-plugins-macos.dmg',
            'size': 123456789,
            'digest': 'sha256:$fakeSha',
            'browser_download_url': 'https://github.com/2wnontop/davids-vysetv-plugins/releases/download/v2.9.0/VyseTV-plugins-macos.dmg',
          },
          {
            'name': 'VyseTV-plugins-windows-x64.zip',
            'size': 98765432,
            'browser_download_url': 'https://github.com/2wnontop/davids-vysetv-plugins/releases/download/v2.9.0/VyseTV-plugins-windows-x64.zip',
          },
          {
            'name': 'VyseTV-plugins-android-arm64.apk',
            'size': 45000000,
            'browser_download_url': 'https://evil.example.com/fake.apk',
          },
        ],
      });

      expect(info, isNotNull);
      expect(info!.version, '2.9.0');
      expect(info.date, '2026-12-03');
      expect(info.notes, contains('Video brightness boost'));
      expect(info.notes, isNot(contains('**')));
      expect(info.files['macos']?.sha256, fakeSha);
      expect(info.files['windows-x64']?.sha256, isNull);
      expect(info.files['windows-x64']?.size, 98765432);
      expect(info.files.containsKey('android-arm64-v8a'), isFalse);
    });

    testWidgets('showUpdateDialog displays quick plugin update popup with Update now, Later, and Skip', (tester) async {
      final up = Updater.plugins;
      final prevCurrent = up.current;
      final prevInfo = up.info;
      final prevStage = up.stage;
      final prevShown = up.shownThisRun;
      addTearDown(() {
        up.current = prevCurrent;
        up.info = prevInfo;
        up.stage = prevStage;
        up.shownThisRun = prevShown;
      });

      up.current = '2.9.0';
      up.info = const UpdateInfo(
        version: '2.10.0',
        notes: 'Faster updates and hover-only Friends drawer.',
        date: '2026-12-03',
        files: {},
        page: kPluginReleasesPageUrl,
      );
      up.stage = UpdateStage.available;
      up.shownThisRun = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showUpdateDialog(context, updater: up),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text("David's Plugins 2.10.0 is ready"), findsOneWidget);
      expect(find.text('Faster updates and hover-only Friends drawer.'), findsOneWidget);
      expect(find.text('Update now'), findsOneWidget);
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Skip this version'), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.text("David's Plugins 2.10.0 is ready"), findsNothing);
    });

    test('AppSettings.peerFriends toggles cleanly and defaults to true', () async {
      AppSettings.peerFriends.value = AppSettings.peerFriends.fallback;
      SharedPreferences.setMockInitialValues({});
      await AppSettings.initialize();
      expect(AppSettings.peerFriends.value, isTrue);

      AppSettings.peerFriends.set(false);
      expect(AppSettings.peerFriends.value, isFalse);
      AppSettings.peerFriends.set(true);
    });
  });
}

class _InMemoryPeerBus {
  final _clients = <_InMemoryPeerTransport>[];
  final wireLog = <String>[];

  PeerTransport createClient() {
    final c = _InMemoryPeerTransport(this);
    _clients.add(c);
    return c;
  }

  void _broadcast(String topic, String body) {
    wireLog.add(body);
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final c in _clients.toList()) {
      c._deliver(topic, body, nowSec);
    }
  }
}

class _InMemoryPeerTransport implements PeerTransport {
  _InMemoryPeerTransport(this._bus);
  final _InMemoryPeerBus _bus;
  Set<String> _topics = const {};
  void Function(String topic, String body, int timeSec)? _onMessage;

  @override
  Future<void> publish(String topic, String body, {required bool cache}) async {
    _bus._broadcast(topic, body);
  }

  @override
  void subscribe(
    Set<String> topics, {
    required int sinceEpochSec,
    required void Function(String topic, String body, int timeSec) onMessage,
  }) {
    _topics = Set<String>.from(topics);
    _onMessage = onMessage;
  }

  void _deliver(String topic, String body, int timeSec) {
    if (_topics.contains(topic)) _onMessage?.call(topic, body, timeSec);
  }

  @override
  void dispose() {
    _bus._clients.remove(this);
  }
}
