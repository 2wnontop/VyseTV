package com.vyse.player.exoplayer

import androidx.media3.datasource.HttpDataSource
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * VyseTV addition (not in upstream).
 *
 * A server that says it is busy (HTTP 429 "too many requests", 503 "unavailable") and how long to
 * wait (Retry-After) is waited for, as it asks, instead of being asked again at once.
 *
 * 111477's links are Cloudflare Workers that allow a client a few downloads at a time: past that
 * they answer 429 with `Retry-After: 60` ("id busy, concurrency limit reached"). Media3's own rule
 * asked again after 0, 1 and 2 seconds, then the plugin handed the video to mpv, which asked again
 * at once, and then the next link of the same server was tried: every one of those requests landed
 * inside the lock-out, and none of its films played on a TV (testers, 2026-11-29).
 *
 * The decisions are here, apart from Media3, so they can be read and run on their own;
 * [SlowLinkLoadErrorPolicy] asks them.
 */
internal object ServerBusyPolicy {

  /** The longest one wait lasts, whatever the server asks for. */
  const val MAX_WAIT_MS = 65_000L

  /** The shortest: a server that says "0" still gets a second. */
  const val MIN_WAIT_MS = 1_000L

  /** A 429 that does not say how long: about what such limits are counted over. */
  const val UNSAID_429_WAIT_MS = 15_000L

  /** How many times a busy server is waited for before the video is given up. */
  const val MAX_WAITS = 2

  /** A busy answer: its status, and its Retry-After as sent (null when there is none). */
  data class Busy(val status: Int, val retryAfter: String?)

  /** The busy answer inside [error], however deep it sits; null for any other error. */
  fun of(error: Throwable?): Busy? {
    var cause = error
    var depth = 0
    while (cause != null && depth < 8) {
      if (cause is HttpDataSource.InvalidResponseCodeException) {
        val status = cause.responseCode
        if (status != 429 && status != 503) return null
        val retryAfter = cause.headerFields.entries
          .firstOrNull { it.key?.equals("Retry-After", ignoreCase = true) == true }
          ?.value?.firstOrNull()
        return Busy(status, retryAfter)
      }
      cause = cause.cause
      depth++
    }
    return null
  }

  /**
   * How long to wait before asking again, after [waited] waits already: null when it has been
   * waited for long enough (the video is given up); 0 when this answer is not one to wait for (a
   * 503 that does not say how long: Media3's own rule).
   */
  fun waitMs(busy: Busy, waited: Int, nowEpochMs: Long = System.currentTimeMillis()): Long? {
    val said = retryAfterMs(busy.retryAfter, nowEpochMs)
    if (busy.status == 503 && said == null) return 0L
    if (waited >= MAX_WAITS) return null
    return (said ?: UNSAID_429_WAIT_MS).coerceIn(MIN_WAIT_MS, MAX_WAIT_MS)
  }

  /** A Retry-After value (seconds, or an HTTP date) in ms from now; null when it is neither. */
  fun retryAfterMs(header: String?, nowEpochMs: Long = System.currentTimeMillis()): Long? {
    val value = header?.trim()
    if (value.isNullOrEmpty()) return null
    value.toLongOrNull()?.let { return (it * 1000L).coerceAtLeast(0L) }
    return try {
      val at = ZonedDateTime.parse(value, DateTimeFormatter.RFC_1123_DATE_TIME.withLocale(Locale.US))
      (at.toInstant().toEpochMilli() - nowEpochMs).coerceAtLeast(0L)
    } catch (_: Exception) {
      null
    }
  }
}
