package local.bart222.bentv.data

/**
 * M3U / M3U8 / TXT 直播源解析器：
 * - 兼容 \r\n、\n 及 ottiptv 裸 \r 行尾
 * - 解析 tvg-logo / group-title / #EXTVLCOPT 请求头
 * - 支持「分组,#genre#」+「频道名,地址」TXT 格式
 * - 可选同名频道合并为备选源（alternatives）
 */
object M3UParser {

    data class RawChannel(
        val name: String,
        val url: String,
        val groupTitle: String,
        val logoUrl: String,
        val headers: Map<String, String>
    )

    private val attrRegex = Regex("""([a-zA-Z0-9_-]+)="([^"]*)"""")

    fun parse(
        content: String,
        subscriptionId: String,
        mergeDuplicates: Boolean = true
    ): List<Channel> {
        val normalized = content
            .replace("\r\n", "\n")
            .replace("\r", "\n")
        val lines = normalized.lines()

        val rawList = if (lines.any { it.trimStart().startsWith("#EXTINF", ignoreCase = true) }) {
            parseM3u(lines)
        } else {
            parseTxt(lines)
        }

        if (!mergeDuplicates) {
            return rawList.map {
                Channel(
                    subscriptionId = subscriptionId,
                    name = it.name,
                    groupTitle = it.groupTitle.ifBlank { "未分组" },
                    logoUrl = it.logoUrl,
                    url = it.url,
                    headers = it.headers
                )
            }
        }

        val merged = LinkedHashMap<String, Channel>()
        for (raw in rawList) {
            val key = "${raw.groupTitle.lowercase()}|${raw.name.lowercase()}"
            val existing = merged[key]
            if (existing == null) {
                merged[key] = Channel(
                    subscriptionId = subscriptionId,
                    name = raw.name,
                    groupTitle = raw.groupTitle.ifBlank { "未分组" },
                    logoUrl = raw.logoUrl,
                    url = raw.url,
                    headers = raw.headers
                )
            } else if (raw.url != existing.url && raw.url !in existing.alternatives) {
                merged[key] = existing.copy(
                    logoUrl = existing.logoUrl.ifBlank { raw.logoUrl },
                    alternatives = existing.alternatives + raw.url
                )
            }
        }
        return merged.values.toList()
    }

    private fun parseM3u(lines: List<String>): List<RawChannel> {
        val result = mutableListOf<RawChannel>()
        var pendingName = ""
        var pendingGroup = "未分组"
        var pendingLogo = ""
        val pendingHeaders = mutableMapOf<String, String>()

        for (rawLine in lines) {
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            when {
                line.startsWith("#EXTINF", ignoreCase = true) -> {
                    pendingHeaders.clear()
                    val commaIdx = line.lastIndexOf(',')
                    val meta = if (commaIdx >= 0) line.substring(0, commaIdx) else line
                    pendingName = if (commaIdx >= 0) line.substring(commaIdx + 1).trim() else "未命名频道"
                    val attrs = attrRegex.findAll(meta).associate {
                        it.groupValues[1].lowercase() to it.groupValues[2].trim()
                    }
                    pendingGroup = attrs["group-title"].orEmpty().ifBlank { "未分组" }
                    pendingLogo = attrs["tvg-logo"].orEmpty()
                }
                line.startsWith("#EXTVLCOPT:", ignoreCase = true) -> {
                    val opt = line.substringAfter("#EXTVLCOPT:").trim()
                    when {
                        opt.startsWith("http-user-agent=", ignoreCase = true) -> {
                            pendingHeaders["User-Agent"] = opt.substringAfter("=")
                        }
                        opt.startsWith("http-referrer=", ignoreCase = true) -> {
                            pendingHeaders["Referer"] = opt.substringAfter("=")
                        }
                    }
                }
                line.startsWith("#") -> continue
                else -> {
                    if (line.contains("://")) {
                        result.add(
                            RawChannel(
                                name = pendingName.ifBlank { line.substringAfterLast('/').ifBlank { "频道" } },
                                url = line,
                                groupTitle = pendingGroup,
                                logoUrl = pendingLogo,
                                headers = pendingHeaders.toMap()
                            )
                        )
                    }
                    pendingName = ""
                    pendingLogo = ""
                    pendingHeaders.clear()
                }
            }
        }
        return result
    }

    private fun parseTxt(lines: List<String>): List<RawChannel> {
        val result = mutableListOf<RawChannel>()
        var currentGroup = "未分组"
        for (rawLine in lines) {
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("#")) continue
            val comma = line.indexOf(',')
            if (comma <= 0) continue
            val left = line.substring(0, comma).trim()
            val right = line.substring(comma + 1).trim()
            if (right.equals("#genre#", ignoreCase = true)) {
                currentGroup = left.ifBlank { "未分组" }
            } else if (right.contains("://")) {
                result.add(
                    RawChannel(
                        name = left,
                        url = right,
                        groupTitle = currentGroup,
                        logoUrl = "",
                        headers = emptyMap()
                    )
                )
            }
        }
        return result
    }
}
