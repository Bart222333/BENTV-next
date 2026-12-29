package local.bart222.bentv.data

import java.util.UUID

data class Subscription(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val url: String,
    val userAgent: String = "",
    val username: String = "",
    val password: String = "",
    val enabled: Boolean = true,
    val isSelected: Boolean = false,
    val updatedAt: Long = System.currentTimeMillis()
)

data class Channel(
    val id: String = UUID.randomUUID().toString(),
    val subscriptionId: String,
    val name: String,
    val groupTitle: String = "未分组",
    val logoUrl: String = "",
    val url: String,
    val headers: Map<String, String> = emptyMap(),
    val alternatives: List<String> = emptyList(),
    val isFavorite: Boolean = false,
    val lastPlayedAt: Long? = null
)

data class TvBoxSite(
    val id: String = UUID.randomUUID().toString(),
    val key: String,
    val name: String,
    val type: Int = 1,
    val api: String,
    val ext: String = "",
    val scriptContent: String = "",
    val enabled: Boolean = true
)

data class TvBoxConfig(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val sourceUrl: String,
    val enabled: Boolean = true,
    val sites: List<TvBoxSite> = emptyList()
)

data class WebSite(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val url: String,
    val enabled: Boolean = true
)

data class VodFavorite(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val picUrl: String = "",
    val remarks: String = "",
    val siteName: String = "",
    val siteApi: String,
    val vodId: String,
    val favoritedAt: Long = System.currentTimeMillis()
)

data class PlayRecord(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val url: String,
    val sourceLabel: String,
    val headers: Map<String, String> = emptyMap(),
    val alternatives: List<String> = emptyList(),
    val picUrl: String = "",
    val isLive: Boolean = false,
    val siteApi: String = "",
    val vodId: String = "",
    val playedAt: Long = System.currentTimeMillis()
)

data class AppSettings(
    val alternativeAutoSwitch: Boolean = true,
    val alternativeTimeoutSeconds: Int = 15,
    val mergeDuplicateChannels: Boolean = true,
    val channelSort: String = "name",
    val hideEmptyGroups: Boolean = false,
    val useExternalPlayer: Boolean = false,
    val defaultUserAgent: String = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36",
    val tmdbApiKey: String = "",
    val webDavUrl: String = "",
    val webDavUser: String = "",
    val webDavPass: String = "",
    val lastWebDavSyncAt: Long = 0L,
    val repoUrl: String = "https://github.com/Bart222333/BENTV-next"
)

data class StreamVariant(
    val name: String,
    val url: String,
    val headers: Map<String, String> = emptyMap()
)

data class PlayerRequest(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val url: String,
    val headers: Map<String, String> = emptyMap(),
    val alternatives: List<String> = emptyList(),
    val qualityStreams: List<StreamVariant> = emptyList(),
    val isLive: Boolean = false
)

// 点播运行时 DTO
data class VodFilterOption(
    val title: String,
    val value: String
)

data class VodFilterGroup(
    val name: String,
    val title: String,
    val defaultValue: String = "",
    val options: List<VodFilterOption> = emptyList()
)

data class VodCategory(
    val id: String,
    val name: String,
    val filters: List<VodFilterGroup> = emptyList()
)

data class VodItem(
    val id: String,
    val name: String,
    val picUrl: String = "",
    val remarks: String = "",
    val typeName: String = "",
    val year: String = ""
)

data class VodEpisode(
    val sourceName: String,
    val episodeName: String,
    val url: String
)

data class VodActor(
    val name: String,
    val path: String = "",
    val kind: String = ""
)

data class VodDetail(
    val id: String,
    val name: String,
    val picUrl: String = "",
    val remarks: String = "",
    val year: String = "",
    val area: String = "",
    val typeName: String = "",
    val actor: String = "",
    val actors: List<VodActor> = emptyList(),
    val summary: String = "",
    val episodes: List<VodEpisode> = emptyList()
)

data class VodListResult(
    val page: Int = 1,
    val pageCount: Int = 1,
    val total: Int = 0,
    val categories: List<VodCategory> = emptyList(),
    val list: List<VodItem> = emptyList()
)
