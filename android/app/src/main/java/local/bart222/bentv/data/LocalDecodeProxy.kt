package local.bart222.bentv.data

import android.util.Base64
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.min

/**
 * 本地 HTTP 解码代理（127.0.0.1 随机端口，零第三方依赖，对齐 macOS HLSAdblockProxy 的 /bentv/hj/ 路由）：
 * - /bentv/hj/img?url=...        海角自定义 Base64 封面图解码（含 data:URI 二次解包与魔数嗅探）
 * - /bentv/hj/key?k=...&m=...    海角 AES-128 密钥与 .jpg Base64 材料按字节 XOR 还原
 * - /bentv/hj/m3u8?url=...       海角 m3u8 清单拉取与 #EXT-X-KEY URI / 相对分片地址改写
 */
object LocalDecodeProxy {

    private const val DEFAULT_UA =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"

    private const val HJ_ALPHABET =
        "ABCD*EFGHIJKLMNOPQRSTUVWX#YZabcdefghijklmnopqrstuvwxyz1234567890"

    private val hjLookup: IntArray = IntArray(128) { -1 }.apply {
        HJ_ALPHABET.forEachIndexed { idx, ch ->
            if (ch.code < 128) this[ch.code] = idx
        }
    }

    private val hjHeaders: Map<String, String> = mapOf(
        "Referer" to "https://haijiao.com/",
        "Origin" to "https://haijiao.com",
        "User-Agent" to DEFAULT_UA
    )

    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private val workerPool = java.util.concurrent.ThreadPoolExecutor(
        2,
        16,
        60L,
        TimeUnit.SECONDS,
        java.util.concurrent.LinkedBlockingQueue(256),
        { r -> Thread(r, "bentv-local-proxy").apply { isDaemon = true } },
        java.util.concurrent.ThreadPoolExecutor.DiscardOldestPolicy()
    )

    @Volatile
    private var serverSocket: ServerSocket? = null

    @Volatile
    private var listenPort: Int = 0

    /**
     * 确保本地代理已监听并返回 baseUrl（如 http://127.0.0.1:xxxxx）
     */
    fun ensureBaseUrl(): String {
        val port = ensurePort()
        return "http://127.0.0.1:$port"
    }

    fun ensurePort(): Int {
        val existing = listenPort
        if (existing > 0 && serverSocket?.isClosed == false) return existing
        synchronized(this) {
            val again = listenPort
            if (again > 0 && serverSocket?.isClosed == false) return again
            val ss = ServerSocket(0, 64, InetAddress.getByName("127.0.0.1"))
            serverSocket = ss
            listenPort = ss.localPort
            Thread({ acceptLoop(ss) }, "bentv-local-proxy-accept").apply {
                isDaemon = true
                start()
            }
            return listenPort
        }
    }

    private fun acceptLoop(ss: ServerSocket) {
        while (!ss.isClosed) {
            val client = try {
                ss.accept()
            } catch (_: Exception) {
                break
            }
            workerPool.execute { handleClient(client) }
        }
    }

    private fun handleClient(socket: Socket) {
        socket.use { sock ->
            sock.soTimeout = 15_000
            val input = BufferedInputStream(sock.getInputStream())
            val requestLine = readHttpRequestLine(input) ?: run {
                sendResponse(sock, 400, "text/plain", "bad request".toByteArray(), headOnly = false)
                return
            }
            val parts = requestLine.split(" ")
            if (parts.size < 2) {
                sendResponse(sock, 400, "text/plain", "bad request".toByteArray(), headOnly = false)
                return
            }
            val method = parts[0].uppercase()
            val rawTarget = parts[1]
            val headOnly = method == "HEAD"
            if (method != "GET" && method != "HEAD") {
                sendResponse(sock, 405, "text/plain", "method not allowed".toByteArray(), headOnly = false)
                return
            }

            val qIdx = rawTarget.indexOf('?')
            val path = if (qIdx >= 0) rawTarget.substring(0, qIdx) else rawTarget
            val queryStr = if (qIdx >= 0) rawTarget.substring(qIdx + 1) else ""
            val query = parseQuery(queryStr)

            try {
                when (path) {
                    "/bentv/hj/img" -> handleHjImg(sock, query, headOnly)
                    "/bentv/hj/key" -> handleHjKey(sock, query, headOnly)
                    "/bentv/hj/m3u8" -> handleHjM3u8(sock, query, headOnly)
                    else -> sendResponse(sock, 404, "text/plain", "not found".toByteArray(), headOnly = headOnly)
                }
            } catch (e: Exception) {
                val msg = "haijiao proxy error: ${e.message ?: e.javaClass.simpleName}"
                runCatching {
                    if (!sock.isClosed && !sock.isOutputShutdown) {
                        sendResponse(
                            sock,
                            502,
                            "text/plain; charset=utf-8",
                            msg.toByteArray(StandardCharsets.UTF_8),
                            headOnly = headOnly
                        )
                    }
                }
            }
        }
    }

    private fun handleHjImg(sock: Socket, query: Map<String, String>, headOnly: Boolean) {
        val rawUrl = query["url"].orEmpty()
        if (!rawUrl.startsWith("http://") && !rawUrl.startsWith("https://")) {
            sendResponse(sock, 400, "text/plain", "missing url".toByteArray(), headOnly = headOnly)
            return
        }
        val bytes = fetchBytes(rawUrl)
        val text = String(bytes, StandardCharsets.UTF_8)
        var decoded = hjCustomBase64Decode(text)
        var contentType = "application/octet-stream"

        val prefixStr = runCatching {
            String(decoded, 0, min(decoded.size, 64), StandardCharsets.UTF_8)
        }.getOrDefault("")

        if (prefixStr.startsWith("data:")) {
            val fullStr = String(decoded, StandardCharsets.UTF_8)
            val comma = fullStr.indexOf(',')
            if (comma > 5) {
                val mime = fullStr.substring(5, comma).lowercase()
                val payload = fullStr.substring(comma + 1).replace(Regex("[^A-Za-z0-9+/=]"), "")
                runCatching { Base64.decode(payload, Base64.DEFAULT) }.getOrNull()?.let { decoded = it }
                contentType = when {
                    mime.contains("png") -> "image/png"
                    mime.contains("gif") -> "image/gif"
                    else -> "image/jpeg"
                }
            }
        } else if (decoded.size > 3) {
            val b0 = decoded[0].toInt() and 0xFF
            val b1 = decoded[1].toInt() and 0xFF
            val b2 = decoded[2].toInt() and 0xFF
            contentType = when {
                b0 == 0xFF && b1 == 0xD8 -> "image/jpeg"
                b0 == 0x89 && b1 == 0x50 -> "image/png"
                b0 == 0x47 && b1 == 0x49 && b2 == 0x46 -> "image/gif"
                else -> contentType
            }
        }

        sendResponse(
            sock,
            200,
            contentType,
            decoded,
            extraHeaders = mapOf("Cache-Control" to "public, max-age=86400"),
            headOnly = headOnly
        )
    }

    private fun handleHjKey(sock: Socket, query: Map<String, String>, headOnly: Boolean) {
        val kUrl = query["k"].orEmpty()
        val mUrl = query["m"].orEmpty()
        if (!kUrl.startsWith("http://") && !kUrl.startsWith("https://")) {
            sendResponse(sock, 400, "text/plain", "invalid k".toByteArray(), headOnly = headOnly)
            return
        }
        if (!mUrl.startsWith("http://") && !mUrl.startsWith("https://")) {
            sendResponse(sock, 400, "text/plain", "invalid m".toByteArray(), headOnly = headOnly)
            return
        }
        val rawKey = fetchBytes(kUrl)
        val matBytesRaw = fetchBytes(mUrl)
        val matText = String(matBytesRaw, StandardCharsets.UTF_8).replace(Regex("[^A-Za-z0-9+/=]"), "")
        val matBytes = runCatching { Base64.decode(matText, Base64.DEFAULT) }.getOrDefault(ByteArray(0))
        val out = rawKey.copyOf()
        val n = min(min(out.size, matBytes.size), 16)
        for (i in 0 until n) {
            out[i] = (out[i].toInt() xor matBytes[i].toInt()).toByte()
        }
        sendResponse(
            sock,
            200,
            "application/octet-stream",
            out,
            extraHeaders = mapOf("Cache-Control" to "no-store"),
            headOnly = headOnly
        )
    }

    private fun handleHjM3u8(sock: Socket, query: Map<String, String>, headOnly: Boolean) {
        val rawUrl = query["url"].orEmpty()
        if (!rawUrl.startsWith("http://") && !rawUrl.startsWith("https://")) {
            sendResponse(sock, 400, "text/plain", "missing url".toByteArray(), headOnly = headOnly)
            return
        }
        val m3u8Bytes = fetchBytes(rawUrl)
        val m3u8 = String(m3u8Bytes, StandardCharsets.UTF_8)
        val lastSlash = rawUrl.lastIndexOf('/')
        val base = if (lastSlash >= 0) rawUrl.substring(0, lastSlash + 1) else "$rawUrl/"
        val matUrl = rawUrl.replace(".m3u8", ".jpg", ignoreCase = true)
        val upstreamUri = runCatching { java.net.URI(rawUrl) }.getOrNull()
        val port = ensurePort()

        val outLines = m3u8.split("\n").map { line ->
            val trim = line.trim()
            if (trim.startsWith("#EXT-X-KEY:")) {
                val uriIdx = trim.indexOf("URI=\"")
                if (uriIdx >= 0) {
                    val start = uriIdx + 5
                    val end = trim.indexOf('"', start)
                    if (end > start) {
                        val keyPart = trim.substring(start, end)
                        val keyUrl = when {
                            keyPart.startsWith("http://") || keyPart.startsWith("https://") -> keyPart
                            upstreamUri != null -> runCatching { upstreamUri.resolve(keyPart).toString() }.getOrDefault(base + keyPart)
                            else -> base + keyPart
                        }
                        val proxyKeyUrl = "http://127.0.0.1:$port/bentv/hj/key" +
                            "?k=${URLEncoder.encode(keyUrl, "UTF-8")}" +
                            "&m=${URLEncoder.encode(matUrl, "UTF-8")}"
                        return@map line.replace("URI=\"$keyPart\"", "URI=\"$proxyKeyUrl\"")
                    }
                }
            }
            when {
                trim.isEmpty() || trim.startsWith("#") -> line
                trim.startsWith("http://") || trim.startsWith("https://") -> trim
                upstreamUri != null -> runCatching { upstreamUri.resolve(trim).toString() }.getOrDefault(base + trim)
                else -> base + trim
            }
        }
        val body = outLines.joinToString("\n").toByteArray(StandardCharsets.UTF_8)
        sendResponse(
            sock,
            200,
            "application/vnd.apple.mpegurl",
            body,
            extraHeaders = mapOf("Cache-Control" to "no-store"),
            headOnly = headOnly
        )
    }

    private fun fetchBytes(url: String): ByteArray {
        val builder = Request.Builder().url(url).get()
        hjHeaders.forEach { (k, v) -> builder.header(k, v) }
        httpClient.newCall(builder.build()).execute().use { resp ->
            if (!resp.isSuccessful) {
                throw java.io.IOException("upstream HTTP ${resp.code}")
            }
            return resp.body?.bytes() ?: ByteArray(0)
        }
    }

    private fun hjCustomBase64Decode(text: String): ByteArray {
        val bytes = text.toByteArray(StandardCharsets.UTF_8)
        val vals = IntArray(bytes.size)
        var count = 0
        for (b in bytes) {
            val code = b.toInt() and 0xFF
            if (code < 128) {
                val idx = hjLookup[code]
                if (idx >= 0) vals[count++] = idx
            }
        }
        val out = ByteArrayOutputStream((count * 3) / 4 + 4)
        var i = 0
        while (i < count) {
            val o = vals[i]
            val r = if (i + 1 < count) vals[i + 1] else 64
            val s = if (i + 2 < count) vals[i + 2] else 64
            val l = if (i + 3 < count) vals[i + 3] else 64
            val n = ((15 and r) shl 4) or (s shr 2)
            val b = ((3 and s) shl 6) or (if (l == 64) 0 else l)
            out.write(((o shl 2) or (r shr 4)) and 255)
            if (s != 64) out.write(n and 255)
            if (l != 64) out.write(b and 255)
            i += 4
        }
        return out.toByteArray()
    }

    private fun readHttpRequestLine(input: BufferedInputStream): String? {
        val buf = ByteArrayOutputStream(512)
        var prev = -1
        var lineEnd = -1
        var crlfCount = 0
        var total = 0
        while (total < 16_384) {
            val ch = input.read()
            if (ch < 0) break
            total++
            if (lineEnd < 0 && ch == '\n'.code) {
                lineEnd = buf.size()
            }
            buf.write(ch)
            if (prev == '\r'.code && ch == '\n'.code) {
                crlfCount++
                if (crlfCount >= 2) break
            } else if (ch != '\r'.code) {
                crlfCount = 0
            }
            prev = ch
        }
        val raw = buf.toByteArray()
        if (raw.isEmpty()) return null
        val end = if (lineEnd >= 0) lineEnd else raw.size
        return String(raw, 0, end, StandardCharsets.UTF_8).trim()
    }

    private fun parseQuery(queryStr: String): Map<String, String> {
        if (queryStr.isBlank()) return emptyMap()
        val map = LinkedHashMap<String, String>()
        for (pair in queryStr.split('&')) {
            if (pair.isEmpty()) continue
            val eq = pair.indexOf('=')
            val k = if (eq >= 0) pair.substring(0, eq) else pair
            val v = if (eq >= 0) pair.substring(eq + 1) else ""
            val dk = runCatching { URLDecoder.decode(k, "UTF-8") }.getOrDefault(k)
            val dv = runCatching { URLDecoder.decode(v, "UTF-8") }.getOrDefault(v)
            map[dk] = dv
        }
        return map
    }

    private fun sendResponse(
        sock: Socket,
        status: Int,
        contentType: String,
        body: ByteArray,
        extraHeaders: Map<String, String> = emptyMap(),
        headOnly: Boolean
    ) {
        val reason = when (status) {
            200 -> "OK"
            400 -> "Bad Request"
            404 -> "Not Found"
            405 -> "Method Not Allowed"
            502 -> "Bad Gateway"
            else -> "OK"
        }
        val header = buildString {
            append("HTTP/1.1 ").append(status).append(' ').append(reason).append("\r\n")
            append("Content-Type: ").append(contentType).append("\r\n")
            append("Content-Length: ").append(body.size).append("\r\n")
            extraHeaders.forEach { (k, v) -> append(k).append(": ").append(v).append("\r\n") }
            append("Connection: close\r\n\r\n")
        }
        val out = sock.getOutputStream()
        out.write(header.toByteArray(StandardCharsets.UTF_8))
        if (!headOnly && body.isNotEmpty()) {
            out.write(body)
        }
        out.flush()
    }
}
