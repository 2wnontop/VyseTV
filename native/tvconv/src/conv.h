/* One film converted for the TV: its segment plan, the producer thread that makes its MPEG-TS
 * segments (made ahead of the player, kept a few at a time), and its subtitle lines. */
#ifndef VTC_CONV_H
#define VTC_CONV_H

#include <stddef.h>
#include <stdint.h>

#include "util.h"

typedef struct conv conv;

/* A finished segment, shared between the cache and the connections sending it. */
typedef struct {
  uint8_t *data;
  size_t len, cap;
  int refs; /* under the film's lock */
} segbuf;

/* Blocking: opens the film at [url] by [plan] (vtc_open's) and starts its producer. NULL with
 * the reason (JSON) in *[err]. */
conv *conv_open(const char *id, const char *url, const jv *plan, char **err);

/* Stops the producer, wakes everyone waiting on it, and lets go of the caller's reference. */
void conv_close(conv *c);
void conv_ref(conv *c);
void conv_unref(conv *c);

/* The media playlist. */
char *conv_playlist(conv *c);
/* A master playlist naming the media one (for players that want one). */
char *conv_master(conv *c);

/* Blocking: segment [n], made if it isn't yet (waits up to [timeout_ms]). Takes a reference
 * the caller gives back with conv_segment_done. NULL with a reason in [why]. */
segbuf *conv_segment(conv *c, int n, int timeout_ms, char *why, size_t whylen);
void conv_segment_done(conv *c, segbuf *b);

int conv_segment_count(const conv *c);
double conv_duration(const conv *c);
int conv_indexed(const conv *c);

char *conv_status_json(conv *c);
char *conv_subtitles_json(conv *c, int stream, int64_t since_ms, int max);

#endif
