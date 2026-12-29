package local.bart222.bentv.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * TVBox / maccms HTTP API 客户端：
 * - 解析 TVBox JSON 配置（sites 列表）
 * - 支持直接添加单个 maccms HTTP 接口作为站源
 * - 拉取分类、分页列表、搜索与影片详情（解析 vod_play_from / vod_play_url）
 */
object TvBoxClient {

    private val client = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(18, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    suspend fun fetchText(
        url: String,
        headers: Map<String, String> = emptyMap()
    ): String = withContext(Dispatchers.IO) {
        val builder = Request.Builder().url(url)
        if (headers.keys.none { it.equals("User-Agent", ignoreCase = true) }) {
            builder.header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36")
        }
        headers.forEach { (k, v) ->
            if (k.isNotBlank() && v.isNotBlank()) builder.header(k, v)
        }
        client.newCall(builder.build()).execute().use { resp ->
            if (!resp.isSuccessful) {
                error("请求失败（HTTP ${resp.code}）")
            }
            resp.body?.string().orEmpty()
        }
    }

    /**
     * 导入 TVBox 配置 URL 或单个 maccms API 地址
     */
    suspend fun importConfig(title: String, rawUrl: String): TvBoxConfig {
        val normalized = normalizeUrl(rawUrl)
        val body = fetchText(normalized).trim()
        val json = runCatching { JSONObject(body) }.getOrNull()

        // 情形 1：标准 TVBox JSON 配置（含 sites 数组）
        val sitesArray = json?.optJSONArray("sites")
        if (sitesArray != null && sitesArray.length() > 0) {
            val parsedSites = mutableListOf<TvBoxSite>()
            for (i in 0 until sitesArray.length()) {
                val obj = sitesArray.optJSONObject(i) ?: continue
                val type = obj.optInt("type", 1)
                val api = obj.optString("api").trim()
                val name = obj.optString("name").ifBlank { obj.optString("key") }.trim()
                val key = obj.optString("key").ifBlank { name }.trim()
                // 首版点播优先支持 HTTP API 站源（type=1/2 或 http(s):// 接口）
                if ((type == 1 || type == 2) && api.startsWith("http", ignoreCase = true)) {
                    parsedSites.add(
                        TvBoxSite(
                            key = key.ifBlank { "site_$i" },
                            name = name.ifBlank { api },
                            type = type,
                            api = api
                        )
                    )
                }
            }
            if (parsedSites.isEmpty()) {
                error("该配置中没有可用的 HTTP(type=1/2) 点播站源")
            }
            return TvBoxConfig(
                title = title.ifBlank { normalized.toHttpUrlOrNull()?.host ?: "TVBox 站源" },
                sourceUrl = normalized,
                sites = parsedSites
            )
        }

        // 情形 2：直接粘贴了单个 maccms JSON 接口
        if (json != null && (json.has("list") || json.has("class"))) {
            val siteName = title.ifBlank { normalized.toHttpUrlOrNull()?.host ?: "点播站源" }
            return TvBoxConfig(
                title = siteName,
                sourceUrl = normalized,
                sites = listOf(
                    TvBoxSite(
                        key = siteName,
                        name = siteName,
                        type = 1,
                        api = normalized
                    )
                )
            )
        }

        error("未能识别为有效的 TVBox JSON 配置或 maccms 点播接口")
    }

    suspend fun fetchList(
        api: String,
        page: Int = 1,
        tid: String? = null,
        keyword: String? = null
    ): VodListResult {
        val base = api.toHttpUrlOrNull() ?: error("无效的站源地址：$api")
        val urlBuilder = base.newBuilder()
            .setQueryParameter("ac", "videolist")
            .setQueryParameter("pg", page.toString())
        if (!keyword.isNullOrBlank()) {
            urlBuilder.setQueryParameter("wd", keyword.trim())
        } else if (!tid.isNullOrBlank()) {
            urlBuilder.setQueryParameter("t", tid)
        }

        val text = fetchText(urlBuilder.build().toString())
        val root = JSONObject(text)

        val categories = parseCategories(root.optJSONArray("class"))
        val items = parseItems(root.optJSONArray("list"))

        // 部分 maccms 站点 ac=videolist 不返回 class，首屏补拉一次 ac=list 取分类
        val finalCategories = if (categories.isEmpty() && page == 1 && tid.isNullOrBlank() && keyword.isNullOrBlank()) {
            runCatching {
                val catUrl = base.newBuilder().setQueryParameter("ac", "list").build().toString()
                val catRoot = JSONObject(fetchText(catUrl))
                parseCategories(catRoot.optJSONArray("class"))
            }.getOrDefault(emptyList())
        } else {
            categories
        }

        return VodListResult(
            page = root.optInt("page", page),
            pageCount = root.optInt("pagecount", 1).coerceAtLeast(1),
            total = root.optInt("total", items.size),
            categories = finalCategories,
            list = items
        )
    }

    suspend fun fetchDetail(api: String, vodId: String): VodDetail {
        val base = api.toHttpUrlOrNull() ?: error("无效的站源地址：$api")
        val detailUrl = base.newBuilder()
            .setQueryParameter("ac", "detail")
            .setQueryParameter("ids", vodId)
            .build()
            .toString()

        val root = JSONObject(fetchText(detailUrl))
        val first = root.optJSONArray("list")?.optJSONObject(0)
            ?: error("未获取到影片详情")

        val playFrom = first.optString("vod_play_from")
            .split("$$$")
            .map { it.trim() }
        val playUrlGroups = first.optString("vod_play_url")
            .split("$$$")

        val episodes = mutableListOf<VodEpisode>()
        playUrlGroups.forEachIndexed { idx, groupRaw ->
            val sourceName = playFrom.getOrNull(idx).orEmpty().ifBlank { "线路 ${idx + 1}" }
            groupRaw.split("#").forEach { entry ->
                val trimmed = entry.trim()
                if (trimmed.isEmpty()) return@forEach
                val parts = trimmed.split("$", limit = 2)
                if (parts.size == 2 && parts[1].contains("://")) {
                    episodes.add(
                        VodEpisode(
                            sourceName = sourceName,
                            episodeName = parts[0].trim().ifBlank { "正片" },
                            url = parts[1].trim()
                        )
                    )
                } else if (trimmed.contains("://")) {
                    episodes.add(
                        VodEpisode(
                            sourceName = sourceName,
                            episodeName = "播放",
                            url = trimmed
                        )
                    )
                }
            }
        }

        return VodDetail(
            id = first.opt("vod_id")?.toString().orEmpty().ifBlank { vodId },
            name = first.optString("vod_name"),
            picUrl = first.optString("vod_pic"),
            remarks = first.optString("vod_remarks"),
            year = first.optString("vod_year"),
            area = first.optString("vod_area"),
            typeName = first.optString("type_name"),
            actor = first.optString("vod_actor"),
            summary = stripHtml(first.optString("vod_content").ifBlank { first.optString("vod_blurb") }),
            episodes = episodes
        )
    }

    private fun parseCategories(arr: JSONArray?): List<VodCategory> {
        if (arr == null) return emptyList()
        val list = mutableListOf<VodCategory>()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val id = obj.opt("type_id")?.toString().orEmpty().trim()
            val name = obj.optString("type_name").trim()
            if (id.isNotEmpty() && name.isNotEmpty()) {
                list.add(VodCategory(id = id, name = name))
            }
        }
        return list
    }

    private fun parseItems(arr: JSONArray?): List<VodItem> {
        if (arr == null) return emptyList()
        val list = mutableListOf<VodItem>()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val id = obj.opt("vod_id")?.toString().orEmpty().trim()
            val name = obj.optString("vod_name").trim()
            if (id.isNotEmpty() && name.isNotEmpty()) {
                list.add(
                    VodItem(
                        id = id,
                        name = name,
                        picUrl = obj.optString("vod_pic"),
                        remarks = obj.optString("vod_remarks"),
                        typeName = obj.optString("type_name"),
                        year = obj.optString("vod_year")
                    )
                )
            }
        }
        return list
    }

    private fun stripHtml(raw: String): String {
        return raw.replace(Regex("<[^>]+>"), " ")
            .replace("&nbsp;", " ")
            .replace(Regex("\\s+"), " ")
            .trim()
    }

    fun normalizeUrl(raw: String): String {
        val trimmed = raw.trim()
        return if (trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true)
        ) {
            trimmed
        } else {
            "https://$trimmed"
        }
    }
}
