/* Small helpers of the TV converter: a string builder, JSON out and in, base64, a PNG writer,
 * the log, and the clock. */
#ifndef VTC_UTIL_H
#define VTC_UTIL_H

#include <stddef.h>
#include <stdint.h>
#include <stdarg.h>

/* ── a growing string ── */

typedef struct {
  char *s;
  size_t len, cap;
  int failed; /* out of memory: everything after is dropped, and sb_take gives NULL */
} sbuf;

void sb_init(sbuf *b);
void sb_free(sbuf *b);
void sb_putn(sbuf *b, const char *s, size_t n);
void sb_puts(sbuf *b, const char *s);
void sb_putc(sbuf *b, char c);
void sb_printf(sbuf *b, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
/* The string, now the caller's (malloc'd); the builder is empty after. NULL if out of memory. */
char *sb_take(sbuf *b);

/* ── JSON out ── */

/* A JSON string literal of [s] (quotes included); NULL writes null. Invalid UTF-8 is replaced. */
void sb_json_str(sbuf *b, const char *s);
void sb_json_strn(sbuf *b, const char *s, size_t n);
/* A number: finite, or null. */
void sb_json_num(sbuf *b, double v);
/* {"ok":false,"error":"…"} */
char *json_error(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* ── JSON in ── */

typedef enum { JV_NULL, JV_BOOL, JV_NUM, JV_STR, JV_ARR, JV_OBJ } jv_type;

typedef struct jv jv;
struct jv {
  jv_type type;
  double num;   /* JV_NUM, JV_BOOL (0/1) */
  char *str;    /* JV_STR */
  char *key;    /* the member's name, inside an object */
  jv *child;    /* JV_ARR, JV_OBJ: first item */
  jv *next;     /* the next item of the parent */
};

/* Parses [text]; NULL when it isn't JSON. Free with jv_free. */
jv *jv_parse(const char *text);
void jv_free(jv *v);
const jv *jv_get(const jv *obj, const char *key);
const char *jv_str(const jv *obj, const char *key, const char *fallback);
double jv_num(const jv *obj, const char *key, double fallback);
int jv_bool(const jv *obj, const char *key, int fallback);

/* ── base64, PNG ── */

void sb_base64(sbuf *b, const uint8_t *data, size_t len);
/* An RGBA picture as a PNG (stored, not compressed: quick, and small enough for a subtitle).
 * Returns malloc'd bytes and their count in [out_len]; NULL when out of memory. */
uint8_t *png_rgba(const uint8_t *rgba, int w, int h, int stride, size_t *out_len);

/* ── the log ── */

void vlog(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void vlogv(const char *fmt, va_list ap);
/* The log's lines as JSON: {"lines":[…]} */
char *log_json(void);

/* ── time ── */

int64_t now_ms(void);

#endif
