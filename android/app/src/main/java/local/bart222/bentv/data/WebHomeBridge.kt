package local.bart222.bentv.data

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.widget.Toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Android 端 FongMi webhome 原生桥（与 macOS WebHomeBridge.swift 对齐）。
 * 注入 window.fm / window.fongmi / window.webhome SDK，让「玩偶聚合」等 webhome 站点
 * 识别原生 App 环境，直接通过 player.playUrl / pan.play 唤起原生播放器（ExoPlayer / 外部播放器）
 * 并通过 net.request / native-resource 网关完成带自定义头的请求。
 */
class WebHomeBridge(
    private val context: Context,
    private val webView: WebView,
    private val siteName: String,
    private val siteUrl: String,
    private val onPlay: (url: String, title: String, headers: Map<String, String>) -> Unit,
    private val onCloudflareChallenge: ((url: String, onResolved: (passed: Boolean, html: String?) -> Unit) -> Unit)? = null
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val prefs = context.getSharedPreferences("bentv_webhome_cache", Context.MODE_PRIVATE)
    private val cachePrefix = "wh_${siteUrl.hashCode()}_"
    // 按域名合并并发的 Cloudflare 验证弹窗，并通过冷却期防止验证完仍因 TLS 指纹差异循环弹窗
    private val challengeLock = Any()
    private val challengeWaiters = HashMap<String, MutableList<(Boolean, String?) -> Unit>>()
    private val hostCooldownUntil = ConcurrentHashMap<String, Long>()
    // 记录已触发 Cloudflare 防护的域名：后续 GET 请求改走同域隐藏 WebView fetch，复用 Chromium TLS 指纹与 cf_clearance
    private val cfProtectedHosts = ConcurrentHashMap.newKeySet<String>()
    private val cfFetchWebViews = HashMap<String, WebView>()
    private val cfFetchCallbacks = ConcurrentHashMap<String, (Int, String, String) -> Unit>()
    // 与当前 WebView 保持完全一致的 UA，确保 Cloudflare cf_clearance Cookie 校验通过
    private val webViewUa: String = runCatching { webView.settings.userAgentString }
        .getOrNull()
        ?.takeIf { it.isNotBlank() }
        ?: DEFAULT_UA

    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    fun injectSdk(dispatchReadyEventOnlyIfExists: Boolean = false) {
        val script = if (dispatchReadyEventOnlyIfExists) {
            """
            (function(){
              if (!window.__bentvFmInjected) {
                $SDK_SOURCE
              } else {
                try {
                  if (document.documentElement) document.documentElement.classList.add('fm-native');
                  if (window.CustomEvent) window.dispatchEvent(new CustomEvent('fmsdk'));
                } catch (e) {}
              }
            })();
            """.trimIndent()
        } else {
            SDK_SOURCE
        }
        mainHandler.post {
            webView.evaluateJavascript(script, null)
        }
    }

    fun destroy() {
        scope.cancel()
        cfFetchCallbacks.clear()
        mainHandler.post {
            cfFetchWebViews.values.forEach { wv ->
                runCatching {
                    wv.stopLoading()
                    wv.destroy()
                }
            }
            cfFetchWebViews.clear()
        }
    }

    @JavascriptInterface
    fun postMessage(rawJson: String) {
        val msg = runCatching { JSONObject(rawJson) }.getOrNull() ?: return
        val id = msg.optString("id", "")
        val method = msg.optString("method", "")
        val payload = msg.optJSONObject("payload") ?: JSONObject()
        if (id.isEmpty() || method.isEmpty()) return

        when (method) {
            "net.request" -> {
                scope.launch { handleNetRequest(id, payload) }
            }
            "net.resourceUrl" -> {
                val url = payload.optString("url", "")
                resolveValue(id, buildGatewayUrl(url, payload))
            }
            "player.playUrl", "pan.play" -> {
                handlePlayUrl(id, payload)
            }
            "player.playVod", "player.playVodInline" -> {
                val url = payload.optString("url", "")
                if (url.isNotBlank()) {
                    handlePlayUrl(id, payload)
                } else {
                    showToast("「$siteName」该条目的点播直连暂不支持")
                    resolveJson(id, "{}")
                }
            }
            "player.control", "player.preloadArtwork", "player.status",
            "app.search", "app.openVod", "app.openLive", "app.openKeep", "app.openSetting",
            "ui.setToolbar", "ui.setChrome", "ui.restoreChrome" -> {
                resolveJson(id, "{}")
            }
            "app.history", "pan.check" -> {
                resolveJson(id, "[]")
            }
            "cache.get" -> {
                val key = payload.optString("k").ifEmpty { payload.optString("key", "") }
                val rule = payload.optString("rule", "")
                val stored = prefs.getString(cacheKey(key, rule), null)
                if (stored != null) resolveValue(id, stored) else resolveJson(id, "null")
            }
            "cache.set" -> {
                val key = payload.optString("k").ifEmpty { payload.optString("key", "") }
                val value = payload.optString("v").ifEmpty { payload.optString("value", "") }
                val rule = payload.optString("rule", "")
                prefs.edit().putString(cacheKey(key, rule), value).apply()
                resolveJson(id, "{}")
            }
            "cache.del" -> {
                val key = payload.optString("k").ifEmpty { payload.optString("key", "") }
                val rule = payload.optString("rule", "")
                prefs.edit().remove(cacheKey(key, rule)).apply()
                resolveJson(id, "{}")
            }
            "cache.clear" -> {
                val rule = sanitize(payload.optString("rule", ""))
                val prefix = cachePrefix + if (rule.isEmpty()) "" else "${rule}_"
                val editor = prefs.edit()
                prefs.all.keys.filter { it.startsWith(prefix) }.forEach { editor.remove(it) }
                editor.apply()
                resolveJson(id, "{}")
            }
            "device.info" -> {
                val info = JSONObject()
                    .put("model", Build.MODEL ?: "Android")
                    .put("brand", Build.BRAND ?: "Android")
                    .put("manufacturer", Build.MANUFACTURER ?: "Android")
                    .put("platform", "android")
                    .put("osName", "Android")
                    .put("osVersion", Build.VERSION.RELEASE ?: "14")
                    .put("app", "BENTV")
                    .put("appVersion", "0.1.0")
                resolveJson(id, info.toString())
            }
            "site.info" -> {
                val info = JSONObject()
                    .put("key", siteName)
                    .put("name", siteName)
                    .put("homePage", siteUrl)
                    .put("type", 3)
                    .put("header", JSONObject())
                resolveJson(id, info.toString())
            }
            "config.info" -> {
                val info = JSONObject()
                    .put("id", "")
                    .put("url", siteUrl)
                    .put("desc", siteName)
                    .put("driveCheck", false)
                    .put("familyFilterEnabled", false)
                    .put("familyFilterKeywords", JSONArray())
                resolveJson(id, info.toString())
            }
            "ext.info" -> {
                val info = JSONObject()
                    .put("siteKey", siteName)
                    .put("siteName", siteName)
                    .put("homePage", siteUrl)
                    .put("enabled", true)
                    .put("matched", 0)
                    .put("ready", 0)
                resolveJson(id, info.toString())
            }
            "ext.toast" -> {
                val text = payload.optString("message", "")
                if (text.isNotBlank()) showToast(text)
                resolveJson(id, "{}")
            }
            "ui.getViewport" -> {
                mainHandler.post {
                    val info = JSONObject()
                        .put("width", webView.width)
                        .put("height", webView.height)
                    resolveJson(id, info.toString())
                }
            }
            "navigation.back" -> {
                mainHandler.post { if (webView.canGoBack()) webView.goBack() }
                resolveJson(id, "{}")
            }
            "navigation.reload" -> {
                mainHandler.post { webView.reload() }
                resolveJson(id, "{}")
            }
            else -> resolveJson(id, "{}")
        }
    }

    private fun handlePlayUrl(id: String, payload: JSONObject) {
        var url = payload.optString("url", "").trim()
        if (url.isEmpty()) {
            resolveJson(id, "{}")
            return
        }
        val title = payload.optString("title", "").ifBlank { siteName }
        val headers = mutableMapOf<String, String>()
        // 若站点传入 native-resource:// 网关地址，解包回真实 HTTP(S) 链接与请求头，避免 ExoPlayer 报运行时校验错
        if (url.startsWith("native-resource://", ignoreCase = true)) {
            val uri = Uri.parse(url)
            val inner = uri.getQueryParameter("url")?.trim().orEmpty()
            if (inner.isNotEmpty()) {
                url = inner
                uri.getQueryParameter("headers")?.let { rawH ->
                    runCatching { JSONObject(rawH) }.getOrNull()?.let { obj ->
                        val ks = obj.keys()
                        while (ks.hasNext()) {
                            val k = ks.next()
                            val v = obj.optString(k, "")
                            if (v.isNotEmpty()) headers[k] = v
                        }
                    }
                }
            }
        }
        payload.optJSONObject("headers")?.let { hObj ->
            val keys = hObj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val v = hObj.optString(k, "")
                if (v.isNotEmpty()) headers[k] = v
            }
        }
        // 补齐同域 Cookie（如 Cloudflare cf_clearance）与 WebView UA，便于 ExoPlayer 直连通过防盗链
        if (headers.keys.none { it.equals("Cookie", ignoreCase = true) }) {
            val cookie = runCatching { CookieManager.getInstance().getCookie(url) }.getOrNull()
            if (!cookie.isNullOrBlank()) headers["Cookie"] = cookie
        }
        if (headers.keys.none { it.equals("User-Agent", ignoreCase = true) }) {
            headers["User-Agent"] = webViewUa
        }
        mainHandler.post {
            onPlay(url, title, headers)
        }
        resolveJson(id, "{}")
    }

    private fun handleNetRequest(id: String, payload: JSONObject, isRetry: Boolean = false) {
        val urlString = payload.optString("url", "").trim()
        if (!urlString.startsWith("http://", ignoreCase = true) &&
            !urlString.startsWith("https://", ignoreCase = true)
        ) {
            resolveJson(id, errorBody("Unsupported url"))
            return
        }
        val method = payload.optString("method", "GET").uppercase()
        val responseType = payload.optString("responseType", "")

        runCatching {
            val builder = Request.Builder()
                .url(urlString)
                .header("User-Agent", webViewUa)

            var contentType: String? = null
            var hasExplicitCookie = false
            payload.optJSONObject("headers")?.let { hObj ->
                val keys = hObj.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val v = hObj.optString(k, "")
                    if (v.isNotEmpty()) {
                        runCatching { builder.header(k, v) }
                        if (k.equals("Content-Type", ignoreCase = true)) contentType = v
                        if (k.equals("Cookie", ignoreCase = true)) hasExplicitCookie = true
                    }
                }
            }

            // 默认复用 WebView CookieJar（含 cf_clearance），无需站点显式传 credentials=include
            if (!hasExplicitCookie) {
                val cookie = runCatching { CookieManager.getInstance().getCookie(urlString) }.getOrNull()
                if (!cookie.isNullOrBlank()) {
                    runCatching { builder.header("Cookie", cookie) }
                }
            }

            if (method != "GET" && method != "HEAD") {
                val bodyStr = payload.optString("body", "")
                val mediaType = (contentType ?: "text/plain; charset=utf-8").toMediaTypeOrNull()
                builder.method(method, bodyStr.toRequestBody(mediaType))
            } else {
                builder.method(method, null)
            }

            httpClient.newCall(builder.build()).execute().use { resp ->
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                val headersObj = JSONObject()
                val setCookies = JSONArray()
                var updatedCookie = false
                for (name in resp.headers.names()) {
                    val vals = resp.headers.values(name)
                    headersObj.put(name, JSONArray(vals))
                    if (name.equals("Set-Cookie", ignoreCase = true)) {
                        vals.forEach { c ->
                            setCookies.put(c)
                            runCatching {
                                CookieManager.getInstance().setCookie(urlString, c)
                                updatedCookie = true
                            }
                        }
                    }
                }
                if (updatedCookie) {
                    runCatching { CookieManager.getInstance().flush() }
                }

                val rawText = if (responseType == "base64") "" else bytes.toString(Charsets.UTF_8)
                val isCfChallenge = !isRetry &&
                    onCloudflareChallenge != null &&
                    isCloudflareChallengeResponse(resp.code, resp.header("cf-mitigated"), resp.header("Server"), rawText)
                if (isCfChallenge) {
                    val host = Uri.parse(urlString).host?.lowercase().orEmpty()
                    if (host.isNotEmpty()) {
                        cfProtectedHosts.add(host)
                        // 若该域名已通过过验证，优先走同域隐藏 WebView fetch 复用 Chromium TLS 指纹
                        if (method == "GET" && responseType != "base64") {
                            val fetched = tryFetchInHiddenWebView(host, urlString, payload.optJSONObject("headers"), responseType, id)
                            if (fetched) return@use
                        }
                        val cooldownUntil = hostCooldownUntil[host] ?: 0L
                        if (System.currentTimeMillis() > cooldownUntil) {
                            enqueueCloudflareChallenge(host, urlString) { passed, capturedHtml ->
                                if (passed) {
                                    val canUseCaptured = method == "GET" &&
                                        responseType != "base64" &&
                                        responseType != "json" &&
                                        !capturedHtml.isNullOrBlank() &&
                                        !isCloudflareChallengeResponse(403, null, "cloudflare", capturedHtml)
                                    if (canUseCaptured) {
                                        resolveNetResponse(
                                            id,
                                            200,
                                            urlString,
                                            JSONObject(),
                                            JSONArray(),
                                            responseType,
                                            capturedHtml!!.toByteArray(Charsets.UTF_8),
                                            capturedHtml
                                        )
                                    } else {
                                        scope.launch { handleNetRequest(id, payload, isRetry = true) }
                                    }
                                } else {
                                    resolveNetResponse(id, resp.code, resp.request.url.toString(), headersObj, setCookies, responseType, bytes, rawText)
                                }
                            }
                            return@use
                        }
                    }
                }

                resolveNetResponse(id, resp.code, resp.request.url.toString(), headersObj, setCookies, responseType, bytes, rawText)
            }
        }.onFailure { err ->
            resolveJson(id, errorBody(err.message ?: "Request failed"))
        }
    }

    /**
     * 使用隐藏同域 WebView 执行 fetch()，保留 Chromium TLS/HTTP2 指纹与 cf_clearance Cookie。
     * 仅在隐藏 WebView 已加载且同域可用时返回 true（异步通过 resolveNetResponse 回传结果）。
     */
    private fun tryFetchInHiddenWebView(
        host: String,
        urlString: String,
        headersObj: JSONObject?,
        responseType: String,
        reqId: String
    ): Boolean {
        val origin = "https://$host/"
        val hasExisting = synchronized(cfFetchWebViews) { cfFetchWebViews.containsKey(host) }
        if (!hasExisting) {
            // 首次触发时后台预热隐藏 WebView，不阻塞当前验证弹窗流程
            mainHandler.post {
                val already = synchronized(cfFetchWebViews) { cfFetchWebViews.containsKey(host) }
                if (already) return@post
                val wv = WebView(context).apply {
                    CookieManager.getInstance().setAcceptCookie(true)
                    CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    settings.mixedContentMode = android.webkit.WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                    webViewClient = object : android.webkit.WebViewClient() {
                        override fun shouldInterceptRequest(
                            view: WebView?,
                            request: WebResourceRequest?
                        ): WebResourceResponse? {
                            if (request != null && !request.isForMainFrame) {
                                val rh = request.url?.host?.lowercase().orEmpty()
                                val base = host.split('.').takeLast(2).joinToString(".")
                                val allowed = rh.isEmpty() || rh == host || rh == base ||
                                    rh.endsWith(".$base") || rh.endsWith("cloudflare.com")
                                if (!allowed) {
                                    return WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
                                }
                            }
                            return super.shouldInterceptRequest(view, request)
                        }
                    }
                    addJavascriptInterface(object {
                        @JavascriptInterface
                        fun onFetchDone(cbId: String, status: Int, finalUrl: String, body: String) {
                            val cb = cfFetchCallbacks.remove(cbId) ?: return
                            cb(status, finalUrl, body)
                        }
                    }, "_bentvCfFetch")
                    loadUrl(origin)
                }
                synchronized(cfFetchWebViews) { cfFetchWebViews[host] = wv }
            }
            return false
        }

        val wv = synchronized(cfFetchWebViews) { cfFetchWebViews[host] } ?: return false
        val cbId = "cf_${reqId}_${System.currentTimeMillis()}"
        cfFetchCallbacks[cbId] = { status, finalUrl, body ->
            val bytes = body.toByteArray(Charsets.UTF_8)
            resolveNetResponse(reqId, status, finalUrl.ifBlank { urlString }, JSONObject(), JSONArray(), responseType, bytes, body)
        }
        val headersJson = headersObj?.toString() ?: "{}"
        val quotedUrl = JSONObject.quote(urlString)
        val quotedCb = JSONObject.quote(cbId)
        val js = """
            (function(){
              var opts = { method: 'GET', credentials: 'include' };
              var rawH = $headersJson;
              var cleanH = {};
              for (var k in rawH) {
                var kl = k.toLowerCase();
                if (kl !== 'user-agent' && kl !== 'cookie' && kl !== 'host' && kl !== 'origin' && kl !== 'referer') {
                  cleanH[k] = rawH[k];
                }
              }
              if (Object.keys(cleanH).length > 0) opts.headers = cleanH;
              fetch($quotedUrl, opts).then(function(r){
                return r.text().then(function(t){
                  window._bentvCfFetch.onFetchDone($quotedCb, r.status, r.url || $quotedUrl, t);
                });
              }).catch(function(e){
                window._bentvCfFetch.onFetchDone($quotedCb, 0, $quotedUrl, '');
              });
            })();
        """.trimIndent()
        mainHandler.post {
            wv.evaluateJavascript(js, null)
        }
        return true
    }

    private fun resolveNetResponse(
        id: String,
        statusCode: Int,
        finalUrl: String,
        headersObj: JSONObject,
        setCookies: JSONArray,
        responseType: String,
        bytes: ByteArray,
        rawText: String
    ) {
        val out = JSONObject()
            .put("ok", statusCode in 200..299)
            .put("status", statusCode)
            .put("url", finalUrl)
            .put("headers", headersObj)
            .put("cookies", setCookies)

        when (responseType) {
            "base64" -> out.put("body", Base64.encodeToString(bytes, Base64.NO_WRAP))
            "json" -> {
                val parsed: Any = runCatching { JSONObject(rawText) }.getOrNull()
                    ?: runCatching { JSONArray(rawText) }.getOrNull()
                    ?: rawText
                out.put("body", parsed)
            }
            else -> out.put("body", rawText)
        }
        resolveJson(id, out.toString())
    }

    private fun isCloudflareChallengeResponse(
        statusCode: Int,
        cfMitigated: String?,
        server: String?,
        body: String
    ): Boolean {
        if (statusCode != 403 && statusCode != 503) return false
        if (cfMitigated?.equals("challenge", ignoreCase = true) == true) return true
        val isCfServer = server?.contains("cloudflare", ignoreCase = true) == true
        if (!isCfServer && !body.contains("__cf_chl_", ignoreCase = true)) return false
        return body.contains("cf-browser-verification", ignoreCase = true) ||
            body.contains("__cf_chl_", ignoreCase = true) ||
            body.contains("challenge-platform", ignoreCase = true) ||
            body.contains("cf_chl_opt", ignoreCase = true) ||
            body.contains("Just a moment", ignoreCase = true) ||
            body.contains("Attention Required!", ignoreCase = true)
    }

    private fun enqueueCloudflareChallenge(host: String, url: String, onDone: (Boolean, String?) -> Unit) {
        val shouldOpen: Boolean
        synchronized(challengeLock) {
            val list = challengeWaiters[host]
            if (list != null) {
                list.add(onDone)
                shouldOpen = false
            } else {
                challengeWaiters[host] = mutableListOf(onDone)
                shouldOpen = true
            }
        }
        if (!shouldOpen) return
        mainHandler.post {
            val handler = onCloudflareChallenge
            if (handler == null) {
                finishChallenge(host, false, null)
                return@post
            }
            handler(url) { passed, html ->
                finishChallenge(host, passed, html)
            }
        }
    }

    private fun finishChallenge(host: String, passed: Boolean, html: String?) {
        // 无论取消还是通过都写入冷却窗口：防止 OkHttp 因 TLS 指纹与 WebView 不一致而无限循环弹窗
        val cooldownMs = if (passed) 120_000L else 30_000L
        hostCooldownUntil[host] = System.currentTimeMillis() + cooldownMs
        val callbacks: List<(Boolean, String?) -> Unit>
        synchronized(challengeLock) {
            callbacks = challengeWaiters.remove(host).orEmpty().toList()
        }
        callbacks.forEach { cb -> cb(passed, html) }
    }

    /**
     * 拦截 native-resource://local/webResource?url=...&headers=... 请求，
     * 补齐自定义请求头与 Cookie 后回源返回给 WebView。
     */
    fun handleNativeResourceRequest(request: WebResourceRequest): WebResourceResponse? {
        val uri = request.url ?: return null
        if (!uri.scheme.equals("native-resource", ignoreCase = true)) return null
        val target = uri.getQueryParameter("url") ?: return null
        if (!target.startsWith("http://", ignoreCase = true) &&
            !target.startsWith("https://", ignoreCase = true)
        ) return null

        return runCatching {
            val builder = Request.Builder()
                .url(target)
                .header("User-Agent", webViewUa)

            var hasExplicitCookie = false
            uri.getQueryParameter("headers")?.let { rawHeaders ->
                runCatching { JSONObject(rawHeaders) }.getOrNull()?.let { obj ->
                    val keys = obj.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        val v = obj.optString(k, "")
                        if (v.isNotEmpty()) {
                            runCatching { builder.header(k, v) }
                            if (k.equals("Cookie", ignoreCase = true)) hasExplicitCookie = true
                        }
                    }
                }
            }
            if (!hasExplicitCookie) {
                val cookie = runCatching { CookieManager.getInstance().getCookie(target) }.getOrNull()
                if (!cookie.isNullOrBlank()) runCatching { builder.header("Cookie", cookie) }
            }

            httpClient.newCall(builder.build()).execute().use { resp ->
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                val rawCt = resp.header("Content-Type") ?: inferMimeType(target)
                val mime = rawCt.substringBefore(';').trim().ifEmpty { "application/octet-stream" }
                val charset = rawCt.substringAfter("charset=", "").substringBefore(';').trim()
                    .ifEmpty { "utf-8" }
                val respHeaders = mutableMapOf(
                    "Access-Control-Allow-Origin" to "*",
                    "Access-Control-Allow-Headers" to "*"
                )
                WebResourceResponse(
                    mime,
                    charset,
                    resp.code,
                    resp.message.ifBlank { "OK" },
                    respHeaders,
                    ByteArrayInputStream(bytes)
                )
            }
        }.getOrNull()
    }

    private fun buildGatewayUrl(target: String, payload: JSONObject): String {
        val sb = StringBuilder("native-resource://local/webResource?url=")
            .append(URLEncoder.encode(target, "UTF-8"))
        payload.optJSONObject("headers")?.let {
            sb.append("&headers=").append(URLEncoder.encode(it.toString(), "UTF-8"))
        }
        if (payload.optString("credentials") == "include") {
            sb.append("&credentials=include")
        }
        return sb.toString()
    }

    private fun errorBody(message: String): String = JSONObject()
        .put("ok", false)
        .put("status", 500)
        .put("body", "")
        .put("error", message)
        .put("headers", JSONObject())
        .toString()

    private fun sanitize(raw: String): String =
        raw.filter { it.isLetterOrDigit() || it == '_' || it == '-' || it == '.' }

    private fun cacheKey(rawKey: String, rule: String): String {
        val r = sanitize(rule)
        return cachePrefix + (if (r.isEmpty()) "" else "${r}_") + sanitize(rawKey)
    }

    private fun showToast(text: String) {
        mainHandler.post {
            Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
        }
    }

    private fun resolveValue(id: String, value: String) {
        resolveJson(id, JSONObject.quote(value))
    }

    private fun resolveJson(id: String, jsonLiteral: String) {
        val quotedId = JSONObject.quote(id)
        val js = """
            (function(){
              var n = window.fongmiNative;
              if (!n) return;
              var r = n._res && n._res[$quotedId];
              if (r) {
                delete n._res[$quotedId];
                r.resolve($jsonLiteral);
              } else if (n.resolve) {
                n.resolve($quotedId, $jsonLiteral);
              }
            })();
        """.trimIndent()
        mainHandler.post {
            webView.evaluateJavascript(js, null)
        }
    }

    private fun inferMimeType(url: String): String {
        val path = Uri.parse(url).path?.lowercase().orEmpty()
        return when {
            path.endsWith(".jpg") || path.endsWith(".jpeg") -> "image/jpeg"
            path.endsWith(".png") -> "image/png"
            path.endsWith(".webp") -> "image/webp"
            path.endsWith(".gif") -> "image/gif"
            path.endsWith(".mp4") || path.endsWith(".m4v") -> "video/mp4"
            path.endsWith(".ts") -> "video/mp2t"
            path.endsWith(".m3u8") -> "application/vnd.apple.mpegurl"
            path.endsWith(".m4s") -> "video/iso.segment"
            path.endsWith(".vtt") -> "text/vtt"
            else -> "application/octet-stream"
        }
    }

    companion object {
        private const val DEFAULT_UA =
            "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"

        private val SDK_SOURCE = """
            if (!window.__bentvFmInjected) {
              window.__bentvFmInjected = true;
              window.flutter_inappwebview = {
                callHandler: function (name, msg) {
                  if (window._bentvFmBridge && window._bentvFmBridge.postMessage) {
                    window._bentvFmBridge.postMessage(JSON.stringify(msg));
                  }
                }
              };
              (function () {
                var resourceOrigin = 'native-resource://local';
                function post(method, payload, withPromise) {
                  var id = '__fq' + (Date.now() * 1000 + Math.floor(Math.random() * 1000));
                  var msg = { id: id, method: method, payload: payload || {} };
                  if (!withPromise) {
                    window.flutter_inappwebview.callHandler('fm', msg);
                    return undefined;
                  }
                  return new Promise(function (resolve, reject) {
                    var native = window.fongmiNative = window.fongmiNative || { _res: {} };
                    native._res[id] = { resolve: resolve, reject: reject };
                    window.flutter_inappwebview.callHandler('fm', msg);
                    setTimeout(function () {
                      if (!native._res[id]) return;
                      delete native._res[id];
                      reject(new Error('Native call timeout: ' + method));
                    }, 60000);
                  });
                }
                function fmInvoke(method, payload) { return post(method, payload, true); }
                var player = {
                  playUrl: function (url, title, options) {
                    return post('player.playUrl', Object.assign({}, options || {}, { url: url, title: title }), true);
                  },
                  playVod: function (siteKey, vodId, title, pic, options) {
                    if (siteKey && typeof siteKey === 'object') return post('player.playVod', siteKey, true);
                    return post('player.playVod', Object.assign({}, options || {}, { siteKey: siteKey, vodId: vodId, title: title, pic: pic }), true);
                  },
                  playVodInline: function (opt) { return post('player.playVodInline', opt || {}, true); },
                  preloadArtwork: function (pic, wallPic) { return post('player.preloadArtwork', { pic: pic, wallPic: wallPic }, true); },
                  control: function (action) { return post('player.control', { action: action }, true); },
                  status: function () { return post('player.status', {}, true); },
                  play: function (url, title, options) {
                    return post('player.playUrl', Object.assign({}, options || {}, { url: url, title: title }), true);
                  }
                };
                var app = {
                  search: function (query) { return post('app.search', { query: query }, true); },
                  openVod: function (opt) { return post('app.openVod', opt || {}, true); },
                  openLive: function () { return post('app.openLive', {}, true); },
                  openKeep: function () { return post('app.openKeep', {}, true); },
                  openSetting: function () { return post('app.openSetting', {}, true); },
                  history: function () { return post('app.history', {}, true); }
                };
                var nav = {
                  back: function () { return post('navigation.back', {}, true); },
                  reload: function () { return post('navigation.reload', {}, true); }
                };
                var cache = {
                  set: function (k, v, rule) { return post('cache.set', { k: k, v: v, rule: rule || '' }, true); },
                  get: function (k, rule) { return post('cache.get', { k: k, rule: rule || '' }, true); },
                  del: function (k, rule) { return post('cache.del', { k: k, rule: rule || '' }, true); },
                  clear: function (rule) { return post('cache.clear', { rule: rule || '' }, true); }
                };
                function fmRes(url, options) {
                  if (!resourceOrigin || !url) return url;
                  var out = resourceOrigin + '/webResource?url=' + encodeURIComponent(url);
                  options = options || {};
                  if (options.headers) out += '&headers=' + encodeURIComponent(JSON.stringify(options.headers));
                  if (options.credentials === 'include') out += '&credentials=include';
                  return out;
                }
                var net = {
                  request: function (url, opt) {
                    if (url && typeof url === 'object') return post('net.request', url, true);
                    return post('net.request', Object.assign({}, opt || {}, { url: url }), true);
                  },
                  resourceUrl: function (url, options) { return fmRes(url, options); }
                };
                function fmReq(url, opt) {
                  return post('net.request', Object.assign({}, opt || {}, { url: url }), true);
                }
                function fmConfig() { return post('config.info', {}, true); }
                fmConfig.info = fmConfig;
                function fmSearch(keyword) { return post('app.search', { query: keyword }, true); }
                function fmBack() { return post('navigation.back', {}, true); }
                function fmReload() { return post('navigation.reload', {}, true); }
                var fmPan = {
                  play: function (payload) { return post('pan.play', payload || {}, true); },
                  check: function (items) { return post('pan.check', { items: items || [] }, true); }
                };
                var fmUi = {
                  setChrome: function (options) { return post('ui.setChrome', options || {}, true); },
                  setToolbar: function (visible) { return post('ui.setToolbar', { visible: visible !== false }, true); },
                  restoreChrome: function () { return post('ui.restoreChrome', {}, true); },
                  getViewport: function () { return post('ui.getViewport', {}, true); }
                };
                var fmExt = {
                  info: function () { return post('ext.info', {}, true); },
                  log: function (message, data) { return post('ext.log', { message: message, data: data }, true); },
                  toast: function (message) { return post('ext.toast', { message: message }, true); }
                };
                var site = { info: function () { return post('site.info', {}, true); } };
                var device = { info: function () { return post('device.info', {}, true); } };
                function fmHistory() { return post('app.history', {}, true); }
                fmHistory.list = fmHistory;

                window.fm = {
                  invoke: fmInvoke,
                  player: player,
                  net: net,
                  app: app,
                  navigation: nav,
                  cache: cache,
                  config: fmConfig,
                  site: site.info,
                  device: device.info,
                  history: fmHistory,
                  req: fmReq,
                  res: fmRes,
                  play: player.playUrl,
                  vod: player.playVod,
                  vodInline: player.playVodInline,
                  search: fmSearch,
                  config_info: fmConfig,
                  pan: fmPan,
                  ui: fmUi,
                  ext: fmExt,
                  back: fmBack,
                  reload: fmReload,
                  history_list: fmHistory,
                  preloadArtwork: player.preloadArtwork,
                  ctrl: player.control,
                  stat: player.status,
                  openVod: app.openVod,
                  openLive: app.openLive,
                  openKeep: app.openKeep,
                  openSetting: app.openSetting
                };
                window.fongmi = window.fm;
                window.webhome = window.fm;
                try {
                  if (document.documentElement) document.documentElement.classList.add('fm-native');
                  if (window.CustomEvent) window.dispatchEvent(new CustomEvent('fmsdk'));
                } catch (e) {}
              })();
            }
        """.trimIndent()
    }
}
