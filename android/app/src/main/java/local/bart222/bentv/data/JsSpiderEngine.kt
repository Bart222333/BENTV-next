package local.bart222.bentv.data

import android.annotation.SuppressLint
import android.content.Context
import android.text.Html
import android.webkit.JavascriptInterface
import android.webkit.WebView
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * 安卓端 JS Spider 运行时（对齐 macOS BTvod 的 JsSpiderRuntime）：
 * - 复用系统 Chromium V8（离屏无头 WebView）执行 ES2020+ 脚本，零额外原生依赖；
 * - 通过 @JavascriptInterface 提供同步 `req(url, options)` HTTP 桥，与 QuickJS 语义 1:1；
 * - 同时支持 WebHomeTV Widget 协议（WidgetMetadata / Widget.http / Widget.html）与
 *   FongMi/CatVod `__JS_SPIDER__` 协议（init / home / homeVod / category / detail / play / search）。
 */
class JsSpiderEngine private constructor(
    private val appContext: Context,
    private val webView: WebView,
    private val pending: ConcurrentHashMap<String, CompletableDeferred<String>>,
    val isWidgetMode: Boolean,
    val widgetMetadata: JSONObject
) {

    private val callMutex = Mutex()
    private val detailCache = ConcurrentHashMap<String, Pair<String, Long>>()

    suspend fun loadCategories(): List<VodCategory> = callMutex.withLock {
        if (isWidgetMode) {
            val modules = widgetMetadata.optJSONArray("modules") ?: return@withLock emptyList()
            val searchFn = widgetMetadata.optJSONObject("search")?.optString("functionName").orEmpty()
            val out = mutableListOf<VodCategory>()
            for (i in 0 until modules.length()) {
                val m = modules.optJSONObject(i) ?: continue
                val id = m.optString("id")
                val title = m.optString("title")
                val fn = m.optString("functionName")
                if (id.isNotBlank() && title.isNotBlank() && isListWidgetModule(m) && fn != searchFn) {
                    val filters = parseWidgetFilters(m)
                    out.add(VodCategory(id = id, name = title, filters = filters))
                }
            }
            return@withLock out
        }

        val homeJson = runCatching { callSpider("home", emptyList()) }.getOrDefault("{}")
        val obj = runCatching { JSONObject(homeJson) }.getOrNull() ?: return@withLock emptyList()
        val arr = obj.optJSONArray("class") ?: return@withLock emptyList()
        val out = mutableListOf<VodCategory>()
        for (i in 0 until arr.length()) {
            val c = arr.optJSONObject(i) ?: continue
            val id = c.optString("type_id")
            val name = c.optString("type_name")
            if (id.isNotBlank() && name.isNotBlank()) out.add(VodCategory(id, name))
        }
        out
    }

    suspend fun loadList(
        page: Int,
        tid: String?,
        keyword: String?,
        extraParams: Map<String, String> = emptyMap()
    ): VodListResult = callMutex.withLock {
        if (isWidgetMode) {
            val module = widgetModuleForCall(widgetMetadata, tid, keyword.orEmpty())
            val fnName = module?.optString("functionName")?.ifBlank { null } ?: "loadHot"
            val params = JSONObject().apply {
                put("page", page)
                if (!keyword.isNullOrBlank()) put("keyword", keyword)
                extraParams.forEach { (k, v) ->
                    if (k.isNotBlank() && v.isNotBlank()) put(k, v)
                }
            }
            injectParamDefaults(params, module, widgetMetadata)
            val raw = callAsyncGlobal(fnName, listOf(params.toString()))
            val items = mapWidgetItems(raw)
            return@withLock VodListResult(
                page = page,
                pageCount = if (items.isEmpty()) page else page + 1,
                total = items.size,
                categories = emptyList(),
                list = items
            )
        }

        val raw = when {
            !keyword.isNullOrBlank() -> callSpider("search", listOf(keyword, ""))
            !tid.isNullOrBlank() -> callSpider("category", listOf(tid, page.toString(), "", ""))
            else -> callSpider("homeVod", emptyList())
        }
        parseMaccmsList(raw, page)
    }

    private fun parseWidgetFilters(module: JSONObject): List<VodFilterGroup> {
        val paramsArr = module.optJSONArray("params") ?: return emptyList()
        val groups = mutableListOf<VodFilterGroup>()
        for (i in 0 until paramsArr.length()) {
            val entry = paramsArr.optJSONObject(i) ?: continue
            val name = entry.optString("name")
            val enums = entry.optJSONArray("enumOptions") ?: continue
            if (name.isBlank() || enums.length() == 0) continue
            val options = mutableListOf<VodFilterOption>()
            for (j in 0 until enums.length()) {
                val opt = enums.optJSONObject(j) ?: continue
                val title = opt.optString("title")
                val value = opt.optString("value")
                if (title.isNotBlank() && value.isNotBlank()) {
                    options.add(VodFilterOption(title = title, value = value))
                }
            }
            if (options.isNotEmpty()) {
                groups.add(
                    VodFilterGroup(
                        name = name,
                        title = entry.optString("title").ifBlank { name },
                        defaultValue = entry.optString("value").ifBlank { options.first().value },
                        options = options
                    )
                )
            }
        }
        return groups
    }

    suspend fun loadDetail(vodId: String): VodDetail = callMutex.withLock {
        if (isWidgetMode) {
            val now = System.currentTimeMillis()
            val cached = detailCache[vodId]
            val raw = if (cached != null && cached.second > now) {
                cached.first
            } else {
                val fetched = callAsyncGlobal("loadDetail", listOf(vodId))
                val ttlSec = widgetMetadata.optLong("detailCacheDuration", 300L).coerceIn(30L, 3600L)
                detailCache[vodId] = fetched to (now + ttlSec * 1000L)
                fetched
            }
            return@withLock parseWidgetDetail(raw, vodId)
        }

        val raw = callSpider("detail", listOf(vodId))
        parseMaccmsDetail(raw, vodId)
    }

    data class ResolvedPlay(
        val url: String,
        val headers: Map<String, String> = emptyMap(),
        val qualityStreams: List<StreamVariant> = emptyList()
    )

    suspend fun resolvePlay(detail: VodDetail, episode: VodEpisode): ResolvedPlay =
        callMutex.withLock {
            if (isWidgetMode) {
                val params = JSONObject().apply {
                    put("id", detail.id)
                    put("link", detail.id)
                    put("title", detail.name)
                    if (episode.url.isNotBlank()) put("episodeUrl", episode.url)
                    if (episode.episodeName.isNotBlank()) put("episodeName", episode.episodeName)
                }
                val raw = runCatching { callAsyncGlobal("loadResource", listOf(params.toString())) }.getOrNull()
                if (!raw.isNullOrBlank()) {
                    val arr = runCatching { JSONArray(raw) }.getOrNull()
                    if (arr != null && arr.length() > 0) {
                        val seenUrls = LinkedHashSet<String>()
                        val variants = mutableListOf<StreamVariant>()
                        for (i in 0 until arr.length()) {
                            val item = arr.optJSONObject(i) ?: continue
                            val u = item.optString("url").trim()
                            if (u.isBlank() || !seenUrls.add(u)) continue
                            val name = item.optString("name").trim().ifBlank { "线路 ${variants.size + 1}" }
                            val headers = item.optJSONObject("customHeaders").toStringMap()
                            variants.add(StreamVariant(name = name, url = u, headers = headers))
                        }
                        val first = variants.firstOrNull()
                        if (first != null) {
                            return@withLock ResolvedPlay(
                                url = first.url,
                                headers = first.headers,
                                qualityStreams = if (variants.size > 1) variants else emptyList()
                            )
                        }
                    }
                }
                return@withLock ResolvedPlay(url = episode.url)
            }

            val raw = runCatching {
                callSpider("play", listOf(detail.id, episode.url, ""))
            }.getOrNull()
            if (!raw.isNullOrBlank()) {
                val obj = runCatching { JSONObject(raw) }.getOrNull()
                val playedUrl = obj?.optString("url").orEmpty().ifBlank { episode.url }
                val headers = mutableMapOf<String, String>()
                val hObj = obj?.optJSONObject("header") ?: obj?.optJSONObject("headers")
                if (hObj != null) {
                    headers.putAll(hObj.toStringMap())
                } else {
                    val hStr = obj?.optString("header").orEmpty()
                    if (hStr.startsWith("{")) {
                        runCatching { JSONObject(hStr) }.getOrNull()?.let { headers.putAll(it.toStringMap()) }
                    }
                }
                return@withLock ResolvedPlay(url = playedUrl, headers = headers)
            }
            ResolvedPlay(url = episode.url)
        }

    fun destroy() {
        val destroyAction = Runnable {
            runCatching {
                webView.removeJavascriptInterface("__bentvBridge")
                webView.stopLoading()
                webView.destroy()
            }
        }
        val mainLooper = android.os.Looper.getMainLooper()
        if (android.os.Looper.myLooper() == mainLooper) {
            destroyAction.run()
        } else {
            android.os.Handler(mainLooper).post(destroyAction)
        }
    }

    // MARK: - 底层 JS 调用

    private suspend fun callAsyncGlobal(fnName: String, args: List<String>): String {
        val argsLiteral = args.joinToString(",") { arg ->
            val t = arg.trim()
            if ((t.startsWith("{") || t.startsWith("[")) &&
                runCatching { if (t.startsWith("{")) JSONObject(t) else JSONArray(t) }.isSuccess
            ) {
                t
            } else {
                JSONObject.quote(arg)
            }
        }
        val script = """
            (function(cbId) {
              try {
                var fn = globalThis[${JSONObject.quote(fnName)}];
                if (typeof fn !== "function") {
                  __bentvBridge.onCallback(cbId, true, JSON.stringify({ __missing: true, error: "missing function " + ${JSONObject.quote(fnName)} }));
                  return;
                }
                Promise.resolve(fn.apply(null, [$argsLiteral])).then(
                  function(v) {
                    var out = (typeof v === "string") ? v : JSON.stringify(v == null ? null : v);
                    __bentvBridge.onCallback(cbId, true, out);
                  },
                  function(err) {
                    __bentvBridge.onCallback(cbId, false, String((err && err.message) || err));
                  }
                );
              } catch (e) {
                __bentvBridge.onCallback(cbId, false, String((e && e.message) || e));
              }
            })
        """.trimIndent()
        return evalAsync(script)
    }

    private suspend fun callSpider(fnName: String, args: List<String>): String {
        val argsLiteral = args.joinToString(",") { JSONObject.quote(it) }
        val script = """
            (function(cbId) {
              try {
                var holder = globalThis.__JS_SPIDER__;
                if (!holder || typeof holder[${JSONObject.quote(fnName)}] !== "function") {
                  __bentvBridge.onCallback(cbId, false, "脚本未导出 __JS_SPIDER__." + ${JSONObject.quote(fnName)});
                  return;
                }
                Promise.resolve(holder[${JSONObject.quote(fnName)}]($argsLiteral)).then(
                  function(v) {
                    var out = (typeof v === "string") ? v : JSON.stringify(v == null ? null : v);
                    __bentvBridge.onCallback(cbId, true, out);
                  },
                  function(err) {
                    __bentvBridge.onCallback(cbId, false, String((err && err.message) || err));
                  }
                );
              } catch (e) {
                __bentvBridge.onCallback(cbId, false, String((e && e.message) || e));
              }
            })
        """.trimIndent()
        return evalAsync(script)
    }

    private suspend fun evalAsync(fnTakingCbId: String, timeoutMs: Long = 45_000L): String {
        val cbId = UUID.randomUUID().toString()
        val deferred = CompletableDeferred<String>()
        pending[cbId] = deferred
        val js = "($fnTakingCbId)(${JSONObject.quote(cbId)});"
        withContext(Dispatchers.Main) {
            webView.evaluateJavascript(js, null)
        }
        return try {
            withTimeout(timeoutMs) { deferred.await() }
        } finally {
            pending.remove(cbId)
        }
    }

    // MARK: - Widget & Maccms 解析工具

    private fun isListWidgetModule(module: JSONObject): Boolean {
        val type = module.optString("type")
        return type.isBlank() || type !in setOf("stream", "subtitle", "danmu")
    }

    private fun widgetModuleForCall(metadata: JSONObject, moduleId: String?, keyword: String): JSONObject? {
        val modules = metadata.optJSONArray("modules") ?: JSONArray()
        if (keyword.isNotBlank()) {
            val search = metadata.optJSONObject("search")
            if (search != null && search.optString("functionName").isNotBlank()) return search
        }
        if (!moduleId.isNullOrBlank()) {
            for (i in 0 until modules.length()) {
                val m = modules.optJSONObject(i) ?: continue
                if (m.optString("id") == moduleId) return m
            }
        }
        val searchFn = metadata.optJSONObject("search")?.optString("functionName").orEmpty()
        for (i in 0 until modules.length()) {
            val m = modules.optJSONObject(i) ?: continue
            if (isListWidgetModule(m) && (keyword.isBlank() || m.optString("functionName") != searchFn)) {
                return m
            }
        }
        for (i in 0 until modules.length()) {
            val m = modules.optJSONObject(i) ?: continue
            if (isListWidgetModule(m)) return m
        }
        return null
    }

    private fun injectParamDefaults(params: JSONObject, module: JSONObject?, metadata: JSONObject) {
        val sources = listOfNotNull(metadata.optJSONArray("globalParams"), module?.optJSONArray("params"))
        for (arr in sources) {
            for (i in 0 until arr.length()) {
                val entry = arr.optJSONObject(i) ?: continue
                val name = entry.optString("name")
                if (name.isBlank() || params.has(name)) continue
                val value = entry.optString("value")
                if (value.isNotBlank()) {
                    params.put(name, value)
                    continue
                }
                val enums = entry.optJSONArray("enumOptions")
                val firstEnum = enums?.optJSONObject(0)?.optString("value").orEmpty()
                if (firstEnum.isNotBlank()) {
                    params.put(name, firstEnum)
                    continue
                }
                val placeholders = entry.optJSONArray("placeholders")
                val firstPh = placeholders?.optJSONObject(0)?.optString("value").orEmpty()
                if (firstPh.isNotBlank()) {
                    params.put(name, firstPh)
                }
            }
        }
    }

    private fun mapWidgetItems(raw: String): List<VodItem> {
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        val out = mutableListOf<VodItem>()
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            val id = item.optString("id")
            val title = decodeHtmlEntities(item.optString("title"))
            if (id.isBlank() && title.isBlank()) continue
            val cover = widgetCover(item)
            val remarks = item.optString("durationText").ifBlank { item.optString("releaseDate") }
            out.add(VodItem(id = id, name = title, picUrl = cover, remarks = remarks))
        }
        return out
    }

    private fun widgetCover(item: JSONObject): String {
        val cover = item.optString("coverUrl")
        if (cover.isNotBlank()) return cover
        for (key in listOf("posterPath", "backdropPath")) {
            val p = item.optString(key)
            if (p.isNotBlank()) {
                return if (p.startsWith("http")) p
                else "https://image.tmdb.org/t/p/w342" + if (p.startsWith("/")) p else "/$p"
            }
        }
        return ""
    }

    private fun parseWidgetDetail(raw: String, vodId: String): VodDetail {
        val obj = runCatching { JSONObject(raw) }.getOrNull() ?: error("详情返回格式异常")
        if (obj.optBoolean("__missing", false)) {
            error("该站源为数据型模块（仅浏览榜单，无详情/播放链路）")
        }
        val err = obj.optString("error")
        if (err.isNotBlank()) error("详情拉取失败：$err")

        val episodes = mutableListOf<VodEpisode>()
        val videoUrl = obj.optString("videoUrl")
        if (videoUrl.isNotBlank()) {
            episodes.add(VodEpisode(sourceName = "线路", episodeName = "HD", url = videoUrl))
        } else {
            val streams = obj.optJSONArray("streams")
            if (streams != null) {
                for (i in 0 until streams.length()) {
                    val s = streams.optJSONObject(i) ?: continue
                    val u = s.optString("url")
                    if (u.isNotBlank()) {
                        episodes.add(
                            VodEpisode(
                                sourceName = "线路",
                                episodeName = s.optString("name", "线路 ${i + 1}"),
                                url = u
                            )
                        )
                    }
                }
            }
        }
        // 部分 Widget（如 Pornhub）仅在 loadResource 返回真实播放地址，给一个占位按钮触发 loadResource
        if (episodes.isEmpty()) {
            episodes.add(VodEpisode(sourceName = "线路", episodeName = "HD", url = vodId))
        }
        val actors = mutableListOf<VodActor>()
        val actorsArr = obj.optJSONArray("actors")
        if (actorsArr != null) {
            for (i in 0 until actorsArr.length()) {
                val a = actorsArr.optJSONObject(i) ?: continue
                val name = a.optString("name").trim()
                if (name.isNotBlank()) {
                    actors.add(
                        VodActor(
                            name = name,
                            path = a.optString("path").trim(),
                            kind = a.optString("kind").trim()
                        )
                    )
                }
            }
        }
        val actorText = obj.optString("actor").ifBlank {
            actors.joinToString(", ") { it.name }
        }
        return VodDetail(
            id = vodId,
            name = decodeHtmlEntities(obj.optString("title", "")),
            picUrl = obj.optString("coverUrl", ""),
            actor = actorText,
            actors = actors,
            summary = decodeHtmlEntities(obj.optString("description", "")),
            episodes = episodes
        )
    }

    suspend fun loadActorVideos(actor: VodActor, page: Int = 1): VodListResult = callMutex.withLock {
        if (isWidgetMode) {
            val params = JSONObject().apply {
                put("path", actor.path)
                put("name", actor.name)
                put("page", page)
            }
            val raw = runCatching {
                callAsyncGlobal("loadActorVideos", listOf(params.toString()))
            }.getOrNull()
            if (!raw.isNullOrBlank() && !raw.contains("\"__missing\":true")) {
                val items = mapWidgetItems(raw)
                return@withLock VodListResult(
                    page = page,
                    pageCount = if (items.isEmpty()) page else page + 1,
                    total = items.size,
                    categories = emptyList(),
                    list = items
                )
            }
            // 脚本未导出 loadActorVideos 时自动回退到按演员名搜索
            val searchModule = widgetModuleForCall(widgetMetadata, null, actor.name)
            val fnName = searchModule?.optString("functionName")?.ifBlank { null } ?: "search"
            val searchParams = JSONObject().apply {
                put("page", page)
                put("keyword", actor.name)
            }
            injectParamDefaults(searchParams, searchModule, widgetMetadata)
            val fallbackRaw = callAsyncGlobal(fnName, listOf(searchParams.toString()))
            val fallbackItems = mapWidgetItems(fallbackRaw)
            return@withLock VodListResult(
                page = page,
                pageCount = if (fallbackItems.isEmpty()) page else page + 1,
                total = fallbackItems.size,
                categories = emptyList(),
                list = fallbackItems
            )
        }
        val raw = callSpider("search", listOf(actor.name, ""))
        parseMaccmsList(raw, page)
    }

    private fun parseMaccmsList(raw: String, fallbackPage: Int): VodListResult {
        val obj = runCatching { JSONObject(raw) }.getOrNull() ?: return VodListResult(page = fallbackPage)
        val arr = obj.optJSONArray("list") ?: JSONArray()
        val list = mutableListOf<VodItem>()
        for (i in 0 until arr.length()) {
            val it = arr.optJSONObject(i) ?: continue
            list.add(
                VodItem(
                    id = it.optString("vod_id"),
                    name = it.optString("vod_name"),
                    picUrl = it.optString("vod_pic"),
                    remarks = it.optString("vod_remarks"),
                    typeName = it.optString("type_name"),
                    year = it.optString("vod_year")
                )
            )
        }
        return VodListResult(
            page = obj.optInt("page", fallbackPage),
            pageCount = obj.optInt("pagecount", 1).coerceAtLeast(1),
            total = obj.optInt("total", list.size),
            list = list
        )
    }

    private fun parseMaccmsDetail(raw: String, vodId: String): VodDetail {
        val obj = runCatching { JSONObject(raw) }.getOrNull() ?: error("详情解析失败")
        val item = obj.optJSONArray("list")?.optJSONObject(0) ?: error("未找到影片详情")
        val fromParts = item.optString("vod_play_from").split("\$\$\$")
        val urlParts = item.optString("vod_play_url").split("\$\$\$")
        val episodes = mutableListOf<VodEpisode>()
        for (i in urlParts.indices) {
            val srcName = fromParts.getOrNull(i)?.ifBlank { "线路 ${i + 1}" } ?: "线路 ${i + 1}"
            val epTokens = urlParts[i].split("#")
            for ((idx, tok) in epTokens.withIndex()) {
                val trimmed = tok.trim()
                if (trimmed.isEmpty()) continue
                val parts = trimmed.split("$", limit = 2)
                val epName = if (parts.size == 2) parts[0].ifBlank { "第 ${idx + 1} 集" } else "第 ${idx + 1} 集"
                val epUrl = if (parts.size == 2) parts[1] else parts[0]
                if (epUrl.isNotBlank()) episodes.add(VodEpisode(srcName, epName, epUrl))
            }
        }
        return VodDetail(
            id = item.optString("vod_id", vodId),
            name = item.optString("vod_name"),
            picUrl = item.optString("vod_pic"),
            remarks = item.optString("vod_remarks"),
            year = item.optString("vod_year"),
            area = item.optString("vod_area"),
            typeName = item.optString("type_name"),
            actor = item.optString("vod_actor"),
            summary = item.optString("vod_content").replace(Regex("<[^>]*>"), "").trim(),
            episodes = episodes
        )
    }

    private fun decodeHtmlEntities(raw: String): String {
        if (!raw.contains("&")) return raw
        return runCatching {
            Html.fromHtml(raw, Html.FROM_HTML_MODE_LEGACY).toString().trim()
        }.getOrDefault(raw)
    }

    private fun JSONObject?.toStringMap(): Map<String, String> {
        if (this == null) return emptyMap()
        val map = mutableMapOf<String, String>()
        val ks = keys()
        while (ks.hasNext()) {
            val k = ks.next()
            map[k] = optString(k)
        }
        return map
    }

    companion object {
        private val httpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .writeTimeout(20, TimeUnit.SECONDS)
            .followRedirects(true)
            .build()

        @SuppressLint("SetJavaScriptEnabled")
        suspend fun create(
            context: Context,
            scriptSource: String,
            ext: String = "",
            tmdbApiKey: String = ""
        ): JsSpiderEngine {
            val appCtx = context.applicationContext
            val pending = ConcurrentHashMap<String, CompletableDeferred<String>>()

            val webView = withContext(Dispatchers.Main) {
                WebView(appCtx).apply {
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    addJavascriptInterface(NativeBridge(pending), "__bentvBridge")
                }
            }

            // 加载空白承载页
            val pageReady = CompletableDeferred<Unit>()
            withContext(Dispatchers.Main) {
                webView.webViewClient = object : android.webkit.WebViewClient() {
                    override fun onPageFinished(view: WebView?, url: String?) {
                        if (!pageReady.isCompleted) pageReady.complete(Unit)
                    }
                }
                webView.loadDataWithBaseURL(
                    "https://bentv.local/",
                    "<!doctype html><html><head><meta charset='utf-8'></head><body></body></html>",
                    "text/html",
                    "utf-8",
                    null
                )
            }
            withTimeout(10_000L) { pageReady.await() }

            val needsWidget = scriptSource.contains("WidgetMetadata") ||
                scriptSource.contains("Widget.http") ||
                scriptSource.contains("Widget.html") ||
                scriptSource.contains("Widget.tmdb")

            val widgetCompatJs = if (needsWidget) {
                withContext(Dispatchers.IO) {
                    runCatching {
                        appCtx.assets.open("WidgetCompat.js").bufferedReader().use { it.readText() }
                    }.getOrDefault("")
                }
            } else ""

            val localProxyBase = withContext(Dispatchers.IO) {
                runCatching { LocalDecodeProxy.ensureBaseUrl() }.getOrDefault("")
            }

            val bootstrap = buildString {
                appendLine("globalThis.req = function(url, options) {")
                appendLine("  var raw = __bentvBridge.reqSync(String(url), JSON.stringify(options || {}));")
                appendLine("  return JSON.parse(raw);")
                appendLine("};")
                appendLine("globalThis.__tmdbApiKey = ${JSONObject.quote(tmdbApiKey)};")
                appendLine("globalThis.__localProxyBase = ${JSONObject.quote(localProxyBase)};")
                if (widgetCompatJs.isNotBlank()) {
                    appendLine(widgetCompatJs)
                }
            }

            // 注入桥接层 + 兼容层
            evalSyncScript(webView, pending, bootstrap)
            // 执行用户 Spider 脚本
            evalSyncScript(webView, pending, scriptSource)

            val isWidget = scriptSource.contains("WidgetMetadata")
            var metadata = JSONObject()
            if (isWidget) {
                val metaRaw = runCatching {
                    evalReturnScript(webView, pending, "globalThis.__widgetMetadataJSON ? globalThis.__widgetMetadataJSON() : '{}'")
                }.getOrDefault("{}")
                metadata = runCatching { JSONObject(metaRaw) }.getOrDefault(JSONObject())
            } else {
                // 尝试调用 __JS_SPIDER__.init(ext)
                runCatching {
                    val initJs = """
                        if (globalThis.__JS_SPIDER__ && typeof globalThis.__JS_SPIDER__.init === 'function') {
                          globalThis.__JS_SPIDER__.init(${JSONObject.quote(ext.ifBlank { "{}" })});
                        }
                    """.trimIndent()
                    evalSyncScript(webView, pending, initJs)
                }
            }

            return JsSpiderEngine(appCtx, webView, pending, isWidget, metadata)
        }

        private suspend fun evalSyncScript(
            webView: WebView,
            pending: ConcurrentHashMap<String, CompletableDeferred<String>>,
            code: String
        ) {
            val cbId = UUID.randomUUID().toString()
            val deferred = CompletableDeferred<String>()
            pending[cbId] = deferred
            // 用 Function 间接执行并捕获脚本语法/运行错误（或直接内联包裹）
            val wrapped = """
                (function() {
                  try {
                    (0, eval)(${JSONObject.quote(code)});
                    __bentvBridge.onCallback(${JSONObject.quote(cbId)}, true, "ok");
                  } catch (e) {
                    __bentvBridge.onCallback(${JSONObject.quote(cbId)}, false, String((e && e.message) || e));
                  }
                })();
            """.trimIndent()
            withContext(Dispatchers.Main) {
                webView.evaluateJavascript(wrapped, null)
            }
            try {
                withTimeout(20_000L) { deferred.await() }
            } finally {
                pending.remove(cbId)
            }
        }

        private suspend fun evalReturnScript(
            webView: WebView,
            pending: ConcurrentHashMap<String, CompletableDeferred<String>>,
            expr: String
        ): String {
            val cbId = UUID.randomUUID().toString()
            val deferred = CompletableDeferred<String>()
            pending[cbId] = deferred
            val wrapped = """
                (function() {
                  try {
                    var __r = ($expr);
                    var __out = (typeof __r === "string") ? __r : JSON.stringify(__r == null ? null : __r);
                    __bentvBridge.onCallback(${JSONObject.quote(cbId)}, true, __out);
                  } catch (e) {
                    __bentvBridge.onCallback(${JSONObject.quote(cbId)}, false, String((e && e.message) || e));
                  }
                })();
            """.trimIndent()
            withContext(Dispatchers.Main) {
                webView.evaluateJavascript(wrapped, null)
            }
            return try {
                withTimeout(15_000L) { deferred.await() }
            } finally {
                pending.remove(cbId)
            }
        }

        private class NativeBridge(
            private val pending: ConcurrentHashMap<String, CompletableDeferred<String>>
        ) {
            @JavascriptInterface
            fun reqSync(url: String, optionsJson: String): String {
                val res = JSONObject()
                try {
                    val opts = runCatching { JSONObject(optionsJson) }.getOrNull()
                    val method = opts?.optString("method", "GET")?.uppercase()?.ifBlank { "GET" } ?: "GET"
                    val builder = Request.Builder().url(url)
                    val hObj = opts?.optJSONObject("headers")
                    if (hObj != null) {
                        val ks = hObj.keys()
                        while (ks.hasNext()) {
                            val k = ks.next()
                            val v = hObj.optString(k)
                            if (v.isNotEmpty()) builder.header(k, v)
                        }
                    }
                    if (method != "GET" && method != "HEAD") {
                        val bodyBase64 = opts?.optString("bodyBase64", "").orEmpty()
                        val ct = hObj?.keys()?.asSequence()
                            ?.firstOrNull { it.equals("Content-Type", ignoreCase = true) }
                            ?.let { hObj.optString(it) }
                            ?.ifBlank { null }
                            ?: "application/json; charset=utf-8"
                        val reqBody = if (bodyBase64.isNotBlank()) {
                            val rawBytes = android.util.Base64.decode(bodyBase64, android.util.Base64.DEFAULT)
                            rawBytes.toRequestBody(ct.toMediaTypeOrNull())
                        } else {
                            val bodyAny = opts?.opt("body") ?: opts?.opt("data")
                            val bodyStr = when (bodyAny) {
                                null, JSONObject.NULL -> ""
                                is String -> bodyAny
                                else -> bodyAny.toString()
                            }
                            bodyStr.toRequestBody(ct.toMediaTypeOrNull())
                        }
                        builder.method(method, reqBody)
                    } else {
                        builder.method(method, null)
                    }
                    httpClient.newCall(builder.build()).execute().use { resp ->
                        val rawBytes = resp.body?.bytes() ?: ByteArray(0)
                        res.put("statusCode", resp.code)
                        res.put("content", String(rawBytes, Charsets.UTF_8))
                        res.put(
                            "contentBase64",
                            android.util.Base64.encodeToString(rawBytes, android.util.Base64.NO_WRAP)
                        )
                        val respHeaders = JSONObject()
                        for (name in resp.headers.names()) {
                            respHeaders.put(name, resp.header(name).orEmpty())
                        }
                        res.put("headers", respHeaders)
                    }
                } catch (e: Exception) {
                    res.put("statusCode", 0)
                    res.put("content", "")
                    res.put("contentBase64", "")
                    res.put("headers", JSONObject())
                    res.put("error", e.message ?: "req failed")
                }
                return res.toString()
            }

            @JavascriptInterface
            fun onCallback(cbId: String, ok: Boolean, payload: String) {
                val deferred = pending.remove(cbId) ?: return
                if (ok) {
                    deferred.complete(payload)
                } else {
                    deferred.completeExceptionally(IllegalStateException(payload))
                }
            }
        }
    }
}
