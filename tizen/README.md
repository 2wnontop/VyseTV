# VyseTV on Samsung TVs (Tizen)

The app's Tizen side: a C# app (a Samsung TV takes no other kind) that starts Flutter. Everything
VyseTV does is the same Dart as on every other platform; what differs on a Samsung TV is asked at
run time (`lib/core/platform/tizen_tv.dart`, from the build's `--dart-define=VYSE_TIZEN=true`).

Video plays through the TV's own player, by Samsung's plugin for it (`video_player_avplay`), in
`lib/mpv/player/platform/player_tizen.dart`: the TV fetches, decodes and shows the picture under
the app, with its own HDR and sound settings. Audio tracks switch in the TV's player. Subtitle
tracks inside the video are switched on there and drawn by the app (text, and the pictures a
Blu-ray's subtitles are); subtitle files are read and drawn by the app, in time with the film.

## Which package for which TV

Samsung's player plugin carries a library for each Tizen version, so there is a package for each:

| Package | Tizen | Samsung TVs from |
|:-|:-|:-|
| `VyseTV-<version>-tizen6.0.tpk` | 6.0 | 2021 |
| `VyseTV-<version>-tizen6.5.tpk` | 6.5 to 9.0 | 2022, 2023, 2024, 2025 |
| `VyseTV-<version>-tizen10.0.tpk` | 10.0 | 2026 |

TVs from before 2021 (Tizen 5.5 and older) are not covered: flutter-tizen and Samsung's player
plugin start at Tizen 6.0.

## Building

On GitHub: a push whose message has `[tizen]` (the `tizen` job in .github/workflows/build.yml).
The packages are the job's `vysetv-tizen` artifact. On a Linux PC (Ubuntu 22.04):

    bash tool/tizen/setup.sh --accept-tizen-sdk-license
    bash tool/tizen/build.sh            # or: bash tool/tizen/build.sh 6.5

`setup.sh` installs the Tizen SDK's command-line tools, flutter-tizen at the release made from
this project's own Flutter (3.47.1), and a signing profile with a certificate made there.
`build.sh` builds each package in its own copy of the app (`tool/tizen/stage.py`, which adds the
Tizen sides of a few plugins without touching the repository's pubspec) and looks inside it.

## Putting it on a TV

1. On the TV: Apps, then type 1 2 3 4 5 with the remote. Turn Developer mode on, enter the
   computer's address (Host PC IP), and restart the TV.
2. On the computer, with the Tizen SDK's tools (the VS Code extension for Tizen, or the
   command-line tools `setup.sh` installs):

       sdb connect <the TV's address>
       tizen install -n VyseTV-<version>-tizen6.5.tpk -t <the TV's name from: sdb devices>

The packages are signed with a certificate made on GitHub. Many TVs, the newer ones above all,
install only a package signed with a Samsung certificate made for that TV (it names the TV's
DUID). Then: in the Tizen tools' Certificate Manager, make a Samsung certificate with the TV
connected (its DUID is filled in), and sign the package again with it:

    tizen package -t tpk -s <your certificate profile> -- VyseTV-<version>-tizen6.5.tpk

## What is proven

- The packages are built on GitHub, and each is looked inside (`tool/tizen/look_inside.py`).
- The player's logic is tested on a PC with a stand-in for Samsung's plugin
  (`test/tizen_player_test.dart`): opening, where it starts, the tracks, switching the audio
  track, subtitles inside the video (text and pictures) and from files, the subtitle delay,
  seeking, speed, the end of a film, faults, where the picture goes, and the app going to the
  background and back.
- One tester's 2025 set on Tizen 8 (27 November 2026, the Tizen 6.5 package): it installs and
  starts every time, the remote works (slow at times), and video plays. Three things went wrong,
  each changed since and not yet tried there:
  - After fast-forwarding, the subtitles went out of step, and "Playback stopped (Not supported
    media format)" stayed on screen over a film that played on. The TV's player reports faults
    it carries on from, and any of them ended the film here. Now a fault ends the film only if
    the TV's player has really stopped, and the subtitles follow the TV's own position rather
    than its playing and loading events.
  - VyseTV's own servers' links stopped with a line of the TV's media framework
    (`gstbasesrc.c … gst_base_src_loop`). Not explained yet. The relay on the TV now names each
    piece of a stream by what it is (`.ts`, `.m4s`, `.vtt`) and sends it with that type, the
    fault is shown in words, and the report card says what the TV's player asked of the relay
    and what the real address answered.
  - AIOStreams' own messages (its "[❌]" entries when a debrid service fails) showed as sources
    that open in the browser, and the browser closed again. They are shown as messages now, and
    on a TV a web link is a QR code to open on a phone.
- The second round on the same set (27 November, later): a 4K film after a while of browsing
  ended the app (the TV's out-of-memory killer); music looked songs up and never played them;
  catalogues and lists were slow; season numbers sat over Play and Save, and "History" was cut
  to "Historv"; the hero's picture came seconds after its words; an id under every Live TV
  channel; two outlines on the playing channel; the keyboard over Manga's search. Changed since,
  not yet tried there: the app is laid out at 960 by 540 points as on an Android TV
  (`App.cs` sets the scale; Samsung's engine gave a TV 1.6, so 1200 by 675) and text at the
  app's own size; while a film plays, the pictures nothing shows are let go (the TV's player
  shares the app's memory: `lib/core/platform/tv_memory.dart`); the hero takes TMDB's 1280-wide
  picture; big addon answers are read off the interface's thread; ids are left out of guide
  lines; a focused text box goes to the top part of the page. Music is not explained yet: the
  TV's player may not take the audio format the lookup chooses.
- Scraper plugins and torrents are built for the TV and not reported on yet: the engine inside a
  C# app's process is the least certain part. Samsung's player plugin does not run on the TV
  emulator, so there is no video without a real TV.

## The TV's own libraries

Besides Flutter's, each package carries two libraries built for the TV by
`tool/tizen/native.sh` (32-bit ARM, against Tizen 6.0, so they load on every newer TV too):

- `libquickjs_c_bridge_plugin.so`: the JavaScript engine scraper plugins run in (QuickJS, from
  the commit the LG build uses), built by the Tizen SDK's own `tizen build-native`.
- `libtorrserver.so`: the torrent engine, inside the app's process (a Samsung TV starts no
  program of an app's own). Started through dart:ffi, it answers this TV only (127.0.0.1).
  Torrents show in the app only when the package has it.
- `libvyse_tvconv.so`: the TV converter, with FFmpeg inside it (`native/tvconv`). See below.

## The TV converter

A Tizen 6.5 tester's torrents and links never started (30 November 2026), while VyseTV's own
streams played. The reasons found:

- Samsung's streaming player fails to prepare a plain file served from the TV itself, which is
  how a torrent's file comes. The tester's basic player didn't start it either.
- Samsung sets since 2018 play no DTS, and none plays TrueHD.
- A Matroska file with more than 32 tracks runs a Tizen 6.0 set out of memory.
- Dolby Vision's extra layers mean nothing to these TVs.

Both of the TV's players play HLS well. So a film file (a torrent's, a link's) goes to the
converter first. It reads the file with FFmpeg and serves it from 127.0.0.1 as HLS, in pieces
cut at the film's own keyframes:

- The picture is copied untouched, without Dolby Vision's layers.
- One sound track: AAC, Dolby Digital and Dolby Digital Plus are copied. Anything else, DTS and
  TrueHD among them, becomes Dolby Digital 5.1 (or stereo, with Settings > Channels on Stereo).
- No subtitle tracks go to the TV. The converter reads their lines (text, and Blu-ray and DVD
  pictures as PNG), and the app draws them.

Switching the sound track, or to a picture subtitle the converter isn't reading, makes the
film again where it is. A link on the web is read through the app's relay, which fetches it
over https with its headers. The rules are in `lib/mpv/player/platform/tizen_film_plan.dart`.

Fallbacks:

- A file the converter can't read or open plays as it is, as before.
- A converted film that neither of the TV's players starts opens again as it is.
- Settings > Playback > Convert films for the TV turns it off.
- The report card says when a film came through the converter, and what was done to it.

What is proven, and what is not:

- The converter is built and tested on Linux on GitHub (`.github/workflows/tv-converter.yml`,
  `native/tvconv/test/run_tests.py`). It passed on 1 December 2026, and passed again under
  AddressSanitizer and UndefinedBehaviorSanitizer.
- The test films are made there and cover:
  - DTS 5.1, TrueHD 5.1 and FLAC, each made Dolby Digital;
  - AAC and E-AC3, copied;
  - 10-bit HEVC;
  - an MP4 with its index at the end;
  - a Matroska file without one, cut by time and sought by bytes;
  - 36 subtitle tracks;
  - Blu-ray subtitle pictures.
- The tests check:
  - every frame against the source;
  - that every piece starts on a keyframe;
  - that jumps give the same pictures as playing through;
  - that FFmpeg plays and seeks the playlist;
  - subtitle lines and pictures, pixel by pixel;
  - a slow source, and closing a film mid-piece;
  - the server's answers.
- It is built for Samsung TVs with the Tizen SDK's compiler and checked: it exports only `vtc_*`,
  needs only the TV's C library and calls the soft-float way. Every package carries it
  (`tool/tizen/look_inside.py`).
- The app's side is tested with a stand-in converter (`test/tizen_player_test.dart`,
  `test/tizen_film_plan_test.dart`).
- Nothing of it has run on a TV yet. Two things only a TV can answer:
  - Whether its player counts an HLS film's time from 0. The pieces' timestamps start 10 s in,
    as FFmpeg's own HLS does.
  - How fast the sound is made Dolby Digital on its processor.

## A party

Voice calls go through Samsung's own WebRTC for Tizen (`flutter_webrtc_tizen`): a TV with no
microphone is in the call listening; one with a USB microphone talks (the recorder privilege).
The party's sounds play through Tizen's WAV player, as a notification's sound, so they never
take the film's player.

## Not in the Samsung build

- Downloads: on no TV (Android TV, LG and Apple TV neither).
- Updates from inside the app: a TV can't put a package in place by itself. When there is a new
  version, the update box shows a QR code; a phone opens the release page, which says which file
  is for this TV, and it goes on the TV the way the first one did.
- Fill (crop to the screen) and zooming in show the picture cropped only when the video fills
  the whole screen; in a smaller box the whole picture shows.

## What to send back

1. The TV's model and year, and which package was put on.
2. Does it install and open? If not, what the install or the TV said.
3. If it opens: does a video play, with sound; does switching the audio track work; do
   subtitles show (a track inside the video, and one picked from the subtitle list); does the
   picture sit right; does Back, Play/Pause and seeking work; does a sign-in stay after the TV
   is turned off and on; does a scraper plugin find links; does a torrent play.
4. If a video does not play: a photo of the player's report card (Stream info, or Settings >
   Playback > Last playback).
