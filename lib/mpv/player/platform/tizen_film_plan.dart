// VyseTV addition (not in upstream).
//
// What a Samsung TV is given for a film file: the decisions behind the TV converter
// (core/platform/tv_converter.dart, native/tvconv). Plain Dart with nothing of the TV in it, so
// every rule is tested on a PC (test/tizen_film_plan_test.dart).
//
// Why a film goes through the converter at all, from what Samsung's players were seen and are
// documented to do (researched 2026-11-30, after a Tizen 6.5 tester's torrents and links never
// started while streams did):
//  * Samsung's streaming player fails to prepare a plain file served from the TV itself (a
//    torrent's), and its basic player didn't start the tester's either. Both play HLS well.
//  * No Samsung set since 2018 plays DTS; none plays TrueHD. Such a film had no sound, or didn't
//    start.
//  * A Matroska file with more than 32 tracks runs a Tizen 6.0 set out of memory.
//  * Dolby Vision's extra layers mean nothing to these TVs, which have no Dolby Vision.
// The converter hands the TV one picture (copied, untouched), one sound it plays, and no
// subtitle tracks, as HLS from 127.0.0.1. Subtitle lines come to the app, which draws them.

import '../../../data/subtitles/subtitles.dart' show exactLanguage;

/// One track of a film, as the converter's probe describes it (vtc.h).
class FilmStream {
  const FilmStream({
    required this.index,
    required this.type,
    required this.codec,
    this.profile,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.bitDepth = 8,
    this.transfer,
    this.doviProfile,
    this.cover = false,
    this.channels = 0,
    this.layout = '',
    this.sampleRate = 0,
    this.text = false,
    this.bitmap = false,
    this.isDefault = false,
    this.forced = false,
    this.hearingImpaired = false,
    this.language = '',
    this.title = '',
  });

  factory FilmStream.fromJson(Map<String, Object?> j) {
    int i(String k) => (j[k] as num?)?.toInt() ?? 0;
    final dovi = j['dovi'];
    return FilmStream(
      index: i('index'),
      type: j['type'] as String? ?? '',
      codec: j['codec'] as String? ?? '',
      profile: j['profile'] as String?,
      width: i('width'),
      height: i('height'),
      fps: (j['fps'] as num?)?.toDouble() ?? 0,
      bitDepth: j['bit_depth'] == null ? 8 : i('bit_depth'),
      transfer: j['color_transfer'] as String?,
      doviProfile: dovi is Map ? (dovi['profile'] as num?)?.toInt() : null,
      cover: j['cover'] == true,
      channels: i('channels'),
      layout: j['layout'] as String? ?? '',
      sampleRate: i('sample_rate'),
      text: j['text'] == true,
      bitmap: j['bitmap'] == true,
      isDefault: j['default'] == true,
      forced: j['forced'] == true,
      hearingImpaired: j['hearing_impaired'] == true,
      language: j['lang'] as String? ?? '',
      title: j['title'] as String? ?? '',
    );
  }

  final int index;
  final String type; // video, audio, subtitle, attachment, data
  final String codec; // FFmpeg's name: h264, hevc, dts, truehd, subrip, hdmv_pgs_subtitle...
  final String? profile; // FFmpeg's ("Main 10", "DTS-HD MA")
  final int width, height;
  final double fps;
  final int bitDepth;
  final String? transfer; // smpte2084 (PQ), arib-std-b67 (HLG)...
  final int? doviProfile; // Dolby Vision's profile, when the picture has its layers
  final bool cover; // a picture attached to the file (a poster), not the film
  final int channels;
  final String layout;
  final int sampleRate;
  final bool text, bitmap; // a subtitle track of lines, or of pictures
  final bool isDefault, forced, hearingImpaired;
  final String language; // as the file says it ("eng"), or ''
  final String title;

  bool get isVideo => type == 'video';
  bool get isAudio => type == 'audio';
  bool get isSubtitle => type == 'subtitle';

  /// The language as a two-letter code where it is one ('en'), else as the file says it.
  String get lang => languageCode(language);

  static String languageCode(String raw) {
    final l = raw.trim();
    if (l.isEmpty || l == 'und' || l == 'unknown') return '';
    return exactLanguage(l) ?? l.toLowerCase();
  }
}

/// What the converter's probe found in a film (vtc.h).
class ProbedFilm {
  const ProbedFilm({required this.format, required this.duration, this.bitRate = 0, this.size = -1, required this.streams});

  factory ProbedFilm.fromJson(Map<String, Object?> j) => ProbedFilm(
    format: j['format'] as String? ?? '',
    duration: (j['duration'] as num?)?.toDouble() ?? 0,
    bitRate: (j['bit_rate'] as num?)?.toInt() ?? 0,
    size: (j['size'] as num?)?.toInt() ?? -1,
    streams: [
      for (final s in (j['streams'] as List? ?? const []))
        if (s is Map) FilmStream.fromJson(s.cast<String, Object?>()),
    ],
  );

  final String format; // matroska,webm / mov,mp4,m4a,3gp,3g2,mj2 / avi / mpegts
  final double duration; // seconds (0: not known)
  final int bitRate;
  final int size;
  final List<FilmStream> streams;

  Iterable<FilmStream> get audio => streams.where((s) => s.isAudio);
  Iterable<FilmStream> get subtitles => streams.where((s) => s.isSubtitle && (s.text || s.bitmap));
  FilmStream? stream(int index) => streams.where((s) => s.index == index).firstOrNull;
}

/// What the converter is asked to make of a film: the plan it is opened with, and what that
/// means in words (for the report card and the log).
class FilmPlan {
  const FilmPlan({
    required this.video,
    required this.audio,
    required this.audioToAc3,
    required this.ac3Channels,
    required this.subtitles,
    required this.stripDovi,
    required this.notes,
    required this.warnings,
  });

  final FilmStream video;
  final FilmStream? audio; // null: the film has no sound the TV can be given
  final bool audioToAc3;
  final int ac3Channels;

  /// The subtitle tracks whose lines are read for the app.
  final List<int> subtitles;
  final bool stripDovi;

  /// What is done to the film, in words ("DTS 5.1 becomes Dolby Digital 5.1").
  final List<String> notes;

  /// What will not be right, said before it plays ("no sound this TV can play").
  final List<String> warnings;

  /// The plan as vtc_open takes it.
  Map<String, Object?> toJson({required String name, required Duration readTimeout}) => {
    'video': video.index,
    'audio': audio?.index ?? -1,
    'audio_mode': audioToAc3 ? 'ac3' : 'copy',
    if (audioToAc3) 'audio_channels': ac3Channels,
    'strip_dovi': stripDovi,
    'subtitles': subtitles,
    'segment': FilmPlans.segmentSeconds,
    'timeout_ms': readTimeout.inMilliseconds,
    'name': name,
  };

  FilmPlan withAudio(FilmStream? a, {required bool stereo}) => FilmPlans._withAudio(this, a, stereo: stereo);
}

/// The answer for a film: a [plan] for the converter, or why it is played as it is ([why]).
class FilmDecision {
  const FilmDecision.convert(FilmPlan this.plan) : why = null;
  const FilmDecision.asItIs(String this.why) : plan = null;

  final FilmPlan? plan;
  final String? why;
}

abstract final class FilmPlans {
  /// Seconds of film per piece the TV fetches (each cut at the next keyframe after this).
  static const segmentSeconds = 2.0;

  /// Pictures that go into MPEG-TS as they are.
  static const carriedVideo = {'h264', 'hevc', 'mpeg2video', 'vc1'};

  /// Sound every Samsung TV plays from HLS, copied as it is.
  static const copiedAudio = {'aac', 'ac3', 'eac3', 'mp3', 'mp2'};

  /// Sound the converter decodes and turns into Dolby Digital (its FFmpeg's decoders,
  /// native/tvconv/build.py).
  static const convertedAudio = {
    'dts', 'truehd', 'mlp', 'flac', 'alac', 'opus', 'vorbis', 'wmav2', //
    'pcm_s16le', 'pcm_s16be', 'pcm_s24le', 'pcm_s24be', 'pcm_s32le', 'pcm_f32le', 'pcm_bluray', 'pcm_dvd',
  };

  /// At most this many picture-subtitle tracks are read at once (each is decoded as it goes).
  static const maxPictureTracks = 3;

  /// Whether an address is worth the converter at all: a film file. A stream (HLS, DASH) the
  /// TV already plays as one; a file on the TV itself goes to its basic player.
  static bool convertible(String address) {
    final u = Uri.tryParse(address);
    if (u == null || !(u.isScheme('http') || u.isScheme('https'))) return false;
    final path = u.path.toLowerCase();
    if (path.endsWith('.m3u8') || path.endsWith('.m3u') || path.endsWith('.mpd') || path.endsWith('.ism') || path.contains('.ism/')) return false;
    final query = u.query.toLowerCase();
    if (query.contains('.m3u8') || query.contains('format=m3u8') || query.contains('.mpd')) return false;
    return true;
  }

  /// The file's name, for the converter to tell its kind by (a torrent's file, a link's last
  /// part).
  static String nameOf(String address, {String? hint}) {
    if (hint != null && hint.trim().isNotEmpty) return hint.split(RegExp(r'[\\/]')).last;
    final u = Uri.tryParse(address);
    if (u == null) return '';
    final last = u.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    return last;
  }

  /// What the converter is to make of [film].
  ///
  /// [audioStream]: the sound track asked for (null: the film's default). [pictureSubtitle]: a
  /// picture-subtitle track asked for, read besides the ones in [subtitleLanguage]. [stereo]:
  /// Settings > Channels says Stereo. [fullHdPanel]: this TV is known to show at most 1080p.
  static FilmDecision decide(
    ProbedFilm film, {
    int? audioStream,
    int? pictureSubtitle,
    String subtitleLanguage = '',
    bool stereo = false,
    bool fullHdPanel = false,
  }) {
    final videos = film.streams.where((s) => s.isVideo && !s.cover).toList();
    if (videos.isEmpty) return const FilmDecision.asItIs('no picture in the file');
    final video = videos.where((s) => s.isDefault && carriedVideo.contains(s.codec)).firstOrNull ?? videos.where((s) => carriedVideo.contains(s.codec)).firstOrNull;
    if (video == null) return FilmDecision.asItIs('${_codecName(videos.first.codec)} pictures play as they are');

    final notes = <String>[];
    final warnings = <String>[];

    // ── the picture ──
    final dv = video.doviProfile;
    final strip = dv != null && video.codec == 'hevc';
    if (strip) {
      if (dv == 5) {
        warnings.add('Dolby Vision profile 5 has no HDR10 picture under it: this TV, which has no Dolby Vision, shows it in the wrong colours');
      } else {
        notes.add("Dolby Vision's layer left out: the TV shows the ${video.transfer == 'arib-std-b67' ? 'HLG' : (video.transfer == 'smpte2084' ? 'HDR10' : 'base')} picture");
      }
    }
    if (fullHdPanel && (video.width > 1920 || video.height > 1088)) {
      warnings.add("A ${video.height >= 2000 ? '4K' : '${video.height}p'} picture on a TV that shows up to 1080p: if no picture comes, pick a 1080p source");
    }

    // ── the subtitles: every track of lines, and some of pictures ──
    final want = FilmStream.languageCode(subtitleLanguage);
    final pictures = <int>[
      if (pictureSubtitle != null && film.stream(pictureSubtitle)?.bitmap == true) pictureSubtitle,
      for (final s in film.subtitles)
        if (s.bitmap && s.index != pictureSubtitle && (s.forced || (want.isNotEmpty && s.lang == want))) s.index,
    ];
    final subtitles = [
      for (final s in film.subtitles)
        if (s.text) s.index,
      ...pictures.take(maxPictureTracks),
    ]..sort();

    final base = FilmPlan(
      video: video,
      audio: null,
      audioToAc3: false,
      ac3Channels: 0,
      subtitles: subtitles,
      stripDovi: strip,
      notes: notes,
      warnings: warnings,
    );
    final chosen = audioStream == null ? null : film.stream(audioStream);
    final audio = (chosen != null && chosen.isAudio && playable(chosen) ? chosen : null) ?? defaultAudio(film);
    if (audio == null && film.audio.isNotEmpty) {
      warnings.add("No sound this TV can play (${film.audio.map((a) => _codecName(a.codec)).toSet().join(', ')}): the picture plays without it");
    }
    return FilmDecision.convert(base.withAudio(audio, stereo: stereo));
  }

  /// Whether the converter can give the TV this sound (copied, or as Dolby Digital).
  static bool playable(FilmStream a) => copiedAudio.contains(a.codec) || convertedAudio.contains(a.codec);

  /// The sound track a film starts on: its default one the TV can be given, else the first.
  /// When that one would have to be converted, a track in the same language the TV plays as it
  /// is, with as many channels (up to 5.1), is taken instead: a Blu-ray's Dolby Digital beside
  /// its DTS-HD or TrueHD. Never a commentary or a described track.
  static FilmStream? defaultAudio(ProbedFilm film) {
    final first = film.audio.where((a) => a.isDefault && playable(a)).firstOrNull ?? film.audio.where(playable).firstOrNull;
    if (first == null || copiedAudio.contains(first.codec)) return first;
    final want = first.channels > 6 ? 6 : first.channels;
    final asItIs = film.audio.where(
      (a) => copiedAudio.contains(a.codec) && a.lang == first.lang && a.channels >= want && !a.hearingImpaired && !_aside.hasMatch(a.title),
    );
    // (Dolby Digital Plus, then Dolby Digital, then the rest: the fullest sound first)
    for (final codec in const ['eac3', 'ac3', 'aac', 'mp3', 'mp2']) {
      final a = asItIs.where((a) => a.codec == codec).firstOrNull;
      if (a != null) return a;
    }
    return first;
  }

  static final _aside = RegExp(r'comment|descri|narrat|\bAD\b|director', caseSensitive: false);

  static FilmPlan _withAudio(FilmPlan p, FilmStream? a, {required bool stereo}) {
    final notes = [
      for (final n in p.notes)
        if (!n.startsWith(_soundNote)) n,
    ];
    var toAc3 = false;
    var channels = 0;
    if (a != null && !copiedAudio.contains(a.codec)) {
      toAc3 = true;
      channels = stereo ? (a.channels == 1 ? 1 : 2) : (a.channels > 2 ? 6 : (a.channels <= 0 ? 2 : a.channels));
      notes.add('$_soundNote${_soundName(a)} becomes Dolby Digital ${switch (channels) {
        6 => '5.1',
        1 => 'mono',
        _ => 'stereo',
      }}');
    }
    return FilmPlan(
      video: p.video,
      audio: a,
      audioToAc3: toAc3,
      ac3Channels: channels,
      subtitles: p.subtitles,
      stripDovi: p.stripDovi,
      notes: notes,
      warnings: p.warnings,
    );
  }

  static const _soundNote = 'Sound: ';

  static String _soundName(FilmStream a) {
    final profile = a.profile ?? '';
    final name = a.codec == 'dts' && profile.isNotEmpty ? profile : _codecName(a.codec);
    final ch = switch (a.channels) {
      8 => '7.1',
      6 => '5.1',
      2 => 'stereo',
      1 => 'mono',
      0 => '',
      final n => '$n channels',
    };
    return ch.isEmpty ? name : '$name $ch';
  }

  static String _codecName(String codec) => switch (codec) {
    'dts' => 'DTS',
    'truehd' => 'TrueHD',
    'mlp' => 'MLP',
    'flac' => 'FLAC',
    'alac' => 'ALAC',
    'opus' => 'Opus',
    'vorbis' => 'Vorbis',
    'wmav2' => 'WMA',
    'aac' => 'AAC',
    'ac3' => 'Dolby Digital',
    'eac3' => 'Dolby Digital Plus',
    'hevc' => 'HEVC',
    'h264' => 'H.264',
    'av1' => 'AV1',
    'vp9' => 'VP9',
    'vp8' => 'VP8',
    'mpeg4' => 'MPEG-4',
    final c when c.startsWith('pcm') => 'PCM',
    final c => c.toUpperCase(),
  };

  /// A subtitle line as the converter hands it over, as plain lines: an ASS event's text field
  /// (Matroska keeps "ReadOrder,Layer,Style,Name,MarginL,MarginR,MarginV,Effect,Text"), its
  /// styling taken out, and a SubRip line's tags. Empty for an ASS drawing.
  static String lineText(String codec, String raw) {
    var t = raw;
    if (codec == 'ass' || codec == 'ssa') {
      var commas = 0, at = -1;
      for (var i = 0; i < t.length; i++) {
        if (t.codeUnitAt(i) == 0x2C && ++commas == 8) {
          at = i;
          break;
        }
      }
      if (at >= 0) t = t.substring(at + 1);
      if (RegExp(r'\{[^}]*\\p[1-9]').hasMatch(t)) return '';
    }
    final plain = t
        .replaceAll('\r', '')
        .replaceAll(RegExp(r'\{[^}]*\}'), '')
        .replaceAll(RegExp(r'</?[A-Za-z0-9:.][^>\n]*>'), '')
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\h', ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
    return plain.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).join('\n');
  }

  /// Whether a Samsung model name ("UE43T5300", "UN32M4500") is one of its HD or Full HD sets.
  /// Samsung's 4K sets since 2016 carry a U after the year's letter (UE43TU7100, UE55AU7100),
  /// QLEDs and The Frame a Q or an L series (QE55Q60A, QE55LS03A); its HD and Full HD sets have
  /// the year's letter straight before a 4 or 5 series number. Null when the name says neither.
  static bool? fullHdModel(String? model) {
    if (model == null) return null;
    final m = RegExp(r'^(?:UE|UN|UA|UH|UM|UK)\d{2}([A-Z])(U?)(\d)\d{3}').firstMatch(model.trim().toUpperCase());
    if (m == null) return null;
    if (m[2] == 'U') return false;
    final series = int.parse(m[3]!);
    return series <= 5 ? true : null;
  }
}
