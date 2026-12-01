/*
 * VyseTV's TV converter: plays a film file on a TV whose own player can't take it as it is.
 *
 * A Samsung TV's player refuses DTS and TrueHD sound, a Matroska file with too many tracks, and
 * often a plain file served from this device. It plays HLS well. This library reads the film
 * (over http or https, from the app's torrent engine or a link) with FFmpeg and serves it again
 * from 127.0.0.1 as HLS in MPEG-TS pieces: the picture copied as it is (Dolby Vision's extra
 * layers taken out, which these TVs can't use), one sound track the TV plays (copied, or turned
 * into Dolby Digital when the TV has no decoder for it), and no subtitle tracks. The subtitle
 * lines (text, and pictures as PNG) are handed to the app, which draws them itself.
 *
 * Everything runs inside the app's process (a TV app starts no programs of its own): an HTTP
 * server on its own thread, a thread per connection, and one producer thread per film.
 *
 * Every function is thread-safe. Strings returned are UTF-8 JSON, owned by the caller and freed
 * with vtc_free. The calls marked "blocking" read the film and can take seconds (a torrent still
 * finding its pieces): call them off the UI thread.
 */
#ifndef VTC_H
#define VTC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define VTC_API __declspec(dllexport)
#else
#define VTC_API __attribute__((visibility("default")))
#endif

/*
 * Starts the server on 127.0.0.1 (a free port). [ca_file]: a PEM bundle of the certificate
 * authorities https links are checked against (NULL: no https). Returns JSON:
 *   {"ok":true,"port":43210,"key":"<secret>","version":"…"} or {"ok":false,"error":"…"}.
 * Every address the server hands out starts with /<key>/: any other request gets a 404.
 * Calling it again returns the running server's.
 */
VTC_API char *vtc_start(const char *ca_file);

/*
 * Blocking. What the film at [url] holds. [options_json]: {"headers":{"User-Agent":"…",…},
 * "timeout_ms":30000}. Returns JSON:
 *   {"ok":true,"format":"matroska,webm","duration":7123.4,"bit_rate":12000000,"size":…,
 *    "indexed":true,"streams":[{"index":0,"type":"video","codec":"hevc","profile":"Main 10",
 *    "level":153,"width":3840,"height":2160,"fps":23.976,"bit_depth":10,"pix_fmt":"yuv420p10le",
 *    "color_transfer":"smpte2084","dovi":{"profile":7,"level":6,"bl_compat":6,"el":true},
 *    "default":true,"forced":false,"lang":"eng","title":"…"},
 *    {"index":1,"type":"audio","codec":"dts","profile":"DTS-HD MA","channels":8,
 *    "layout":"7.1","sample_rate":48000,…},{"index":2,"type":"subtitle","codec":"subrip",
 *    "text":true,…}]}
 *   or {"ok":false,"error":"…"}.
 */
VTC_API char *vtc_probe(const char *url, const char *options_json);

/*
 * Blocking. Opens a film for the TV. [plan_json]:
 *   {"headers":{…},"video":0,"audio":1,"audio_mode":"copy"|"ac3","audio_channels":6,
 *    "audio_bitrate":640000,"strip_dovi":true,"subtitles":[2,5,9],"segment":4.0,
 *    "timeout_ms":30000,"name":"Film title","index_budget":16777216}
 * [index_budget]: bytes read at most to find a film's keyframes when its file has no index
 * (Matroska without Cues); past it, the film is cut by time and sought by bytes.
 * Returns JSON:
 *   {"ok":true,"id":"s3","url":"http://127.0.0.1:43210/<key>/s3/master.m3u8",
 *    "media":"…/index.m3u8","segments":1780,"duration":7123.4,"indexed":true}
 *   or {"ok":false,"error":"…"}.
 */
VTC_API char *vtc_open(const char *url, const char *plan_json);

/* Ends a film: its producer stops, its connections are answered 404, its memory is freed. */
VTC_API void vtc_close(const char *id);

/*
 * What a film's producer has done: {"ok":true,"segment":12,"produced":40,"seeks":3,
 * "audio":"dts → ac3 5.1 640k","error":null,"bytes":123456789,"lag_ms":…}.
 */
VTC_API char *vtc_status(const char *id);

/*
 * The subtitle lines read so far for track [stream] (an index given in the plan), from
 * [since_ms] of the film on, at most [max] of them:
 *   {"ok":true,"lines":[{"start":61.2,"end":63.9,"text":"…"},
 *    {"start":70,"end":72.5,"png":"<base64>","w":800,"h":96,"x":560,"y":900,"frame_w":1920,
 *     "frame_h":1080}],"header":"<ASS header, for ass tracks>"}
 * Lines are kept around where the film plays (pictures more briefly than text).
 */
VTC_API char *vtc_subtitles(const char *id, int stream, int64_t since_ms, int max);

/* The library's recent log lines, oldest first: {"lines":["…",…]}. */
VTC_API char *vtc_log(void);

/* Frees a string returned by this library. */
VTC_API void vtc_free(char *s);

#ifdef __cplusplus
}
#endif

#endif /* VTC_H */
