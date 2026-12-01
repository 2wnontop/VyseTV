/* Reads a film over HTTP from a server on this device (the app's torrent engine, or its relay,
 * which fetches https links for us): Range requests on one connection, read straight through
 * while the reader moves forward, a new request when it jumps. */
#ifndef VTC_HTTP_SRC_H
#define VTC_HTTP_SRC_H

#include <stdint.h>
#include <stddef.h>

typedef struct http_src http_src;

/* [url]: http://127.0.0.1:<port>/<path>. [headers]: extra request lines ("Name: value\r\n"…),
 * or NULL. [stop]: read while *stop is 0 (a closed film gives up its reads at once). */
http_src *http_src_new(const char *url, const char *headers, int timeout_ms, const volatile int *stop);
void http_src_free(http_src *s);

/* Opens the first request (to learn the size). 0, or -1 with an error in [err]. */
int http_src_open(http_src *s, char *err, size_t errlen);

/* Reads up to [len] bytes at the current position: the count, 0 at the end, -1 on an error
 * (after retries), -2 when stopped. */
int http_src_read(http_src *s, uint8_t *buf, int len);

/* Moves to [pos]. A jump forward of less than 1 MiB is read through; anything else is a new
 * request when the next read comes. 0, or -1 when [pos] is outside the file. */
int http_src_seek(http_src *s, int64_t pos);

int64_t http_src_size(const http_src *s);
int64_t http_src_pos(const http_src *s);
/* Bytes read from the network so far (a budget for how much finding something costs). */
int64_t http_src_bytes(const http_src *s);
/* The HTTP Content-Type the server gave, or "". */
const char *http_src_type(const http_src *s);
const char *http_src_error(const http_src *s);

#endif
