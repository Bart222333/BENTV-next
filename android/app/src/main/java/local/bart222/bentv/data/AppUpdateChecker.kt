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

    const val DEFAULT_REPO_URL = "https://github.com/Bart222333/BENTV-next"
    private const val MANIFEST_URL = "https://raw.githubusercontent.com/Bart222333/app-updates/main/versions.json"
    private const val GITHUB_HOST = "github.com"
    private const val GITHUB_API_HOST = "api.github.com"

    private val client = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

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
        val trimmed = rawUrl.trim().ifEmpty { DEFAULT_REPO_URL }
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

    suspend fun checkGitHubRelease(
        repoUrl: String,
        currentVersion: String,
        currentBuild: Long = 0L
    ): Result<UpdateCheckResult> = withContext(Dispatchers.IO) {
        runCatching {
            // 1. 优先查询统一公开更新清单（Bart222333/app-updates/versions.json），免鉴权直下
            val manifestReq = Request.Builder()
                .url(MANIFEST_URL)
                .header("Cache-Control", "no-cache")
                .header("User-Agent", "BENTV-next-Android/$currentVersion")
                .build()

            client.newCall(manifestReq).execute().use { resp ->
                if (!resp.isSuccessful) {
                    error("检查更新失败（HTTP ${resp.code}）")
                }
                val root = JSONObject(resp.body?.string().orEmpty())
                val entry = root.optJSONObject("apps")?.optJSONObject("BENTV-next")
                if (entry != null) {
                    val ver = entry.optString("version").trim()
                    if (ver.isNotBlank()) {
                        val remoteBuild = entry.optLong("build", 0L)
                        val notes = entry.optString("notes").trim()
                        val dlUrl = entry.optString("download_url")
                            .ifBlank { "https://github.com/Bart222333/app-updates/releases" }
                        val apkUrl = entry.optString("apk_url").takeIf { it.isNotBlank() }
                        val cmp = compareSemver(ver, currentVersion)
                        val newer = cmp > 0 || (cmp == 0 && remoteBuild > 0L && currentBuild > 0L && remoteBuild > currentBuild)
                        return@runCatching UpdateCheckResult(
                            currentVersion = currentVersion,
                            latestVersion = ver,
                            hasUpdate = newer,
                            releaseTitle = "v${ver.removePrefix("v")}",
                            releaseNotes = notes,
                            releaseUrl = dlUrl,
                            apkDownloadUrl = apkUrl
                        )
                    }
                }
            }

            // 2. 若用户填写了第三方公开 GitHub 仓库，兜底查询 GitHub Releases API
            val parsed = parseGitHubOwnerRepo(repoUrl)
            if (parsed == null || (parsed.first.equals("Bart222333", true) && parsed.second.equals("BENTV-next", true))) {
                error("暂未找到可用版本信息")
            }
            val (owner, repo) = parsed
            val releaseEndpoint = "https://$GITHUB_API_HOST/repos/$owner/$repo/releases/latest"
            val releaseReq = Request.Builder()
                .url(releaseEndpoint)
                .header("Accept", "application/vnd.github+json")
                .header("User-Agent", "BENTV-next-Android/$currentVersion")
                .build()

            client.newCall(releaseReq).execute().use { resp ->
                if (!resp.isSuccessful) error("检查更新失败（HTTP ${resp.code}）")
                val obj = JSONObject(resp.body?.string().orEmpty())
                val tag = obj.optString("tag_name").trim()
                if (tag.isBlank()) error("Release 缺少版本号")
                val title = obj.optString("name").ifBlank { tag }
                val notes = obj.optString("body").trim()
                val htmlUrl = obj.optString("html_url").ifBlank { "https://$GITHUB_HOST/$owner/$repo/releases" }
                val apkUrl = findApkAssetUrl(obj.optJSONArray("assets"))
                UpdateCheckResult(
                    currentVersion = currentVersion,
                    latestVersion = tag,
                    hasUpdate = isNewerVersion(tag, currentVersion),
                    releaseTitle = title,
                    releaseNotes = notes,
                    releaseUrl = htmlUrl,
                    apkDownloadUrl = apkUrl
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

    fun isNewerVersion(remoteRaw: String, localRaw: String): Boolean =
        compareSemver(remoteRaw, localRaw) > 0

    private fun compareSemver(remoteRaw: String, localRaw: String): Int {
        val remote = parseSemver(remoteRaw)
        val local = parseSemver(localRaw)
        if (remote.isEmpty() || local.isEmpty()) {
            return if (remoteRaw.trim().removePrefix("v") != localRaw.trim().removePrefix("v")) 1 else 0
        }
        val len = maxOf(remote.size, local.size)
        for (i in 0 until len) {
            val r = remote.getOrElse(i) { 0 }
            val l = local.getOrElse(i) { 0 }
            if (r != l) return if (r > l) 1 else -1
        }
        return 0
    }

    private fun parseSemver(raw: String): List<Int> {
        val cleaned = raw.trim().removePrefix("v").removePrefix("V")
        val core = cleaned.substringBefore("-").substringBefore("+")
        return core.split(".").mapNotNull { it.toIntOrNull() }
    }
}
