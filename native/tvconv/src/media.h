/* A film opened with FFmpeg over the converter's own reader, what it holds, and where its
 * keyframes are. */
#ifndef VTC_MEDIA_H
#define VTC_MEDIA_H

#include <libavformat/avformat.h>

#include "http_src.h"
#include "util.h"

typedef struct {
  http_src *src;
  AVFormatContext *fmt;
  AVIOContext *io;
  volatile int stop;     /* the film is closed: every read gives up */
  volatile int jump;     /* the producer must drop what it reads and start elsewhere */
  int64_t budget_until;  /* while > 0: reads fail once the network has given this many bytes */
  int custom_io_owned;
} input;

/* Opens [url] (http://127.0.0.1…, from the app) for reading. [name]: the film's file name, for
 * FFmpeg to guess the container by. NULL with the reason in [err]. */
input *input_open(const char *url, const char *headers, const char *name, int timeout_ms, char *err, size_t errlen);
void input_close(input *in);

/* The film's length in µs: the container's, or (MP4, read without FFmpeg's stream analysis,
 * gives none) its longest track's. 0 when not known. */
int64_t media_duration_us(const AVFormatContext *f);

/* The probe's JSON (see vtc_probe), for an opened film. */
char *media_probe_json(input *in);

/* The keyframes of stream [vidx] in its own time base, sorted: from the file's index (Matroska's
 * Cues, MP4's sample table), loaded with at most [budget] bytes read. Returns the count (0: no
 * usable index) and the list in *[out] (malloc'd). [by_dts]: the times are decode times (MP4),
 * not presentation times (Matroska). */
int media_keyframes(input *in, int vidx, int64_t budget, int64_t **out, int *by_dts);

/* Dolby Vision's configuration of a stream, or NULL. */
const void *media_dovi(const AVStream *st);

/* What a video stream's codec private data says: profile, level, luma bit depth (0: unknown). */
void media_video_info(const AVCodecParameters *par, int *profile, int *level, int *bit_depth);

#endif
