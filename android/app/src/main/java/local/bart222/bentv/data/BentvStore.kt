package local.bart222.bentv.data

import android.content.Context
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

data class BentvState(
    val subscriptions: List<Subscription> = emptyList(),
    val channels: List<Channel> = emptyList(),
    val tvBoxConfigs: List<TvBoxConfig> = emptyList(),
    val webSites: List<WebSite> = emptyList(),
    val vodFavorites: List<VodFavorite> = emptyList(),
    val playRecords: List<PlayRecord> = emptyList(),
    val settings: AppSettings = AppSettings()
)

class BentvStore(private val context: Context) {

    private val storageFile = File(context.filesDir, "bentv_store_v1.json")
    private val tempStorageFile = File(context.filesDir, "bentv_store_v1.json.tmp")
    private val backupStorageFile = File(context.filesDir, "bentv_store_v1.json.bak")
    private val ioScope = kotlinx.coroutines.CoroutineScope(
        kotlinx.coroutines.SupervisorJob() + Dispatchers.IO
    )
    private val saveMutex = kotlinx.coroutines.sync.Mutex()
    @Volatile
    private var saveJob: kotlinx.coroutines.Job? = null
    private val _state = MutableStateFlow(loadFromDisk())
    val state: StateFlow<BentvState> = _state.asStateFlow()

    private fun updateAndSave(transform: (BentvState) -> BentvState) {
        _state.update(transform)
        scheduleSave()
    }

    private fun scheduleSave() {
        saveJob?.cancel()
        saveJob = ioScope.launch {
            kotlinx.coroutines.delay(280L)
            val snapshot = _state.value
            saveMutex.lock()
            try {
                saveToDiskAtomic(snapshot)
            } finally {
                saveMutex.unlock()
            }
        }
    }

    // MARK: - 直播订阅

    suspend fun addSubscription(
        title: String,
        rawUrl: String,
        userAgent: String = "",
        username: String = "",
        password: String = ""
    ): Int {
        val url = TvBoxClient.normalizeUrl(rawUrl)
        val headers = buildSubHeaders(userAgent, username, password)
        val content = TvBoxClient.fetchText(url, headers)
        val subTitle = title.trim().ifBlank {
            url.substringAfterLast('/').substringBefore('?').ifBlank { "直播订阅" }
        }
        val sub = Subscription(
            title = subTitle,
            url = url,
            userAgent = userAgent.trim(),
            username = username.trim(),
            password = password,
            enabled = true,
            isSelected = _state.value.subscriptions.isEmpty()
        )
        val parsed = M3UParser.parse(
            content = content,
            subscriptionId = sub.id,
            mergeDuplicates = _state.value.settings.mergeDuplicateChannels
        )
        if (parsed.isEmpty()) error("未解析到任何有效频道")

        updateAndSave { current ->
            val subs = if (sub.isSelected) {
                current.subscriptions.map { it.copy(isSelected = false) } + sub
            } else {
                current.subscriptions + sub
            }
            current.copy(
                subscriptions = subs,
                channels = current.channels + parsed
            )
        }
        return parsed.size
    }

    fun addLocalSubscription(
        fileName: String,
        content: String,
        userAgent: String = ""
    ): Int {
        val cleanName = fileName.trim().ifBlank { "local.m3u" }
        val display = cleanName
            .removeSuffix(".m3u8").removeSuffix(".M3U8")
            .removeSuffix(".m3u").removeSuffix(".M3U")
            .removeSuffix(".txt").removeSuffix(".TXT")
            .ifBlank { "本地直播源" }
        val localUri = "local://$cleanName"
        val sub = Subscription(
            title = display,
            url = localUri,
            userAgent = userAgent.trim(),
            enabled = true,
            isSelected = _state.value.subscriptions.isEmpty()
        )
        val parsed = M3UParser.parse(
            content = content,
            subscriptionId = sub.id,
            mergeDuplicates = _state.value.settings.mergeDuplicateChannels
        )
        if (parsed.isEmpty()) error("未在本地文件中解析到任何有效频道")

        updateAndSave { current ->
            val existingIds = current.subscriptions.filter { it.url == localUri }.map { it.id }.toSet()
            val keptSubs = current.subscriptions.filterNot { it.id in existingIds }
            val keptChannels = current.channels.filterNot { it.subscriptionId in existingIds }
            val subs = if (sub.isSelected || keptSubs.none { it.isSelected }) {
                keptSubs.map { it.copy(isSelected = false) } + sub.copy(isSelected = true)
            } else {
                keptSubs + sub
            }
            current.copy(
                subscriptions = subs,
                channels = keptChannels + parsed
            )
        }
        return parsed.size
    }

    suspend fun refreshSubscription(subId: String): Int {
        val sub = _state.value.subscriptions.firstOrNull { it.id == subId }
            ?: error("订阅不存在")
        val headers = buildSubHeaders(sub.userAgent, sub.username, sub.password)
        val content = TvBoxClient.fetchText(sub.url, headers)
        val parsed = M3UParser.parse(
            content = content,
            subscriptionId = sub.id,
            mergeDuplicates = _state.value.settings.mergeDuplicateChannels
        )
        if (parsed.isEmpty()) error("刷新后未解析到有效频道")

        // 重拉按 URL 保留收藏与最近播放（对齐 macOS 版逻辑）
        val oldByUrl = _state.value.channels
            .filter { it.subscriptionId == subId }
            .associateBy { it.url }

        val merged = parsed.map { ch ->
            val prev = oldByUrl[ch.url]
            if (prev != null) {
                ch.copy(isFavorite = prev.isFavorite, lastPlayedAt = prev.lastPlayedAt)
            } else {
                ch
            }
        }

        updateAndSave { current ->
            current.copy(
                subscriptions = current.subscriptions.map {
                    if (it.id == subId) it.copy(updatedAt = System.currentTimeMillis()) else it
                },
                channels = current.channels.filterNot { it.subscriptionId == subId } + merged
            )
        }
        return merged.size
    }

    fun updateSubscription(
        subId: String,
        title: String,
        url: String,
        userAgent: String,
        username: String,
        password: String
    ) {
        updateAndSave { current ->
            current.copy(
                subscriptions = current.subscriptions.map { sub ->
                    if (sub.id == subId) {
                        sub.copy(
                            title = title.trim().ifBlank { sub.title },
                            url = TvBoxClient.normalizeUrl(url),
                            userAgent = userAgent.trim(),
                            username = username.trim(),
                            password = password
                        )
                    } else sub
                }
            )
        }
    }

    fun selectSubscription(subId: String) {
        updateAndSave { current ->
            current.copy(
                subscriptions = current.subscriptions.map {
                    it.copy(isSelected = it.id == subId)
                }
            )
        }
    }

    fun toggleSubscriptionEnabled(subId: String, enabled: Boolean) {
        updateAndSave { current ->
            current.copy(
                subscriptions = current.subscriptions.map {
                    if (it.id == subId) it.copy(enabled = enabled) else it
                }
            )
        }
    }

    fun deleteSubscription(subId: String) {
        updateAndSave { current ->
            val remainingSubs = current.subscriptions.filterNot { it.id == subId }
            val fixedSubs = if (remainingSubs.none { it.isSelected } && remainingSubs.isNotEmpty()) {
                remainingSubs.mapIndexed { idx, s -> s.copy(isSelected = idx == 0) }
            } else remainingSubs
            current.copy(
                subscriptions = fixedSubs,
                channels = current.channels.filterNot { it.subscriptionId == subId }
            )
        }
    }

    fun effectiveHeadersForChannel(channel: Channel): Map<String, String> {
        val sub = _state.value.subscriptions.firstOrNull { it.id == channel.subscriptionId }
        val result = LinkedHashMap<String, String>()
        fun putNormalized(rawKey: String, rawValue: String) {
            val v = rawValue.trim()
            if (v.isEmpty()) return
            val key = when (rawKey.trim().lowercase()) {
                "user-agent", "http-user-agent" -> "User-Agent"
                "referer", "referrer", "http-referrer", "http-referer" -> "Referer"
                "cookie", "http-cookie" -> "Cookie"
                "authorization" -> "Authorization"
                else -> rawKey.trim()
            }
            result.keys.filter { it.equals(key, ignoreCase = true) && it != key }.forEach { result.remove(it) }
            result[key] = v
        }
        // 优先级：全局默认 UA < 订阅级 UA/鉴权 < 频道级头（对齐 macOS 端 ottiptv UA 白名单逻辑）
        putNormalized("User-Agent", _state.value.settings.defaultUserAgent)
        if (sub != null) {
            buildSubHeaders(sub.userAgent, sub.username, sub.password).forEach { (k, v) -> putNormalized(k, v) }
        }
        channel.headers.forEach { (k, v) -> putNormalized(k, v) }
        return result
    }

    fun toggleChannelFavorite(channelId: String) {
        updateAndSave { current ->
            current.copy(
                channels = current.channels.map {
                    if (it.id == channelId) it.copy(isFavorite = !it.isFavorite) else it
                }
            )
        }
    }

    fun recordChannelPlayed(channel: Channel, overrideUrl: String? = null): PlayerRequest {
        val now = System.currentTimeMillis()
        val headers = effectiveHeadersForChannel(channel)
        val subTitle = _state.value.subscriptions.firstOrNull { it.id == channel.subscriptionId }?.title ?: "直播"
        val playUrl = overrideUrl ?: channel.url
        val alts = if (overrideUrl == null) {
            channel.alternatives
        } else {
            (listOf(channel.url) + channel.alternatives).filter { it != overrideUrl }
        }

        updateAndSave { current ->
            val updatedChannels = current.channels.map {
                if (it.id == channel.id) it.copy(lastPlayedAt = now) else it
            }
            val record = PlayRecord(
                title = channel.name,
                url = playUrl,
                sourceLabel = subTitle,
                headers = headers,
                alternatives = alts,
                picUrl = channel.logoUrl,
                isLive = true,
                playedAt = now
            )
            val deduped = current.playRecords.filterNot { it.url == playUrl && it.title == channel.name }
            current.copy(
                channels = updatedChannels,
                playRecords = (listOf(record) + deduped).take(120)
            )
        }

        return PlayerRequest(
            title = channel.name,
            url = playUrl,
            headers = headers,
            alternatives = alts,
            isLive = true
        )
    }

    // MARK: - 点播站源与收藏

    suspend fun addTvBoxConfig(title: String, rawUrl: String): Int {
        val normalized = TvBoxClient.normalizeUrl(rawUrl)
        val config = if (normalized.substringBefore('?').endsWith(".js", ignoreCase = true)) {
            val content = TvBoxClient.fetchText(normalized)
            val name = title.trim().ifBlank {
                normalized.substringAfterLast('/').substringBefore('?').removeSuffix(".js").ifBlank { "JS 站源" }
            }
            TvBoxConfig(
                title = name,
                sourceUrl = normalized,
                enabled = true,
                sites = listOf(
                    TvBoxSite(
                        key = name,
                        name = name,
                        type = 3,
                        api = normalized,
                        scriptContent = content,
                        enabled = true
                    )
                )
            )
        } else {
            TvBoxClient.importConfig(title, normalized)
        }
        updateAndSave { current ->
            current.copy(tvBoxConfigs = current.tvBoxConfigs + config)
        }
        return config.sites.size
    }

    fun addLocalTvBoxOrJsScript(fileName: String, content: String): Int {
        val cleanName = fileName.trim().ifBlank { "local_spider.js" }
        val isJs = cleanName.endsWith(".js", ignoreCase = true) ||
            content.contains("WidgetMetadata") ||
            content.contains("__JS_SPIDER__")
        val config = if (isJs) {
            val display = cleanName.removeSuffix(".js").removeSuffix(".JS").ifBlank { "本地 JS 站源" }
            val localUri = "local://$cleanName"
            TvBoxConfig(
                title = display,
                sourceUrl = localUri,
                enabled = true,
                sites = listOf(
                    TvBoxSite(
                        key = display,
                        name = display,
                        type = 3,
                        api = localUri,
                        scriptContent = content,
                        enabled = true
                    )
                )
            )
        } else {
            val root = JSONObject(content)
            val sitesArr = root.optJSONArray("sites") ?: error("JSON 中未找到 sites 字段")
            val parsedSites = mutableListOf<TvBoxSite>()
            for (i in 0 until sitesArr.length()) {
                val s = sitesArr.optJSONObject(i) ?: continue
                val type = s.optInt("type", 1)
                val api = s.optString("api").trim()
                if (api.isEmpty()) continue
                if (type == 1 || type == 2 || api.endsWith(".js", ignoreCase = true)) {
                    parsedSites.add(
                        TvBoxSite(
                            key = s.optString("key", "site_$i"),
                            name = s.optString("name", s.optString("key", "站点 $i")),
                            type = type,
                            api = api,
                            ext = s.optString("ext"),
                            enabled = true
                        )
                    )
                }
            }
            if (parsedSites.isEmpty()) error("未在 JSON 中找到可用的 HTTP 或 JS 站源")
            TvBoxConfig(
                title = cleanName.removeSuffix(".json").ifBlank { "本地配置" },
                sourceUrl = "local://$cleanName",
                enabled = true,
                sites = parsedSites
            )
        }
        updateAndSave { current ->
            val filtered = current.tvBoxConfigs.filterNot { it.sourceUrl == config.sourceUrl }
            current.copy(tvBoxConfigs = filtered + config)
        }
        return config.sites.size
    }

    fun toggleTvBoxConfigEnabled(configId: String, enabled: Boolean) {
        updateAndSave { current ->
            current.copy(
                tvBoxConfigs = current.tvBoxConfigs.map {
                    if (it.id == configId) it.copy(enabled = enabled) else it
                }
            )
        }
    }

    fun deleteTvBoxConfig(configId: String) {
        updateAndSave { current ->
            current.copy(tvBoxConfigs = current.tvBoxConfigs.filterNot { it.id == configId })
        }
    }

    fun toggleVodFavorite(
        title: String,
        picUrl: String,
        remarks: String,
        siteName: String,
        siteApi: String,
        vodId: String
    ) {
        updateAndSave { current ->
            val exists = current.vodFavorites.any { it.siteApi == siteApi && it.vodId == vodId }
            val next = if (exists) {
                current.vodFavorites.filterNot { it.siteApi == siteApi && it.vodId == vodId }
            } else {
                listOf(
                    VodFavorite(
                        title = title,
                        picUrl = picUrl,
                        remarks = remarks,
                        siteName = siteName,
                        siteApi = siteApi,
                        vodId = vodId
                    )
                ) + current.vodFavorites
            }
            current.copy(vodFavorites = next)
        }
    }

    fun recordVodOrWebPlayed(
        title: String,
        url: String,
        sourceLabel: String,
        headers: Map<String, String> = emptyMap(),
        qualityStreams: List<StreamVariant> = emptyList(),
        picUrl: String = "",
        siteApi: String = "",
        vodId: String = ""
    ): PlayerRequest {
        val record = PlayRecord(
            title = title,
            url = url,
            sourceLabel = sourceLabel,
            headers = headers,
            picUrl = picUrl,
            isLive = false,
            siteApi = siteApi,
            vodId = vodId,
            playedAt = System.currentTimeMillis()
        )
        updateAndSave { current ->
            val deduped = current.playRecords.filterNot { it.url == url && it.title == title }
            current.copy(playRecords = (listOf(record) + deduped).take(120))
        }
        return PlayerRequest(
            title = title,
            url = url,
            headers = headers,
            qualityStreams = qualityStreams,
            isLive = false
        )
    }

    // MARK: - 网站源

    fun addWebSite(name: String, rawUrl: String) {
        val url = TvBoxClient.normalizeUrl(rawUrl)
        val site = WebSite(name = name.trim().ifBlank { url }, url = url)
        updateAndSave { current ->
            current.copy(webSites = current.webSites + site)
        }
    }

    fun toggleWebSiteEnabled(id: String, enabled: Boolean) {
        updateAndSave { current ->
            current.copy(
                webSites = current.webSites.map { if (it.id == id) it.copy(enabled = enabled) else it }
            )
        }
    }

    fun deleteWebSite(id: String) {
        updateAndSave { current ->
            current.copy(webSites = current.webSites.filterNot { it.id == id })
        }
    }

    // MARK: - 最近播放与设置

    fun deletePlayRecord(recordId: String) {
        updateAndSave { current ->
            current.copy(playRecords = current.playRecords.filterNot { it.id == recordId })
        }
    }

    fun clearPlayRecords() {
        updateAndSave { current ->
            current.copy(
                playRecords = emptyList(),
                channels = current.channels.map { it.copy(lastPlayedAt = null) }
            )
        }
    }

    fun updateSettings(transform: (AppSettings) -> AppSettings) {
        updateAndSave { current ->
            current.copy(settings = transform(current.settings))
        }
    }

    // MARK: - WebDAV 跨端同步

    suspend fun testWebDavConnection(): Result<String> {
        val s = _state.value.settings
        return WebDavSyncManager.testConnection(s.webDavUrl, s.webDavUser, s.webDavPass)
    }

    suspend fun uploadToWebDav(): Result<String> {
        val s = _state.value.settings
        val json = exportSyncJson(_state.value)
        val res = WebDavSyncManager.uploadJson(s.webDavUrl, s.webDavUser, s.webDavPass, json)
        if (res.isSuccess) {
            updateSettings { it.copy(lastWebDavSyncAt = System.currentTimeMillis()) }
        }
        return res
    }

    suspend fun pullFromWebDav(overwrite: Boolean): Result<String> {
        val s = _state.value.settings
        val dl = WebDavSyncManager.downloadJson(s.webDavUrl, s.webDavUser, s.webDavPass)
        val raw = dl.getOrElse { return Result.failure(it) }
        return runCatching {
            val summary = applySyncJson(raw, overwrite)
            updateSettings { it.copy(lastWebDavSyncAt = System.currentTimeMillis()) }
            // 对仍无频道的远程 HTTP 订阅顺手拉取一次（本地或已带 m3uContent 的跳过）
            val subsNeedingRefresh = _state.value.subscriptions.filter { sub ->
                sub.enabled &&
                    !sub.url.startsWith("local://") &&
                    _state.value.channels.none { it.subscriptionId == sub.id }
            }
            var failedCount = 0
            subsNeedingRefresh.forEach { sub ->
                val r = runCatching { refreshSubscription(sub.id) }
                if (r.isFailure) failedCount += 1
            }
            if (failedCount > 0) {
                "$summary（$failedCount 个远程直播源自动拉取失败，可在直播页点刷新重试）"
            } else {
                summary
            }
        }
    }

    fun exportSyncJson(state: BentvState = _state.value): String {
        val root = JSONObject()
        root.put("schema", "bentv-sync-v1")
        root.put("exportedAt", System.currentTimeMillis())
        root.put("subscriptions", JSONArray().apply {
            state.subscriptions.forEach { s ->
                val subChannels = state.channels.filter { it.subscriptionId == s.id }
                val m3u = if (subChannels.isNotEmpty()) serializeChannelsToM3u(subChannels) else ""
                put(JSONObject().apply {
                    put("id", s.id)
                    put("title", s.title)
                    put("url", s.url)
                    put("userAgent", s.userAgent)
                    put("username", s.username)
                    put("password", s.password)
                    put("enabled", s.enabled)
                    if (m3u.isNotEmpty() && m3u.toByteArray().size <= 4 * 1024 * 1024) {
                        put("m3uContent", m3u)
                    }
                })
            }
        })
        root.put("tvBoxConfigs", JSONArray().apply {
            state.tvBoxConfigs.forEach { cfg ->
                put(JSONObject().apply {
                    put("id", cfg.id)
                    put("title", cfg.title)
                    put("sourceUrl", cfg.sourceUrl)
                    put("enabled", cfg.enabled)
                    put("sites", JSONArray().apply {
                        cfg.sites.forEach { site ->
                            put(JSONObject().apply {
                                put("id", site.id)
                                put("key", site.key)
                                put("name", site.name)
                                put("type", site.type)
                                put("api", site.api)
                                if (site.ext.isNotEmpty()) put("ext", site.ext)
                                if (site.scriptContent.isNotEmpty()) put("scriptContent", site.scriptContent)
                                put("enabled", site.enabled)
                            })
                        }
                    })
                })
            }
        })
        root.put("webSites", JSONArray().apply {
            state.webSites.forEach { w ->
                put(JSONObject().apply {
                    put("id", w.id)
                    put("name", w.name)
                    put("url", w.url)
                    put("enabled", w.enabled)
                })
            }
        })
        root.put("vodFavorites", JSONArray().apply {
            state.vodFavorites.forEach { f ->
                put(JSONObject().apply {
                    put("id", f.id)
                    put("title", f.title)
                    put("picUrl", f.picUrl)
                    put("remarks", f.remarks)
                    put("siteName", f.siteName)
                    put("siteApi", f.siteApi)
                    put("vodId", f.vodId)
                    put("favoritedAt", f.favoritedAt)
                })
            }
        })
        root.put("favoriteChannelUrls", JSONArray(state.channels.filter { it.isFavorite }.map { it.url }.distinct()))
        root.put("playRecords", JSONArray().apply {
            state.playRecords.take(80).forEach { r ->
                put(JSONObject().apply {
                    put("id", r.id)
                    put("title", r.title)
                    put("url", r.url)
                    put("sourceLabel", r.sourceLabel)
                    put("headers", JSONObject(r.headers))
                    put("alternatives", JSONArray(r.alternatives))
                    put("picUrl", r.picUrl)
                    put("isLive", r.isLive)
                    put("siteApi", r.siteApi)
                    put("vodId", r.vodId)
                    put("playedAt", r.playedAt)
                })
            }
        })
        root.put("settings", JSONObject().apply {
            put("alternativeAutoSwitch", state.settings.alternativeAutoSwitch)
            put("alternativeTimeoutSeconds", state.settings.alternativeTimeoutSeconds)
            put("mergeDuplicateChannels", state.settings.mergeDuplicateChannels)
            put("channelSort", state.settings.channelSort)
            put("hideEmptyGroups", state.settings.hideEmptyGroups)
            put("defaultUserAgent", state.settings.defaultUserAgent)
            if (state.settings.tmdbApiKey.isNotBlank()) put("tmdbApiKey", state.settings.tmdbApiKey)
        })
        return root.toString(2)
    }

    private fun applySyncJson(raw: String, overwrite: Boolean): String {
        val root = JSONObject(raw)
        val remoteSubEntries = root.optJSONArray("subscriptions").toObjectList { o ->
            val sub = Subscription(
                id = o.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                title = o.optString("title", "直播订阅"),
                url = o.optString("url"),
                userAgent = o.optString("userAgent"),
                username = o.optString("username"),
                password = o.optString("password"),
                enabled = o.optBoolean("enabled", true)
            )
            sub to o.optString("m3uContent")
        }.filter { it.first.url.isNotBlank() }
        val remoteSubs = remoteSubEntries.map { it.first }
        val remoteM3uByUrl = remoteSubEntries.associate { it.first.url to it.second }

        val remoteConfigs = root.optJSONArray("tvBoxConfigs").toObjectList { o ->
            TvBoxConfig(
                id = o.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                title = o.optString("title", "点播站源"),
                sourceUrl = o.optString("sourceUrl"),
                enabled = o.optBoolean("enabled", true),
                sites = o.optJSONArray("sites").toObjectList { s ->
                    TvBoxSite(
                        id = s.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                        key = s.optString("key"),
                        name = s.optString("name"),
                        type = s.optInt("type", 1),
                        api = s.optString("api"),
                        ext = s.optString("ext"),
                        scriptContent = s.optString("scriptContent"),
                        enabled = s.optBoolean("enabled", true)
                    )
                }
            )
        }.filter { it.sourceUrl.isNotBlank() || it.sites.isNotEmpty() }

        val remoteWebs = root.optJSONArray("webSites").toObjectList { o ->
            WebSite(
                id = o.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                name = o.optString("name"),
                url = o.optString("url"),
                enabled = o.optBoolean("enabled", true)
            )
        }.filter { it.url.isNotBlank() }

        val remoteVodFavs = root.optJSONArray("vodFavorites").toObjectList { o ->
            VodFavorite(
                id = o.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                title = o.optString("title"),
                picUrl = o.optString("picUrl"),
                remarks = o.optString("remarks"),
                siteName = o.optString("siteName"),
                siteApi = o.optString("siteApi"),
                vodId = o.optString("vodId"),
                favoritedAt = o.optLong("favoritedAt", System.currentTimeMillis())
            )
        }

        val remoteFavChUrls = root.optJSONArray("favoriteChannelUrls").toStringList().toSet()

        val remoteRecords = root.optJSONArray("playRecords").toObjectList { o ->
            PlayRecord(
                id = o.optString("id").ifBlank { java.util.UUID.randomUUID().toString() },
                title = o.optString("title"),
                url = o.optString("url"),
                sourceLabel = o.optString("sourceLabel"),
                headers = o.optJSONObject("headers").toStringMap(),
                alternatives = o.optJSONArray("alternatives").toStringList(),
                picUrl = o.optString("picUrl"),
                isLive = o.optBoolean("isLive", false),
                siteApi = o.optString("siteApi"),
                vodId = o.optString("vodId"),
                playedAt = o.optLong("playedAt", System.currentTimeMillis())
            )
        }

        val sObj = root.optJSONObject("settings")

        updateAndSave { current ->
            val remoteByUrl = remoteSubs.associateBy { it.url }
            val mergedSubs = if (overwrite) {
                remoteSubs.mapIndexed { idx, s -> s.copy(isSelected = idx == 0) }
            } else {
                // 合并模式也同步更新同名 URL 订阅的 UA/标题/鉴权，避免旧订阅缺 UA
                val updatedExisting = current.subscriptions.map { local ->
                    val remote = remoteByUrl[local.url]
                    if (remote != null) {
                        local.copy(
                            title = remote.title.ifBlank { local.title },
                            userAgent = remote.userAgent.ifBlank { local.userAgent },
                            username = remote.username.ifBlank { local.username },
                            password = remote.password.ifBlank { local.password },
                            enabled = remote.enabled
                        )
                    } else local
                }
                val existingUrls = updatedExisting.map { it.url }.toSet()
                val added = remoteSubs.filterNot { it.url in existingUrls }
                val all = updatedExisting + added
                if (all.none { it.isSelected } && all.isNotEmpty()) {
                    all.mapIndexed { idx, s -> s.copy(isSelected = idx == 0) }
                } else all
            }

            val validSubIds = mergedSubs.map { it.id }.toSet()
            val existingChannels = current.channels.filter { it.subscriptionId in validSubIds }
            val channelsBySubId = existingChannels.groupBy { it.subscriptionId }.toMutableMap()

            // 用同步下来的 m3uContent 立即填充频道（覆盖模式或当前无频道时）
            val mergeDup = current.settings.mergeDuplicateChannels
            mergedSubs.forEach { sub ->
                val m3u = remoteM3uByUrl[sub.url].orEmpty()
                if (m3u.isNotBlank() && (overwrite || channelsBySubId[sub.id].isNullOrEmpty())) {
                    val parsed = M3UParser.parse(content = m3u, subscriptionId = sub.id, mergeDuplicates = mergeDup)
                    if (parsed.isNotEmpty()) {
                        channelsBySubId[sub.id] = parsed
                    }
                }
            }

            val mergedChannels = channelsBySubId.values.flatten().map { ch ->
                if (ch.url in remoteFavChUrls) ch.copy(isFavorite = true) else ch
            }

            val mergedConfigs = if (overwrite) {
                remoteConfigs
            } else {
                val existingUrls = current.tvBoxConfigs.map { it.sourceUrl }.toSet()
                current.tvBoxConfigs + remoteConfigs.filterNot { it.sourceUrl in existingUrls }
            }

            val mergedWebs = if (overwrite) {
                remoteWebs
            } else {
                val existingUrls = current.webSites.map { it.url }.toSet()
                current.webSites + remoteWebs.filterNot { it.url in existingUrls }
            }

            val mergedVodFavs = if (overwrite) {
                remoteVodFavs
            } else {
                val existingKeys = current.vodFavorites.map { "${it.siteApi}|${it.vodId}" }.toSet()
                current.vodFavorites + remoteVodFavs.filterNot { "${it.siteApi}|${it.vodId}" in existingKeys }
            }

            val mergedRecords = if (overwrite) {
                remoteRecords.take(120)
            } else {
                val byKey = LinkedHashMap<String, PlayRecord>()
                (current.playRecords + remoteRecords)
                    .sortedByDescending { it.playedAt }
                    .forEach { rec -> byKey.putIfAbsent("${rec.url}|${rec.title}", rec) }
                byKey.values.take(120)
            }

            val mergedSettings = if (sObj != null) {
                current.settings.copy(
                    alternativeAutoSwitch = sObj.optBoolean("alternativeAutoSwitch", current.settings.alternativeAutoSwitch),
                    alternativeTimeoutSeconds = sObj.optInt("alternativeTimeoutSeconds", current.settings.alternativeTimeoutSeconds),
                    mergeDuplicateChannels = sObj.optBoolean("mergeDuplicateChannels", current.settings.mergeDuplicateChannels),
                    channelSort = sObj.optString("channelSort", current.settings.channelSort),
                    hideEmptyGroups = sObj.optBoolean("hideEmptyGroups", current.settings.hideEmptyGroups),
                    defaultUserAgent = sObj.optString("defaultUserAgent", current.settings.defaultUserAgent),
                    tmdbApiKey = sObj.optString("tmdbApiKey", current.settings.tmdbApiKey)
                )
            } else current.settings

            current.copy(
                subscriptions = mergedSubs,
                channels = mergedChannels,
                tvBoxConfigs = mergedConfigs,
                webSites = mergedWebs,
                vodFavorites = mergedVodFavs,
                playRecords = mergedRecords,
                settings = mergedSettings
            )
        }

        val modeText = if (overwrite) "已覆盖恢复" else "已合并同步"
        return "$modeText：${remoteSubs.size} 个直播源 · ${remoteConfigs.size} 个点播源 · ${remoteWebs.size} 个网站 · ${remoteVodFavs.size} 条收藏"
    }

    suspend fun cacheSizeBytes(): Long = withContext(Dispatchers.IO) {
        dirSize(context.cacheDir)
    }

    suspend fun clearCache(): Long = withContext(Dispatchers.IO) {
        context.cacheDir.listFiles()?.forEach { it.deleteRecursively() }
        dirSize(context.cacheDir)
    }

    private fun dirSize(dir: File): Long {
        if (!dir.exists()) return 0L
        return dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
    }

    private fun buildSubHeaders(ua: String, user: String, pass: String): Map<String, String> {
        val map = mutableMapOf<String, String>()
        if (ua.isNotBlank()) map["User-Agent"] = ua.trim()
        if (user.isNotBlank()) {
            val token = Base64.encodeToString("$user:$pass".toByteArray(), Base64.NO_WRAP)
            map["Authorization"] = "Basic $token"
        }
        return map
    }

    private fun serializeChannelsToM3u(channels: List<Channel>): String {
        val sb = StringBuilder("#EXTM3U\n")
        channels.forEach { ch ->
            val attrs = buildString {
                if (ch.logoUrl.isNotBlank()) append(" tvg-logo=\"").append(ch.logoUrl).append('"')
                if (ch.groupTitle.isNotBlank()) append(" group-title=\"").append(ch.groupTitle).append('"')
            }
            val urls = listOf(ch.url) + ch.alternatives
            urls.filter { it.isNotBlank() }.forEach { u ->
                sb.append("#EXTINF:-1").append(attrs).append(',').append(ch.name).append('\n')
                val ua = ch.headers.entries.firstOrNull { it.key.equals("User-Agent", true) }?.value
                if (!ua.isNullOrBlank()) sb.append("#EXTVLCOPT:http-user-agent=").append(ua).append('\n')
                val ref = ch.headers.entries.firstOrNull { it.key.equals("Referer", true) }?.value
                if (!ref.isNullOrBlank()) sb.append("#EXTVLCOPT:http-referrer=").append(ref).append('\n')
                sb.append(u).append('\n')
            }
        }
        return sb.toString()
    }

    // MARK: - 轻量 JSON 持久化

    private fun saveToDiskAtomic(state: BentvState) {
        runCatching {
            val root = JSONObject()
            root.put("subscriptions", JSONArray().apply {
                state.subscriptions.forEach { s ->
                    put(JSONObject().apply {
                        put("id", s.id)
                        put("title", s.title)
                        put("url", s.url)
                        put("userAgent", s.userAgent)
                        put("username", s.username)
                        put("password", s.password)
                        put("enabled", s.enabled)
                        put("isSelected", s.isSelected)
                        put("updatedAt", s.updatedAt)
                    })
                }
            })
            root.put("channels", JSONArray().apply {
                state.channels.forEach { c ->
                    put(JSONObject().apply {
                        put("id", c.id)
                        put("subscriptionId", c.subscriptionId)
                        put("name", c.name)
                        put("groupTitle", c.groupTitle)
                        put("logoUrl", c.logoUrl)
                        put("url", c.url)
                        put("headers", JSONObject(c.headers))
                        put("alternatives", JSONArray(c.alternatives))
                        put("isFavorite", c.isFavorite)
                        if (c.lastPlayedAt != null) put("lastPlayedAt", c.lastPlayedAt)
                    })
                }
            })
            root.put("tvBoxConfigs", JSONArray().apply {
                state.tvBoxConfigs.forEach { cfg ->
                    put(JSONObject().apply {
                        put("id", cfg.id)
                        put("title", cfg.title)
                        put("sourceUrl", cfg.sourceUrl)
                        put("enabled", cfg.enabled)
                        put("sites", JSONArray().apply {
                            cfg.sites.forEach { site ->
                                put(JSONObject().apply {
                                    put("id", site.id)
                                    put("key", site.key)
                                    put("name", site.name)
                                    put("type", site.type)
                                    put("api", site.api)
                                    if (site.ext.isNotEmpty()) put("ext", site.ext)
                                    if (site.scriptContent.isNotEmpty()) put("scriptContent", site.scriptContent)
                                    put("enabled", site.enabled)
                                })
                            }
                        })
                    })
                }
            })
            root.put("webSites", JSONArray().apply {
                state.webSites.forEach { w ->
                    put(JSONObject().apply {
                        put("id", w.id)
                        put("name", w.name)
                        put("url", w.url)
                        put("enabled", w.enabled)
                    })
                }
            })
            root.put("vodFavorites", JSONArray().apply {
                state.vodFavorites.forEach { f ->
                    put(JSONObject().apply {
                        put("id", f.id)
                        put("title", f.title)
                        put("picUrl", f.picUrl)
                        put("remarks", f.remarks)
                        put("siteName", f.siteName)
                        put("siteApi", f.siteApi)
                        put("vodId", f.vodId)
                        put("favoritedAt", f.favoritedAt)
                    })
                }
            })
            root.put("playRecords", JSONArray().apply {
                state.playRecords.forEach { r ->
                    put(JSONObject().apply {
                        put("id", r.id)
                        put("title", r.title)
                        put("url", r.url)
                        put("sourceLabel", r.sourceLabel)
                        put("headers", JSONObject(r.headers))
                        put("alternatives", JSONArray(r.alternatives))
                        put("picUrl", r.picUrl)
                        put("isLive", r.isLive)
                        put("siteApi", r.siteApi)
                        put("vodId", r.vodId)
                        put("playedAt", r.playedAt)
                    })
                }
            })
            root.put("settings", JSONObject().apply {
                put("alternativeAutoSwitch", state.settings.alternativeAutoSwitch)
                put("alternativeTimeoutSeconds", state.settings.alternativeTimeoutSeconds)
                put("mergeDuplicateChannels", state.settings.mergeDuplicateChannels)
                put("channelSort", state.settings.channelSort)
                put("hideEmptyGroups", state.settings.hideEmptyGroups)
                put("useExternalPlayer", state.settings.useExternalPlayer)
                put("defaultUserAgent", state.settings.defaultUserAgent)
                put("tmdbApiKey", state.settings.tmdbApiKey)
                put("webDavUrl", state.settings.webDavUrl)
                put("webDavUser", state.settings.webDavUser)
                put("webDavPass", state.settings.webDavPass)
                put("lastWebDavSyncAt", state.settings.lastWebDavSyncAt)
                put("repoUrl", state.settings.repoUrl)
            })
            val payloadBytes = root.toString().toByteArray(Charsets.UTF_8)
            java.io.FileOutputStream(tempStorageFile).use { fos ->
                fos.write(payloadBytes)
                fos.flush()
                runCatching { fos.fd.sync() }
            }
            if (storageFile.exists()) {
                runCatching { storageFile.copyTo(backupStorageFile, overwrite = true) }
            }
            if (!tempStorageFile.renameTo(storageFile)) {
                tempStorageFile.copyTo(storageFile, overwrite = true)
                tempStorageFile.delete()
            }
        }
    }

    private fun loadFromDisk(): BentvState {
        val candidates = listOf(storageFile, tempStorageFile, backupStorageFile).filter { it.exists() && it.length() > 2L }
        if (candidates.isEmpty()) return BentvState()
        for (candidate in candidates) {
            val parsed = parseStateFile(candidate)
            if (parsed != null) return parsed
        }
        return BentvState()
    }

    private fun parseStateFile(file: File): BentvState? {
        return runCatching {
            val root = JSONObject(file.readText())
            val subs = root.optJSONArray("subscriptions").toObjectList { o ->
                Subscription(
                    id = o.optString("id"),
                    title = o.optString("title"),
                    url = o.optString("url"),
                    userAgent = o.optString("userAgent"),
                    username = o.optString("username"),
                    password = o.optString("password"),
                    enabled = o.optBoolean("enabled", true),
                    isSelected = o.optBoolean("isSelected", false),
                    updatedAt = o.optLong("updatedAt", System.currentTimeMillis())
                )
            }
            val channels = root.optJSONArray("channels").toObjectList { o ->
                Channel(
                    id = o.optString("id"),
                    subscriptionId = o.optString("subscriptionId"),
                    name = o.optString("name"),
                    groupTitle = o.optString("groupTitle", "未分组"),
                    logoUrl = o.optString("logoUrl"),
                    url = o.optString("url"),
                    headers = o.optJSONObject("headers").toStringMap(),
                    alternatives = o.optJSONArray("alternatives").toStringList(),
                    isFavorite = o.optBoolean("isFavorite", false),
                    lastPlayedAt = if (o.has("lastPlayedAt")) o.optLong("lastPlayedAt") else null
                )
            }
            val configs = root.optJSONArray("tvBoxConfigs").toObjectList { o ->
                TvBoxConfig(
                    id = o.optString("id"),
                    title = o.optString("title"),
                    sourceUrl = o.optString("sourceUrl"),
                    enabled = o.optBoolean("enabled", true),
                    sites = o.optJSONArray("sites").toObjectList { s ->
                        TvBoxSite(
                            id = s.optString("id"),
                            key = s.optString("key"),
                            name = s.optString("name"),
                            type = s.optInt("type", 1),
                            api = s.optString("api"),
                            ext = s.optString("ext"),
                            scriptContent = s.optString("scriptContent"),
                            enabled = s.optBoolean("enabled", true)
                        )
                    }
                )
            }
            val webSites = root.optJSONArray("webSites").toObjectList { o ->
                WebSite(
                    id = o.optString("id"),
                    name = o.optString("name"),
                    url = o.optString("url"),
                    enabled = o.optBoolean("enabled", true)
                )
            }
            val vodFavorites = root.optJSONArray("vodFavorites").toObjectList { o ->
                VodFavorite(
                    id = o.optString("id"),
                    title = o.optString("title"),
                    picUrl = o.optString("picUrl"),
                    remarks = o.optString("remarks"),
                    siteName = o.optString("siteName"),
                    siteApi = o.optString("siteApi"),
                    vodId = o.optString("vodId"),
                    favoritedAt = o.optLong("favoritedAt", System.currentTimeMillis())
                )
            }
            val records = root.optJSONArray("playRecords").toObjectList { o ->
                PlayRecord(
                    id = o.optString("id"),
                    title = o.optString("title"),
                    url = o.optString("url"),
                    sourceLabel = o.optString("sourceLabel"),
                    headers = o.optJSONObject("headers").toStringMap(),
                    alternatives = o.optJSONArray("alternatives").toStringList(),
                    picUrl = o.optString("picUrl"),
                    isLive = o.optBoolean("isLive", false),
                    siteApi = o.optString("siteApi"),
                    vodId = o.optString("vodId"),
                    playedAt = o.optLong("playedAt", System.currentTimeMillis())
                )
            }
            val sObj = root.optJSONObject("settings")
            val settings = if (sObj != null) {
                AppSettings(
                    alternativeAutoSwitch = sObj.optBoolean("alternativeAutoSwitch", true),
                    alternativeTimeoutSeconds = sObj.optInt("alternativeTimeoutSeconds", 15),
                    mergeDuplicateChannels = sObj.optBoolean("mergeDuplicateChannels", true),
                    channelSort = sObj.optString("channelSort", "name"),
                    hideEmptyGroups = sObj.optBoolean("hideEmptyGroups", false),
                    useExternalPlayer = sObj.optBoolean("useExternalPlayer", false),
                    defaultUserAgent = sObj.optString(
                        "defaultUserAgent",
                        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36"
                    ),
                    tmdbApiKey = sObj.optString("tmdbApiKey", ""),
                    webDavUrl = sObj.optString("webDavUrl", ""),
                    webDavUser = sObj.optString("webDavUser", ""),
                    webDavPass = sObj.optString("webDavPass", ""),
                    lastWebDavSyncAt = sObj.optLong("lastWebDavSyncAt", 0L),
                    repoUrl = sObj.optString("repoUrl", AppUpdateChecker.DEFAULT_REPO_URL)
                        .ifBlank { AppUpdateChecker.DEFAULT_REPO_URL }
                )
            } else AppSettings()

            BentvState(
                subscriptions = subs,
                channels = channels,
                tvBoxConfigs = configs,
                webSites = webSites,
                vodFavorites = vodFavorites,
                playRecords = records,
                settings = settings
            )
        }.getOrNull()
    }

    private fun <T> JSONArray?.toObjectList(mapper: (JSONObject) -> T): List<T> {
        if (this == null) return emptyList()
        val list = mutableListOf<T>()
        for (i in 0 until length()) {
            optJSONObject(i)?.let { list.add(mapper(it)) }
        }
        return list
    }

    private fun JSONArray?.toStringList(): List<String> {
        if (this == null) return emptyList()
        val list = mutableListOf<String>()
        for (i in 0 until length()) {
            val s = optString(i)
            if (s.isNotEmpty()) list.add(s)
        }
        return list
    }

    private fun JSONObject?.toStringMap(): Map<String, String> {
        if (this == null) return emptyMap()
        val map = mutableMapOf<String, String>()
        val keys = keys()
        while (keys.hasNext()) {
            val k = keys.next()
            map[k] = optString(k)
        }
        return map
    }
}
