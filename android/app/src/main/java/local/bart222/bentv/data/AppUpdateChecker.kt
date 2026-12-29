package local.bart222.bentv.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

data class UpdateCheckResult(
    val currentVersion: String,
    val latestVersion: String,
    val hasUpdate: Boolean,
    val releaseTitle: String = "",
    val releaseNotes: String = "",
    val releaseUrl: String = "",
    val apkDownloadUrl: String? = null
)

object AppUpdateChecker {

    private const val GITHUB_HOST = "github.com"
    private const val GITHUB_API_HOST = "api.github.com"

    private val client = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    /**
     * 解析 GitHub 仓库标识（支持完整仓库链接或 owner/repo 简写）。
     */
    fun parseGitHubOwnerRepo(rawUrl: String): Pair<String, String>? {
        val trimmed = rawUrl.trim().removeSuffix("/").removeSuffix(".git")
        if (trimmed.isEmpty()) return null
        val cleaned = trimmed
            .removePrefix("https://")
            .removePrefix("http://")
            .removePrefix("www.")
        val prefix = "$GITHUB_HOST/"
        val path = when {
            cleaned.startsWith(prefix, ignoreCase = true) ->
                cleaned.substringAfter(prefix, "")
            !cleaned.contains(".") && cleaned.contains("/") -> cleaned
            else -> return null
        }
        val parts = path.split("/").filter { it.isNotBlank() }
        if (parts.size < 2) return null
        return parts[0] to parts[1]
    }

    fun normalizeRepoUrl(rawUrl: String): String {
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) return ""
        val parsed = parseGitHubOwnerRepo(trimmed)
        if (parsed != null) {
            return "https://$GITHUB_HOST/${parsed.first}/${parsed.second}"
        }
        return if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) {
            trimmed
        } else {
            "https://$trimmed"
        }
    }

    suspend fun checkGitHubRelease(repoUrl: String, currentVersion: String): Result<UpdateCheckResult> =
        withContext(Dispatchers.IO) {
            runCatching {
                val (owner, repo) = parseGitHubOwnerRepo(repoUrl)
                    ?: error("请先配置有效的 GitHub 仓库地址（例如 owner/repo）")

                val releaseEndpoint = "https://$GITHUB_API_HOST/repos/$owner/$repo/releases/latest"
                val releaseReq = Request.Builder()
                    .url(releaseEndpoint)
                    .header("Accept", "application/vnd.github+json")
                    .header("User-Agent", "BENTV-Android/$currentVersion")
                    .build()

                client.newCall(releaseReq).execute().use { resp ->
                    if (resp.isSuccessful) {
                        val obj = JSONObject(resp.body?.string().orEmpty())
                        val tag = obj.optString("tag_name").trim()
                        if (tag.isBlank()) error("Release 缺少版本号")
                        val title = obj.optString("name").ifBlank { tag }
                        val notes = obj.optString("body").trim()
                        val htmlUrl = obj.optString("html_url").ifBlank { "https://$GITHUB_HOST/$owner/$repo/releases" }
                        val apkUrl = findApkAssetUrl(obj.optJSONArray("assets"))
                        return@runCatching UpdateCheckResult(
                            currentVersion = currentVersion,
                            latestVersion = tag,
                            hasUpdate = isNewerVersion(tag, currentVersion),
                            releaseTitle = title,
                            releaseNotes = notes,
                            releaseUrl = htmlUrl,
                            apkDownloadUrl = apkUrl
                        )
                    }
                    if (resp.code != 404) {
                        error("检查更新失败（HTTP ${resp.code}）")
                    }
                }

                // 仓库尚未发布 Release 时，回退检查最新 Tag
                val tagsEndpoint = "https://$GITHUB_API_HOST/repos/$owner/$repo/tags?per_page=1"
                val tagsReq = Request.Builder()
                    .url(tagsEndpoint)
                    .header("Accept", "application/vnd.github+json")
                    .header("User-Agent", "BENTV-Android/$currentVersion")
                    .build()
                client.newCall(tagsReq).execute().use { resp ->
                    if (!resp.isSuccessful) error("仓库暂未发布版本（HTTP ${resp.code}）")
                    val arr = JSONArray(resp.body?.string().orEmpty())
                    val first = arr.optJSONObject(0) ?: error("仓库暂未发布任何 Release 或 Tag")
                    val tag = first.optString("name").trim()
                    UpdateCheckResult(
                        currentVersion = currentVersion,
                        latestVersion = tag,
                        hasUpdate = isNewerVersion(tag, currentVersion),
                        releaseTitle = tag,
                        releaseNotes = "检测到新标签 $tag，可前往仓库查看变更。",
                        releaseUrl = "https://$GITHUB_HOST/$owner/$repo/releases/tag/$tag",
                        apkDownloadUrl = null
                    )
                }
            }
        }

    private fun findApkAssetUrl(assets: JSONArray?): String? {
        if (assets == null) return null
        for (i in 0 until assets.length()) {
            val a = assets.optJSONObject(i) ?: continue
            val name = a.optString("name").lowercase()
            val url = a.optString("browser_download_url")
            if (name.endsWith(".apk") && url.isNotBlank()) return url
        }
        return null
    }

    fun isNewerVersion(remoteRaw: String, localRaw: String): Boolean {
        val remote = parseSemver(remoteRaw)
        val local = parseSemver(localRaw)
        if (remote.isEmpty() || local.isEmpty()) {
            return remoteRaw.trim().removePrefix("v") != localRaw.trim().removePrefix("v")
        }
        val len = maxOf(remote.size, local.size)
        for (i in 0 until len) {
            val r = remote.getOrElse(i) { 0 }
            val l = local.getOrElse(i) { 0 }
            if (r != l) return r > l
        }
        return false
    }

    private fun parseSemver(raw: String): List<Int> {
        val cleaned = raw.trim().removePrefix("v").removePrefix("V")
        val core = cleaned.substringBefore("-").substringBefore("+")
        return core.split(".").mapNotNull { it.toIntOrNull() }
    }
}
