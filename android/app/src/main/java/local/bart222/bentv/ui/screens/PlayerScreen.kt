package local.bart222.bentv.ui.screens

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.net.Uri
import android.view.ViewGroup
import android.widget.Toast
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.ScreenRotation
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.ui.PlayerView
import java.util.Locale
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.delay
import local.bart222.bentv.data.AppSettings
import local.bart222.bentv.data.PlayerRequest
import local.bart222.bentv.ui.theme.BentvGlassSurface
import okhttp3.OkHttpClient

/**
 * 全屏影院播放器（Media3 ExoPlayer + OkHttp 自定义 UA/Referer 透传）：
 * - 支持 HLS / MP4 / 直播流
 * - 支持倍速（0.75x–2.0x）、横竖屏切换、备选源自动切换与手动切源
 */
@OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(
    request: PlayerRequest,
    settings: AppSettings,
    onClose: () -> Unit
) {
    val context = LocalContext.current
    val sources = remember(request.id) {
        (listOf(request.url) + request.alternatives).filter { it.isNotBlank() }.distinct()
    }
    val qualityStreams = remember(request.id) { request.qualityStreams }

    var activeIndex by remember(request.id) { mutableIntStateOf(0) }
    var activeVariantIndex by remember(request.id) { mutableIntStateOf(0) }
    var pendingSeekMs by remember(request.id) { mutableStateOf<Long?>(null) }
    var isBuffering by remember(request.id) { mutableStateOf(true) }
    var errorMessage by remember(request.id) { mutableStateOf<String?>(null) }
    var bannerText by remember(request.id) { mutableStateOf<String?>(null) }
    var playbackSpeed by remember(request.id) { mutableFloatStateOf(1.0f) }
    var showSpeedMenu by remember { mutableStateOf(false) }
    var showQualityMenu by remember { mutableStateOf(false) }
    var showSourceMenu by remember { mutableStateOf(false) }
    var isLandscape by remember { mutableStateOf(false) }
    var qualityOptions by remember(request.id) { mutableStateOf<List<VideoQualityOption>>(emptyList()) }
    var selectedQualityKey by remember(request.id) { mutableStateOf<String?>(null) }
    var actualResolution by remember(request.id) { mutableStateOf<String?>(null) }

    val activeVariant = qualityStreams.getOrNull(activeVariantIndex)
    val activeUrl = activeVariant?.url ?: sources.getOrElse(activeIndex) { request.url }
    val activeHeadersRef = remember(request.id) {
        AtomicReference(
            buildNormalizedHeaders(
                rawHeaders = activeVariant?.headers?.ifEmpty { request.headers } ?: request.headers,
                defaultUserAgent = settings.defaultUserAgent
            )
        )
    }

    val trackSelector = remember(request.id) {
        DefaultTrackSelector(context).apply {
            parameters = buildUponParameters()
                .setForceHighestSupportedBitrate(true)
                .setMaxVideoBitrate(Int.MAX_VALUE)
                .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
                .build()
        }
    }

    val exoPlayer = remember(request.id) {
        val initialHeaders = activeHeadersRef.get()
        val resolvedUa = initialHeaders.entries
            .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value

        // 通过 OkHttp 拦截器强制锁定每一跳请求（根 m3u8 → 302 重定向 → 子清单 → ts 切片）的自定义 UA/Referer，
        // 防止 ExoPlayer/OkHttp 默认 UA 覆盖导致 ottiptv 等 UA 白名单源回落到测试画面
        val okHttp = OkHttpClient.Builder()
            .followRedirects(true)
            .followSslRedirects(true)
            .addNetworkInterceptor { chain ->
                val builder = chain.request().newBuilder()
                activeHeadersRef.get().forEach { (k, v) ->
                    runCatching { builder.header(k, v) }
                }
                chain.proceed(builder.build())
            }
            .build()

        val httpDataSourceFactory = OkHttpDataSource.Factory(okHttp).apply {
            if (!resolvedUa.isNullOrBlank()) setUserAgent(resolvedUa)
            setDefaultRequestProperties(initialHeaders)
        }
        val dataSourceFactory = DefaultDataSource.Factory(context, httpDataSourceFactory)
        ExoPlayer.Builder(context)
            .setTrackSelector(trackSelector)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory))
            .build()
            .apply {
                playWhenReady = true
            }
    }

    // 加载或切换备选源 / 多画质流
    LaunchedEffect(activeUrl, activeVariantIndex) {
        activeHeadersRef.set(
            buildNormalizedHeaders(
                rawHeaders = activeVariant?.headers?.ifEmpty { request.headers } ?: request.headers,
                defaultUserAgent = settings.defaultUserAgent
            )
        )
        errorMessage = null
        isBuffering = true
        qualityOptions = emptyList()
        selectedQualityKey = null
        actualResolution = null
        trackSelector.parameters = trackSelector.buildUponParameters()
            .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
            .setForceHighestSupportedBitrate(true)
            .setMaxVideoBitrate(Int.MAX_VALUE)
            .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
            .build()
        exoPlayer.setMediaItem(MediaItem.fromUri(activeUrl))
        exoPlayer.prepare()
        val resumePos = pendingSeekMs
        if (resumePos != null && resumePos > 0L) {
            exoPlayer.seekTo(resumePos)
            pendingSeekMs = null
        }
        exoPlayer.playWhenReady = true
    }

    // 超时自动切换备选源
    LaunchedEffect(activeIndex, isBuffering, settings.alternativeAutoSwitch) {
        if (isBuffering && settings.alternativeAutoSwitch && activeIndex + 1 < sources.size) {
            delay(settings.alternativeTimeoutSeconds * 1000L)
            if (isBuffering && activeIndex + 1 < sources.size) {
                activeIndex += 1
                bannerText = "当前源缓冲超时，已切换至备选源 ${activeIndex + 1}/${sources.size}"
            }
        }
    }

    // 顶部切源提示自动消隐
    LaunchedEffect(bannerText) {
        if (bannerText != null) {
            delay(2800L)
            bannerText = null
        }
    }

    DisposableEffect(exoPlayer) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                isBuffering = playbackState == Player.STATE_BUFFERING
                if (playbackState == Player.STATE_READY) {
                    errorMessage = null
                }
            }

            override fun onTracksChanged(tracks: Tracks) {
                qualityOptions = extractVideoQualityOptions(tracks)
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (videoSize.height > 0) {
                    actualResolution = "${videoSize.height}p"
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                isBuffering = false
                if (settings.alternativeAutoSwitch && activeIndex + 1 < sources.size) {
                    activeIndex += 1
                    bannerText = "播放出错，已自动切换至备选源 ${activeIndex + 1}/${sources.size}"
                } else {
                    val detail = error.cause?.localizedMessage?.takeIf { it.isNotBlank() }
                    errorMessage = if (detail != null) {
                        "播放出错：${error.errorCodeName}\n$detail"
                    } else {
                        "播放出错：${error.errorCodeName}"
                    }
                }
            }
        }
        exoPlayer.addListener(listener)
        onDispose {
            exoPlayer.removeListener(listener)
            exoPlayer.release()
            (context as? Activity)?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
    ) {
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    player = exoPlayer
                    useController = true
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT
                    )
                }
            },
            update = { view ->
                if (view.player != exoPlayer) view.player = exoPlayer
            },
            modifier = Modifier.fillMaxSize()
        )

        // 顶部渐变 + 暗黑 Liquid Glass 悬浮胶囊控制栏
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(
                    Brush.verticalGradient(
                        listOf(Color.Black.copy(alpha = 0.62f), Color.Transparent)
                    )
                )
                .statusBarsPadding()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            BentvGlassSurface(
                shape = CircleShape,
                darkGlass = true,
                shadowElevation = 6.dp,
                onClick = onClose,
                modifier = Modifier.size(38.dp)
            ) {
                Box(modifier = Modifier.matchParentSize(), contentAlignment = Alignment.Center) {
                    Icon(
                        Icons.AutoMirrored.Filled.ArrowBack,
                        contentDescription = "返回",
                        tint = Color.White,
                        modifier = Modifier.size(20.dp)
                    )
                }
            }
            Text(
                text = request.title,
                color = Color.White,
                style = MaterialTheme.typography.titleMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f)
            )

            BentvGlassSurface(
                shape = CircleShape,
                darkGlass = true,
                shadowElevation = 8.dp
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    // 画质切换与当前分辨率显示（优先支持 Widget 多画质流，其次 ExoPlayer HLS 轨道）
                    Box {
                        val badgeText = if (qualityStreams.size > 1) {
                            activeVariant?.name?.ifBlank { null } ?: actualResolution ?: "画质"
                        } else {
                            actualResolution
                                ?: qualityOptions.firstOrNull()?.let { "${it.height}p" }
                                ?: "画质"
                        }
                        Surface(
                            onClick = { showQualityMenu = true },
                            shape = CircleShape,
                            color = Color.White.copy(alpha = 0.14f),
                            modifier = Modifier.padding(horizontal = 4.dp)
                        ) {
                            Text(
                                text = badgeText,
                                color = Color.White,
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                modifier = Modifier.padding(horizontal = 9.dp, vertical = 5.dp)
                            )
                        }
                        DropdownMenu(expanded = showQualityMenu, onDismissRequest = { showQualityMenu = false }) {
                            if (qualityStreams.size > 1) {
                                qualityStreams.forEachIndexed { idx, variant ->
                                    DropdownMenuItem(
                                        text = {
                                            Text(variant.name + if (idx == activeVariantIndex) " ✓" else "")
                                        },
                                        onClick = {
                                            if (idx != activeVariantIndex) {
                                                val pos = exoPlayer.currentPosition
                                                pendingSeekMs = if (pos > 1000L) pos else null
                                                activeVariantIndex = idx
                                                bannerText = "已切换至 ${variant.name}"
                                            }
                                            showQualityMenu = false
                                        }
                                    )
                                }
                            } else {
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            "最高画质（自动）" + if (selectedQualityKey == null) " ✓" else ""
                                        )
                                    },
                                    onClick = {
                                        selectedQualityKey = null
                                        trackSelector.parameters = trackSelector.buildUponParameters()
                                            .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
                                            .setForceHighestSupportedBitrate(true)
                                            .setMaxVideoBitrate(Int.MAX_VALUE)
                                            .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
                                            .build()
                                        bannerText = "已切换至最高画质（自动）"
                                        showQualityMenu = false
                                    }
                                )
                                if (qualityOptions.size <= 1) {
                                    val onlyLabel = actualResolution
                                        ?: qualityOptions.firstOrNull()?.label
                                        ?: "未知"
                                    DropdownMenuItem(
                                        text = { Text("当前流：$onlyLabel（仅此一档）") },
                                        enabled = false,
                                        onClick = { showQualityMenu = false }
                                    )
                                } else {
                                    qualityOptions.forEach { option ->
                                        DropdownMenuItem(
                                            text = {
                                                Text(option.label + if (selectedQualityKey == option.key) " ✓" else "")
                                            },
                                            onClick = {
                                                selectedQualityKey = option.key
                                                trackSelector.parameters = trackSelector.buildUponParameters()
                                                    .clearOverridesOfType(C.TRACK_TYPE_VIDEO)
                                                    .setForceHighestSupportedBitrate(false)
                                                    .setOverrideForType(
                                                        TrackSelectionOverride(
                                                            option.group.mediaTrackGroup,
                                                            listOf(option.trackIndex)
                                                        )
                                                    )
                                                    .build()
                                                bannerText = "已切换至 ${option.label}"
                                                showQualityMenu = false
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // 倍速菜单
                    Box {
                        IconButton(onClick = { showSpeedMenu = true }, modifier = Modifier.size(36.dp)) {
                            Icon(Icons.Default.Speed, contentDescription = "倍速", tint = Color.White, modifier = Modifier.size(20.dp))
                        }
                        DropdownMenu(expanded = showSpeedMenu, onDismissRequest = { showSpeedMenu = false }) {
                            listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f).forEach { speed ->
                                DropdownMenuItem(
                                    text = { Text("${speed}x" + if (speed == playbackSpeed) " ✓" else "") },
                                    onClick = {
                                        playbackSpeed = speed
                                        exoPlayer.playbackParameters = PlaybackParameters(speed)
                                        showSpeedMenu = false
                                    }
                                )
                            }
                        }
                    }

                    // 备选源切换菜单
                    if (sources.size > 1) {
                        Box {
                            IconButton(onClick = { showSourceMenu = true }, modifier = Modifier.size(36.dp)) {
                                Icon(Icons.Default.SwapHoriz, contentDescription = "切换源", tint = Color.White, modifier = Modifier.size(20.dp))
                            }
                            DropdownMenu(expanded = showSourceMenu, onDismissRequest = { showSourceMenu = false }) {
                                sources.forEachIndexed { index, _ ->
                                    val label = if (index == 0) "主源" else "备选源 ${index + 1}"
                                    DropdownMenuItem(
                                        text = { Text(label + if (index == activeIndex) " ✓" else "") },
                                        onClick = {
                                            activeIndex = index
                                            bannerText = "已切换至 $label"
                                            showSourceMenu = false
                                        }
                                    )
                                }
                            }
                        }
                    }

                    // 调用外部播放器（MX Player / VLC / mpv / Nova 等）
                    IconButton(
                        onClick = {
                            exoPlayer.pause()
                            val launched = launchExternalPlayer(
                                context = context,
                                title = request.title,
                                url = activeUrl,
                                headers = request.headers,
                                defaultUserAgent = settings.defaultUserAgent
                            )
                            if (!launched) {
                                Toast.makeText(context, "未找到可用的外部视频播放器", Toast.LENGTH_SHORT).show()
                            }
                        },
                        modifier = Modifier.size(36.dp)
                    ) {
                        Icon(Icons.AutoMirrored.Filled.OpenInNew, contentDescription = "用外部播放器打开", tint = Color.White, modifier = Modifier.size(19.dp))
                    }

                    // 横竖屏切换
                    IconButton(
                        onClick = {
                            isLandscape = !isLandscape
                            (context as? Activity)?.requestedOrientation = if (isLandscape) {
                                ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                            } else {
                                ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                            }
                        },
                        modifier = Modifier.size(36.dp)
                    ) {
                        Icon(Icons.Default.ScreenRotation, contentDescription = "旋转屏幕", tint = Color.White, modifier = Modifier.size(19.dp))
                    }
                }
            }
        }

        // 切源 / 切画质 Liquid Glass 轻提示
        bannerText?.let { msg ->
            BentvGlassSurface(
                shape = CircleShape,
                darkGlass = true,
                shadowElevation = 10.dp,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(top = 60.dp)
            ) {
                Text(
                    text = msg,
                    color = Color.White,
                    style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                )
            }
        }

        // 缓冲指示器
        if (isBuffering && errorMessage == null) {
            CircularProgressIndicator(
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.align(Alignment.Center)
            )
        }

        // 错误浮层（暗黑 Liquid Glass 卡片，支持一键切备选源或重试）
        errorMessage?.let { err ->
            BentvGlassSurface(
                shape = RoundedCornerShape(20.dp),
                darkGlass = true,
                shadowElevation = 12.dp,
                modifier = Modifier
                    .align(Alignment.Center)
                    .padding(24.dp)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Text(text = err, color = Color.White, style = MaterialTheme.typography.bodyMedium)
                    if (activeIndex + 1 < sources.size) {
                        TextButton(onClick = { activeIndex += 1 }) {
                            Text("切备选源")
                        }
                    }
                    TextButton(onClick = {
                        val launched = launchExternalPlayer(
                            context = context,
                            title = request.title,
                            url = activeUrl,
                            headers = request.headers,
                            defaultUserAgent = settings.defaultUserAgent
                        )
                        if (!launched) {
                            Toast.makeText(context, "未找到可用的外部视频播放器", Toast.LENGTH_SHORT).show()
                        }
                    }) {
                        Text("外部播放")
                    }
                    TextButton(onClick = {
                        errorMessage = null
                        exoPlayer.prepare()
                        exoPlayer.playWhenReady = true
                    }) {
                        Text("重试")
                    }
                }
            }
        }
    }
}

/**
 * 拉起系统外部视频播放器（兼容 MX Player / VLC / mpv-android / Nova / Kodi 等）
 * 自动透传标题与自定义 User-Agent / Referer / Cookie / Authorization 请求头。
 */
fun launchExternalPlayer(
    context: Context,
    title: String,
    url: String,
    headers: Map<String, String> = emptyMap(),
    defaultUserAgent: String = ""
): Boolean {
    val effectiveHeaders = LinkedHashMap<String, String>()
    headers.forEach { (k, v) ->
        val trimmed = v.trim()
        if (trimmed.isNotEmpty()) {
            val normalizedKey = when (k.trim().lowercase()) {
                "user-agent", "http-user-agent" -> "User-Agent"
                "referer", "referrer", "http-referrer", "http-referer" -> "Referer"
                "cookie", "http-cookie" -> "Cookie"
                "authorization" -> "Authorization"
                else -> k.trim()
            }
            effectiveHeaders[normalizedKey] = trimmed
        }
    }
    if (effectiveHeaders.keys.none { it.equals("User-Agent", ignoreCase = true) } && defaultUserAgent.isNotBlank()) {
        effectiveHeaders["User-Agent"] = defaultUserAgent.trim()
    }

    val headerArray = effectiveHeaders.flatMap { (k, v) -> listOf(k, v) }.toTypedArray()
    val ua = effectiveHeaders.entries.firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value

    val lowerPath = Uri.parse(url).path?.lowercase().orEmpty()
    val mimeType = when {
        lowerPath.endsWith(".m3u8") -> "application/x-mpegURL"
        lowerPath.endsWith(".mp4") || lowerPath.endsWith(".m4v") -> "video/mp4"
        lowerPath.endsWith(".mkv") -> "video/x-matroska"
        lowerPath.endsWith(".webm") -> "video/webm"
        else -> "video/*"
    }

    val intent = Intent(Intent.ACTION_VIEW).apply {
        setDataAndType(Uri.parse(url), mimeType)
        putExtra("title", title)
        putExtra("secure_uri", true)
        if (headerArray.isNotEmpty()) {
            putExtra("headers", headerArray)
            putExtra("http_headers", headerArray)
        }
        if (!ua.isNullOrBlank()) {
            putExtra("user_agent", ua)
        }
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    return runCatching {
        val chooser = Intent.createChooser(intent, "选择外部播放器").apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(chooser)
        true
    }.getOrDefault(false)
}

private fun buildNormalizedHeaders(
    rawHeaders: Map<String, String>,
    defaultUserAgent: String
): Map<String, String> {
    val effectiveHeaders = LinkedHashMap<String, String>()
    rawHeaders.forEach { (k, v) ->
        val trimmed = v.trim()
        if (trimmed.isNotEmpty()) {
            val normalizedKey = when (k.trim().lowercase()) {
                "user-agent", "http-user-agent" -> "User-Agent"
                "referer", "referrer", "http-referrer", "http-referer" -> "Referer"
                "cookie", "http-cookie" -> "Cookie"
                "authorization" -> "Authorization"
                else -> k.trim()
            }
            effectiveHeaders[normalizedKey] = trimmed
        }
    }
    if (effectiveHeaders.keys.none { it.equals("User-Agent", ignoreCase = true) } && defaultUserAgent.isNotBlank()) {
        effectiveHeaders["User-Agent"] = defaultUserAgent.trim()
    }
    return effectiveHeaders
}

private data class VideoQualityOption(
    val key: String,
    val label: String,
    val height: Int,
    val width: Int,
    val bitrate: Int,
    val group: Tracks.Group,
    val trackIndex: Int
)

private fun extractVideoQualityOptions(tracks: Tracks): List<VideoQualityOption> {
    val raw = mutableListOf<VideoQualityOption>()
    for (group in tracks.groups) {
        if (group.type != C.TRACK_TYPE_VIDEO || !group.isSupported) continue
        for (i in 0 until group.length) {
            if (!group.isTrackSupported(i)) continue
            val format = group.getTrackFormat(i)
            val height = format.height.takeIf { it > 0 } ?: continue
            val width = format.width.takeIf { it > 0 } ?: 0
            val bitrate = format.bitrate.takeIf { it > 0 } ?: 0
            val key = "${height}x${width}@$bitrate"
            raw.add(
                VideoQualityOption(
                    key = key,
                    label = "${height}p",
                    height = height,
                    width = width,
                    bitrate = bitrate,
                    group = group,
                    trackIndex = i
                )
            )
        }
    }
    val deduped = raw
        .sortedWith(compareByDescending<VideoQualityOption> { it.height }.thenByDescending { it.bitrate })
        .distinctBy { it.key }

    val heightCounts = deduped.groupingBy { it.height }.eachCount()
    return deduped.map { opt ->
        val label = if ((heightCounts[opt.height] ?: 0) > 1 && opt.bitrate > 0) {
            val mbps = String.format(Locale.US, "%.1f", opt.bitrate / 1_000_000f)
            "${opt.height}p · ${mbps}M"
        } else {
            "${opt.height}p"
        }
        opt.copy(label = label)
    }
}
