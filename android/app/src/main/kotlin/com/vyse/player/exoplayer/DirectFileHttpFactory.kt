package com.vyse.player.exoplayer

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource

/**
 * VyseTV addition (not in upstream).
 *
 * Which HTTP stack Media3 fetches a video with. A video file asked of its host directly (an MP4
 * or MKV link, not a stream through the app's relay) goes over plain HTTP/1.1 ([plain]: Android's
 * own HttpURLConnection), the way the user's own TV app (PlayTorrio TV: OkHttp, HTTP/1.1 unless
 * set otherwise) and mpv fetch it; everything else keeps [cronet] (HTTP/2 and QUIC).
 *
 * Why: 111477's links are Cloudflare Workers that count a client's open downloads. Media3 cancels
 * and reopens requests as it reads a big MKV (its header, then its index at the end). Over
 * HTTP/1.1 a cancelled request closes its connection, which the Worker sees end; over HTTP/2 or
 * QUIC the stream is cancelled on a connection that stays open, and a Worker that counts open
 * downloads may keep counting it. Their links played in PlayTorrio TV and never in VyseTV
 * (testers, 2026-11-29). Not proven to be the cause: see the research notes.
 *
 * HLS reaches Media3 from the relay on 127.0.0.1 and DASH from its host as before: [cronet].
 * The choice is made at each open ([useFor]), before Media3 creates any data source for it.
 */
@OptIn(UnstableApi::class)
internal class DirectFileHttpFactory(
  private val cronet: HttpDataSource.Factory,
  private val plain: HttpDataSource.Factory
) : HttpDataSource.Factory {

  @Volatile
  private var usePlain = false

  /** The stack in use now, for the report card: "HTTP/1.1" or "Cronet". */
  val label: String get() = if (usePlain) "HTTP/1.1" else "Cronet"

  /** Picks the stack for the video at [uri], about to be opened. */
  fun useFor(uri: String, isLive: Boolean) {
    usePlain = isDirectFile(uri, isLive)
  }

  override fun createDataSource(): HttpDataSource = if (usePlain) plain.createDataSource() else cronet.createDataSource()

  override fun setDefaultRequestProperties(defaultRequestProperties: Map<String, String>): HttpDataSource.Factory {
    cronet.setDefaultRequestProperties(defaultRequestProperties)
    plain.setDefaultRequestProperties(defaultRequestProperties)
    return this
  }

  companion object {
    private val LOCAL_HOSTS = setOf("127.0.0.1", "localhost", "::1", "[::1]")
    private val MANIFEST_ENDINGS = listOf(".m3u8", ".m3u", ".mpd", ".ism", ".isml")

    /**
     * A file asked of its host straight: http(s), not this device (the relay, a torrent's or
     * Usenet's local server), not a live stream, and not a playlist or manifest by its name.
     */
    fun isDirectFile(uri: String, isLive: Boolean): Boolean {
      if (isLive) return false
      val parsed = runCatching { Uri.parse(uri) }.getOrNull() ?: return false
      val scheme = parsed.scheme?.lowercase() ?: return false
      if (scheme != "http" && scheme != "https") return false
      val host = parsed.host?.lowercase() ?: return false
      if (host in LOCAL_HOSTS) return false
      val path = parsed.path?.lowercase() ?: ""
      if (MANIFEST_ENDINGS.any { path.endsWith(it) } || path.contains("/manifest")) return false
      return true
    }
  }
}
