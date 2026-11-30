import 'dart:io' show Platform;

import '../../core/platform/device_channel.dart';
import 'stream_proxy.dart';

/// Whether this device's video decoders can play a stream's qualities, asked of Android (its
/// MediaCodec decoders, as Media3 judges them) before one is played.
///
/// A 4K quality is where TVs differ: many decode 4K HEVC but not 4K H.264 at level 5.1, or AV1
/// not at all. Media3 handed such a quality used to try it anyway, and its failure went on to
/// mpv, which decodes with the same decoders (testers, 2026-11-29: Movy's 4K, H.264 at level 5.1,
/// "shows 4K but won't play it").
///
/// Only qualities bigger than 1080p whose master playlist names their codec and size are asked
/// about. One no decoder here takes at that size is left out; one whose size a decoder takes but
/// whose profile and level none lists is kept and marked (TVs under-report those, and Media3 tries
/// it anyway). Never all of them: when every one would go, the list stays as it was. Anywhere but
/// Android, or when the device can't be asked, nothing changes.
abstract final class DecodeCheck {
  /// [all] with the qualities this device can't decode left out, and the doubtful ones marked.
  static Future<List<StreamVariant>> playable(List<StreamVariant> all) async {
    if (!Platform.isAndroid && debugAnswers == null) return all;
    final asked = [for (final v in all) if (_worthAsking(v)) v];
    if (asked.isEmpty) return all;
    List<String> answers;
    try {
      answers = debugAnswers != null
          ? debugAnswers!(asked)
          : [
              for (final a in await deviceChannel.invokeListMethod<Object?>('videoDecodable', {
                    'variants': [
                      for (final v in asked) {'codecs': v.codecs, 'width': v.width, 'height': v.height, 'frameRate': v.frameRate},
                    ],
                  }) ??
                  const <Object?>[])
                '$a',
            ];
    } catch (_) {
      return all;
    }
    if (answers.length != asked.length) return all;
    final verdict = {for (var i = 0; i < asked.length; i++) asked[i].url: answers[i]};
    final kept = [
      for (final v in all)
        if (verdict[v.url] != 'no') verdict[v.url] == 'level' ? v.doubted() : v,
    ];
    return kept.isEmpty ? all : kept;
  }

  /// Stands in for the device in tests: an answer ("yes", "level", "no", "unknown") per quality.
  static List<String> Function(List<StreamVariant> asked)? debugAnswers;

  static bool _worthAsking(StreamVariant v) =>
      (v.codecs ?? '').trim().isNotEmpty && v.width > 0 && v.height > 0 && (v.width > 2048 || v.height > 1088);
}
