package com.vyse.player.exoplayer

import android.net.Uri
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cronet.CronetDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.dnsoverhttps.DnsOverHttps
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * VyseTV addition (not in upstream).
 *
 * Settings > Playback > Network > Encrypted DNS, for Media3. With a DNS-over-HTTPS server chosen
 * in the app (told before each open: [url]), a video's host is looked up with that server and the
 * video is fetched with OkHttp ([EncryptedDnsHttpFactory]). This network's own names (a NAS, a
 * `.local` name), names the server has no answer for and a server that can't be reached are
 * looked up by the system, so a video never fails for the setting. Off ([url] empty, the
 * default): nothing here is built or used, and Media3 fetches as it always did.
 *
 * Cronet can't be given a DNS server (its DnsOptions only switch its own resolver), hence OkHttp,
 * which still speaks HTTP/2 (not QUIC).
 */
internal object EncryptedDns {
  private const val TAG = "EncryptedDns"

  /** The DoH server's address, or "" for the network's own DNS. */
  @Volatile var url: String = ""

  private var builtFor: String? = null
  private var client: OkHttpClient? = null

  /** The client for [url]; null when the setting is off, or its address can't be used. */
  @Synchronized
  fun client(): OkHttpClient? {
    val u = url
    if (u.isEmpty()) return null
    if (u == builtFor) return client
    builtFor = u
    client = runCatching { build(u) }
      .onFailure { Log.w(TAG, "can't use $u: ${it.message}") }
      .getOrNull()
    return client
  }

  private fun build(u: String): OkHttpClient {
    // The DoH server's own connections: to its number, or to the number the system gives its
    // name (asked once)
    val toServer = OkHttpClient.Builder()
      .dns(OnceBySystem())
      .connectTimeout(5, TimeUnit.SECONDS)
      .readTimeout(5, TimeUnit.SECONDS)
      .callTimeout(6, TimeUnit.SECONDS)
      .build()
    val doh = DnsOverHttps.Builder()
      .client(toServer)
      .url(u.toHttpUrl())
      .includeIPv6(true)
      .build()
    val agent = System.getProperty("http.agent")
    return toServer.newBuilder()
      .dns(ServerThenSystem(doh))
      .connectTimeout(15, TimeUnit.SECONDS)
      .readTimeout(10, TimeUnit.SECONDS)
      .callTimeout(0, TimeUnit.SECONDS)
      // stream hosts and TV providers redirect between http and https
      .followRedirects(true)
      .followSslRedirects(true)
      // the user agent Media3's own HTTP stack sends (Android's), unless the video's headers say one
      .addInterceptor { chain ->
        val rq = chain.request()
        if (agent.isNullOrEmpty() || rq.header("User-Agent") != null) {
          chain.proceed(rq)
        } else {
          chain.proceed(runCatching { rq.newBuilder().header("User-Agent", agent).build() }.getOrDefault(rq))
        }
      }
      .build()
  }

  /** A name home networks keep to themselves: a single word, or one of their endings. */
  fun isLocalName(host: String): Boolean {
    val h = host.lowercase()
    if (!h.contains('.')) return true
    return LOCAL_ENDINGS.any { h.endsWith(it) }
  }

  private val LOCAL_ENDINGS = listOf(
    ".local", ".lan", ".home", ".internal", ".intranet", ".localdomain", ".localhost", ".home.arpa", ".corp", ".private"
  )

  /** The server's answer, IPv4 first; the system's for a local name, no answer, or no server. */
  private class ServerThenSystem(private val server: Dns) : Dns {
    @Volatile private var downUntil = 0L
    private val answers = ConcurrentHashMap<String, Pair<Long, List<InetAddress>>>()

    override fun lookup(hostname: String): List<InetAddress> {
      val now = System.currentTimeMillis()
      if (isLocalName(hostname) || now < downUntil) return Dns.SYSTEM.lookup(hostname)
      answers[hostname]?.let { (until, list) -> if (until > now) return list }
      val answer = try {
        server.lookup(hostname)
      } catch (e: Exception) {
        // OkHttp says "no such name" (or no address) without a cause, and a server it couldn't
        // reach with one: that server is left alone for half a minute
        if (e.cause != null) downUntil = now + 30_000
        emptyList()
      }
      val usable = answer
        .filterNot { it.isAnyLocalAddress || it.isLoopbackAddress }
        .sortedBy { if (it is Inet4Address) 0 else 1 }
      if (usable.isEmpty()) return Dns.SYSTEM.lookup(hostname)
      answers[hostname] = (now + 120_000) to usable
      return usable
    }
  }

  /** The DoH server's name looked up by the system, once (a server given by number never is). */
  private class OnceBySystem : Dns {
    @Volatile private var known: Pair<String, List<InetAddress>>? = null

    override fun lookup(hostname: String): List<InetAddress> {
      known?.let { (host, list) -> if (host == hostname) return list }
      return Dns.SYSTEM.lookup(hostname).also { if (it.isNotEmpty()) known = hostname to it }
    }
  }
}

/**
 * VyseTV addition (not in upstream).
 *
 * Media3's HTTP stack with Encrypted DNS: at each open ([useFor]) a video fetched from its host
 * goes to OkHttp with the chosen server ([EncryptedDns]), and everything else, or everything with
 * the setting off, to [inner] (Cronet and DirectFileHttpFactory) as before. A video file asked of
 * its host straight stays on HTTP/1.1, for the reason DirectFileHttpFactory gives.
 */
@OptIn(UnstableApi::class)
internal class EncryptedDnsHttpFactory(private val inner: HttpDataSource.Factory) : HttpDataSource.Factory {

  @Volatile private var routed: HttpDataSource.Factory? = null
  private var properties: Map<String, String> = emptyMap()
  private var builtWith: OkHttpClient? = null
  private var direct: OkHttpDataSource.Factory? = null
  private var streams: OkHttpDataSource.Factory? = null

  /** The stack in use now, for the report card. */
  val label: String
    get() = when {
      routed != null -> "OkHttp, encrypted DNS"
      inner is DirectFileHttpFactory -> inner.label
      inner is CronetDataSource.Factory -> "Cronet"
      else -> "HTTP/1.1"
    }

  /** Picks the stack for the video at [uri], about to be opened. */
  fun useFor(uri: String, isLive: Boolean) {
    (inner as? DirectFileHttpFactory)?.useFor(uri, isLive)
    val client = if (fromItsHost(uri)) EncryptedDns.client() else null
    routed = client?.let { factoryFor(it, DirectFileHttpFactory.isDirectFile(uri, isLive)) }
  }

  @Synchronized
  private fun factoryFor(client: OkHttpClient, directFile: Boolean): HttpDataSource.Factory {
    if (client !== builtWith) {
      builtWith = client
      direct = OkHttpDataSource.Factory(client.newBuilder().protocols(listOf(Protocol.HTTP_1_1)).build())
      streams = OkHttpDataSource.Factory(client)
    }
    val f = if (directFile) direct!! else streams!!
    f.setDefaultRequestProperties(properties)
    return f
  }

  override fun createDataSource(): HttpDataSource = routed?.createDataSource() ?: inner.createDataSource()

  @Synchronized
  override fun setDefaultRequestProperties(defaultRequestProperties: Map<String, String>): HttpDataSource.Factory {
    properties = defaultRequestProperties
    inner.setDefaultRequestProperties(defaultRequestProperties)
    direct?.setDefaultRequestProperties(defaultRequestProperties)
    streams?.setDefaultRequestProperties(defaultRequestProperties)
    return this
  }

  companion object {
    private val LOCAL_HOSTS = setOf("127.0.0.1", "localhost", "::1", "[::1]")

    /** http(s) from a host elsewhere: not this device (the relay, a torrent's or Usenet's server). */
    fun fromItsHost(uri: String): Boolean {
      val parsed = runCatching { Uri.parse(uri) }.getOrNull() ?: return false
      val scheme = parsed.scheme?.lowercase() ?: return false
      if (scheme != "http" && scheme != "https") return false
      val host = parsed.host?.lowercase() ?: return false
      return host !in LOCAL_HOSTS
    }
  }
}
