// A made-up YouTube Music playlist, page by page as YouTube Music's own web API gives one: the
// header, a hundred songs, and a continuation to the next hundred. Shared by
// test/music_playlist_import_test.dart and the D-pad journey that pastes its link into Music.
import 'dart:convert';

/// The made-up playlist's id; any other is private or missing.
const fakePlaylistId = 'PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI';

Map<String, dynamic> _run(String text, {String? browse, String? page}) => {
  'text': text,
  if (browse != null)
    'navigationEndpoint': {
      'browseEndpoint': {
        'browseId': browse,
        'browseEndpointContextSupportedConfigs': {
          'browseEndpointContextMusicConfig': {'pageType': page},
        },
      },
    },
};

Map<String, dynamic> _row(int i) {
  final id = 'vid${i.toString().padLeft(8, '0')}';
  return {
    'musicResponsiveListItemRenderer': {
      'flexColumns': [
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': 'Song $i', 'navigationEndpoint': {'watchEndpoint': {'videoId': id}}},
              ],
            },
          },
        },
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {'runs': [_run('Artist ${i % 7}', browse: 'UCartist${i % 7}', page: 'MUSIC_PAGE_TYPE_ARTIST')]},
          },
        },
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {'runs': [_run('Album ${i % 5}', browse: 'MPREb_album${i % 5}', page: 'MUSIC_PAGE_TYPE_ALBUM')]},
          },
        },
      ],
      'fixedColumns': [
        {
          'musicResponsiveListItemFixedColumnRenderer': {
            'text': {'runs': [{'text': '3:${(i % 60).toString().padLeft(2, '0')}'}]},
          },
        },
      ],
      'playlistItemData': {'videoId': id},
      'thumbnail': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {'url': 'https://lh3.googleusercontent.com/cover$i=w120-h120-l90-rj'},
            ],
          },
        },
      },
    },
  };
}

Map<String, dynamic> _more(String token) => {
  'continuationItemRenderer': {
    'continuationEndpoint': {
      'continuationCommand': {'token': token},
    },
  },
};

/// A made-up YouTube Music (its [call] goes in YtMusic.debugHttp) with one public playlist,
/// [fakePlaylistId], of [songs] songs, a hundred to a page as YouTube gives them: the first page
/// in the playlist's own page, the second in the new shape of a continuation, the rest in the
/// old one. [fail] answers 500 for that page that many times. Anything else is answered with
/// nothing (a search finds nothing), and any other playlist is private or missing.
class FakeYtMusic {
  FakeYtMusic({this.songs = 250, this.title = 'Road Songs', this.fail = const {}});
  final int songs;
  final String title;
  final Map<String, int> fail;
  final asked = <String>[];

  List<Map<String, dynamic>> _rows(int from) => [for (var i = from; i < songs && i < from + 100; i++) _row(i)];

  Future<(int, String)> call(Uri url, String body) async {
    final j = json.decode(body) as Map<String, dynamic>;
    final what = (j['browseId'] ?? j['continuation'] ?? '') as String;
    if (what.isEmpty) return (200, '{}');
    asked.add(what);
    final left = fail[what] ?? 0;
    if (left > 0) {
      fail[what] = left - 1;
      return (500, '{}');
    }
    if (j['browseId'] != null) {
      if (what != 'VL$fakePlaylistId') return (200, json.encode({'responseContext': {}, 'trackingParams': 'x', 'microformat': {}}));
      return (200, json.encode(_first()));
    }
    final page = int.parse(what.substring(4)); // page2, page3…
    final from = (page - 1) * 100;
    final rows = _rows(from);
    final next = from + 100 < songs ? 'page${page + 1}' : null;
    if (page == 2) {
      return (200, json.encode({
        'onResponseReceivedActions': [
          {
            'appendContinuationItemsAction': {
              'continuationItems': [...rows, if (next != null) _more(next)],
            },
          },
        ],
      }));
    }
    return (200, json.encode({
      'continuationContents': {
        'musicPlaylistShelfContinuation': {
          'contents': rows,
          if (next != null)
            'continuations': [
              {'nextContinuationData': {'continuation': next}},
            ],
        },
      },
    }));
  }

  Map<String, dynamic> _first() => {
    'contents': {
      'twoColumnBrowseResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'musicResponsiveHeaderRenderer': {
                        'title': {'runs': [{'text': title}]},
                        'subtitle': {'runs': [{'text': 'Playlist'}, {'text': ' • '}, {'text': '2026'}]},
                        'secondSubtitle': {
                          'runs': [{'text': '1.2K views'}, {'text': ' • '}, {'text': '${songs == 1000 ? '1,000' : songs} tracks'}, {'text': ' • '}, {'text': '13 hours'}],
                        },
                        'straplineTextOne': {'runs': [_run('Night Driver', browse: 'UCowner', page: 'MUSIC_PAGE_TYPE_USER_CHANNEL')]},
                        'thumbnail': {
                          'musicThumbnailRenderer': {
                            'thumbnail': {
                              'thumbnails': [
                                {'url': 'https://yt3.googleusercontent.com/list=s192'},
                                {'url': 'https://yt3.googleusercontent.com/list=s1200'},
                              ],
                            },
                          },
                        },
                        'description': {
                          'musicDescriptionShelfRenderer': {'description': {'runs': [{'text': 'For the long drive'}]}},
                        },
                      },
                    },
                  ],
                },
              },
            },
          },
        ],
        'secondaryContents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicPlaylistShelfRenderer': {
                  'playlistId': fakePlaylistId,
                  'contents': [..._rows(0), if (songs > 100) _more('page2')],
                },
              },
            ],
          },
        },
      },
    },
  };
}
