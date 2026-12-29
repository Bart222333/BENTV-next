package local.bart222.bentv.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Credentials
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.util.concurrent.TimeUnit

/**
 * 标准 WebDAV 跨端同步客户端（兼容威联通 QNAP NAS、坚果云、Nextcloud 等）。
 * 传入目录 URL 时自动拼接 `bentv_sync.json`；传入完整 `.json` URL 时直接使用。
 */
object WebDavSyncManager {

    private val client = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .writeTimeout(20, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    fun normalizeTargetUrl(baseUrl: String): String {
        val trimmed = baseUrl.trim().trimEnd('/')
        if (trimmed.isEmpty()) error("请先填写 WebDAV 地址")
        val withScheme = if (trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true)
        ) trimmed else "https://$trimmed"
        return when {
            withScheme.endsWith(".json", ignoreCase = true) -> withScheme
            withScheme.endsWith("/bentv", ignoreCase = true) -> "$withScheme/bentv_sync.json"
            else -> "$withScheme/BENTV/bentv_sync.json"
        }
    }

    private fun Request.Builder.applyAuth(user: String, pass: String): Request.Builder {
        if (user.isNotBlank()) {
            header("Authorization", Credentials.basic(user.trim(), pass))
        }
        return this
    }

    suspend fun testConnection(baseUrl: String, user: String, pass: String): Result<String> =
        withContext(Dispatchers.IO) {
            runCatching {
                val target = normalizeTargetUrl(baseUrl)
                val parent = target.substringBeforeLast('/') + "/"
                val req = Request.Builder()
                    .url(parent)
                    .method("PROPFIND", null)
                    .header("Depth", "0")
                    .applyAuth(user, pass)
                    .build()
                client.newCall(req).execute().use { resp ->
                    when {
                        resp.code in 200..299 || resp.code == 207 -> "连接成功（WebDAV 目录可访问）"
                        resp.code == 401 || resp.code == 403 -> error("认证失败 (HTTP ${resp.code})，请检查用户名或应用密码")
                        resp.code == 404 -> {
                            val trimmedParent = parent.trimEnd('/')
                            val rootDir = trimmedParent.substringBeforeLast('/') + "/"
                            if (rootDir.startsWith("http", ignoreCase = true) && rootDir != parent && rootDir.count { it == '/' } >= 3) {
                                val rootReq = Request.Builder()
                                    .url(rootDir)
                                    .method("PROPFIND", null)
                                    .header("Depth", "0")
                                    .applyAuth(user, pass)
                                    .build()
                                val rootOk = runCatching {
                                    client.newCall(rootReq).execute().use { r -> r.code in 200..299 || r.code == 207 }
                                }.getOrDefault(false)
                                if (rootOk) {
                                    return@use "连接成功（根目录可访问，首次上传将自动创建 /BENTV 目录）"
                                }
                            }
                            error("远程目录不存在 (HTTP 404)，请先在 NAS/网盘创建对应文件夹")
                        }
                        else -> {
                            // 部分简化 WebDAV 不支持 PROPFIND，降级用 OPTIONS 验证
                            val optReq = Request.Builder().url(parent).method("OPTIONS", null).applyAuth(user, pass).build()
                            client.newCall(optReq).execute().use { optResp ->
                                if (optResp.isSuccessful) "连接成功 (HTTP ${optResp.code})"
                                else error("连接失败 (HTTP ${resp.code})")
                            }
                        }
                    }
                }
            }
        }

    suspend fun uploadJson(baseUrl: String, user: String, pass: String, json: String): Result<String> =
        withContext(Dispatchers.IO) {
            runCatching {
                val target = normalizeTargetUrl(baseUrl)
                val parent = target.substringBeforeLast('/') + "/"
                val mkcolReq = Request.Builder()
                    .url(parent)
                    .method("MKCOL", ByteArray(0).toRequestBody(null))
                    .applyAuth(user, pass)
                    .build()
                runCatching { client.newCall(mkcolReq).execute().use { } }
                val body = json.toRequestBody("application/json; charset=utf-8".toMediaType())
                val req = Request.Builder()
                    .url(target)
                    .put(body)
                    .applyAuth(user, pass)
                    .build()
                client.newCall(req).execute().use { resp ->
                    if (resp.isSuccessful || resp.code == 201 || resp.code == 204) {
                        "已上传同步至 WebDAV"
                    } else if (resp.code == 401 || resp.code == 403) {
                        error("认证失败 (HTTP ${resp.code})，请检查账号密码")
                    } else {
                        error("WebDAV 上传失败 (HTTP ${resp.code})")
                    }
                }
            }
        }

    suspend fun downloadJson(baseUrl: String, user: String, pass: String): Result<String> =
        withContext(Dispatchers.IO) {
            runCatching {
                val target = normalizeTargetUrl(baseUrl)
                val req = Request.Builder()
                    .url(target)
                    .get()
                    .applyAuth(user, pass)
                    .build()
                client.newCall(req).execute().use { resp ->
                    when {
                        resp.isSuccessful -> resp.body?.string().orEmpty()
                        resp.code == 404 -> error("远端尚无 bentv_sync.json，请先在一台设备上点击上传")
                        resp.code == 401 || resp.code == 403 -> error("认证失败 (HTTP ${resp.code})，请检查账号密码")
                        else -> error("WebDAV 拉取失败 (HTTP ${resp.code})")
                    }
                }
            }
        }
}
