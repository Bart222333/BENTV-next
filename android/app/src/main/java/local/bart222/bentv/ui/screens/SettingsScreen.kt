package local.bart222.bentv.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.text.format.Formatter
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.CloudSync
import androidx.compose.material.icons.rounded.CloudUpload
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import local.bart222.bentv.data.AppUpdateChecker
import local.bart222.bentv.data.BentvState
import local.bart222.bentv.data.BentvStore
import local.bart222.bentv.data.Subscription
import local.bart222.bentv.data.UpdateCheckResult
import local.bart222.bentv.ui.theme.AccentAmber
import local.bart222.bentv.ui.theme.AccentBlue
import local.bart222.bentv.ui.theme.AccentCoral
import local.bart222.bentv.ui.theme.AccentIndigo
import local.bart222.bentv.ui.theme.AccentSage
import local.bart222.bentv.ui.theme.AccentSlate
import local.bart222.bentv.ui.theme.AccentTeal
import local.bart222.bentv.ui.theme.BentvCard
import local.bart222.bentv.ui.theme.BentvPageHeader
import local.bart222.bentv.ui.theme.CircleIconButton
import local.bart222.bentv.ui.theme.SoftPillChip
import local.bart222.bentv.ui.theme.TintedIconBadge
import local.bart222.bentv.ui.theme.bentvBottomBarInsetPadding
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private enum class SettingsSubPage(val title: String) {
    LiveSubs("直播订阅"),
    VodSources("点播站源"),
    WebSites("网站书签"),
    Playback("播放与频道"),
    Network("User-Agent 与网络"),
    Sync("WebDAV 跨端同步"),
    Storage("缓存与存储"),
    About("关于 BENTV")
}

@Composable
fun SettingsScreen(
    state: BentvState,
    store: BentvStore
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var subPage by remember { mutableStateOf<SettingsSubPage?>(null) }
    var cacheBytes by remember { mutableLongStateOf(0L) }
    var editingSub by remember { mutableStateOf<Subscription?>(null) }
    var noticeMessage by remember { mutableStateOf<String?>(null) }

    // 全局 UA & TMDB Key
    var defaultUa by remember(state.settings.defaultUserAgent) { mutableStateOf(state.settings.defaultUserAgent) }
    var tmdbKey by remember(state.settings.tmdbApiKey) { mutableStateOf(state.settings.tmdbApiKey) }

    // WebDAV 同步状态
    var davUrl by remember(state.settings.webDavUrl) { mutableStateOf(state.settings.webDavUrl) }
    var davUser by remember(state.settings.webDavUser) { mutableStateOf(state.settings.webDavUser) }
    var davPass by remember(state.settings.webDavPass) { mutableStateOf(state.settings.webDavPass) }
    var syncBusy by remember { mutableStateOf(false) }
    var syncStatus by remember { mutableStateOf<String?>(null) }
    var syncIsError by remember { mutableStateOf(false) }

    // 版本与检查更新
    val appVersionInfo = remember(context) { readAppVersionInfo(context) }
    var checkingUpdate by remember { mutableStateOf(false) }
    var updateResult by remember { mutableStateOf<UpdateCheckResult?>(null) }
    var showRepoDialog by remember { mutableStateOf(false) }

    fun persistDavConfig() {
        store.updateSettings {
            it.copy(
                webDavUrl = davUrl.trim(),
                webDavUser = davUser.trim(),
                webDavPass = davPass
            )
        }
    }

    LaunchedEffect(Unit) {
        cacheBytes = store.cacheSizeBytes()
    }

    BackHandler(enabled = subPage != null) {
        subPage = null
    }

    val fmt = remember { SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
    ) {
        AnimatedContent(
            targetState = subPage,
            transitionSpec = {
                if (targetState != null) {
                    (slideInHorizontally { it / 4 } + fadeIn()) togetherWith
                        (slideOutHorizontally { -it / 6 } + fadeOut())
                } else {
                    (slideInHorizontally { -it / 4 } + fadeIn()) togetherWith
                        (slideOutHorizontally { it / 6 } + fadeOut())
                }
            },
            label = "settings_subpage"
        ) { activeSubPage ->
            if (activeSubPage == null) {
                Column(modifier = Modifier.fillMaxSize()) {
                    BentvPageHeader(title = "设置")

                    LazyColumn(
                        contentPadding = PaddingValues(
                            start = 18.dp,
                            end = 18.dp,
                            top = 4.dp,
                            bottom = bentvBottomBarInsetPadding(extra = 12.dp)
                        ),
                        verticalArrangement = Arrangement.spacedBy(18.dp),
                        modifier = Modifier.fillMaxSize()
                    ) {
                        // 分组 1：内容源管理
                        item {
                            SettingsGroupSection("内容源管理") {
                                SettingsNavRow(
                                    icon = Icons.Rounded.LiveTv,
                                    tint = AccentSage,
                                    title = "直播订阅",
                                    subtitle = "${state.channels.size} 个频道 · 支持编辑 UA 与鉴权",
                                    badge = "${state.subscriptions.size} 个",
                                    onClick = { subPage = SettingsSubPage.LiveSubs }
                                )
                                SettingsRowDivider()
                                val totalSites = state.tvBoxConfigs.sumOf { it.sites.size }
                                SettingsNavRow(
                                    icon = Icons.Rounded.Movie,
                                    tint = AccentBlue,
                                    title = "点播站源",
                                    subtitle = "共 $totalSites 个站点（HTTP / JS Spider）",
                                    badge = "${state.tvBoxConfigs.size} 个",
                                    onClick = { subPage = SettingsSubPage.VodSources }
                                )
                                SettingsRowDivider()
                                SettingsNavRow(
                                    icon = Icons.Rounded.Public,
                                    tint = AccentTeal,
                                    title = "网站书签",
                                    subtitle = "聚合影视网页与内置媒体拦截",
                                    badge = "${state.webSites.size} 个",
                                    onClick = { subPage = SettingsSubPage.WebSites }
                                )
                            }
                        }

                        // 分组 2：播放与网络
                        item {
                            SettingsGroupSection("播放与网络") {
                                SettingsSwitchRow(
                                    icon = Icons.AutoMirrored.Rounded.OpenInNew,
                                    tint = AccentAmber,
                                    title = "默认调用外部播放器",
                                    subtitle = "唤起 MX Player / VLC / mpv 并透传 UA",
                                    checked = state.settings.useExternalPlayer,
                                    onCheckedChange = { checked ->
                                        store.updateSettings { it.copy(useExternalPlayer = checked) }
                                    }
                                )
                                SettingsRowDivider()
                                val sortLabel = if (state.settings.channelSort == "group") "按分组" else "按名称"
                                val autoLabel = if (state.settings.alternativeAutoSwitch) {
                                    "${state.settings.alternativeTimeoutSeconds}秒切源"
                                } else {
                                    "手动切源"
                                }
                                SettingsNavRow(
                                    icon = Icons.Rounded.Tune,
                                    tint = AccentIndigo,
                                    title = "播放与频道偏好",
                                    subtitle = "$sortLabel · $autoLabel",
                                    onClick = { subPage = SettingsSubPage.Playback }
                                )
                                SettingsRowDivider()
                                SettingsNavRow(
                                    icon = Icons.Rounded.Language,
                                    tint = AccentTeal,
                                    title = "User-Agent 与网络",
                                    subtitle = "全局默认 UA / TMDB API Key",
                                    badge = if (state.settings.tmdbApiKey.isNotBlank()) "已配 Key" else null,
                                    onClick = { subPage = SettingsSubPage.Network }
                                )
                            }
                        }

                        // 分组 3：数据与同步
                        item {
                            SettingsGroupSection("数据与同步") {
                                val syncSub = when {
                                    state.settings.lastWebDavSyncAt > 0L -> "上次同步 ${fmt.format(Date(state.settings.lastWebDavSyncAt))}"
                                    state.settings.webDavUrl.isNotBlank() -> "已配置 WebDAV 地址"
                                    else -> "与 Mac 端同步直播、点播与收藏"
                                }
                                SettingsNavRow(
                                    icon = Icons.Rounded.CloudSync,
                                    tint = AccentSage,
                                    title = "WebDAV 跨端同步",
                                    subtitle = syncSub,
                                    badge = if (state.settings.webDavUrl.isNotBlank()) "已配置" else "未配置",
                                    onClick = { subPage = SettingsSubPage.Sync }
                                )
                                SettingsRowDivider()
                                SettingsNavRow(
                                    icon = Icons.Rounded.Storage,
                                    tint = AccentCoral,
                                    title = "缓存与存储",
                                    subtitle = "海报与临时文件缓存",
                                    badge = Formatter.formatShortFileSize(context, cacheBytes),
                                    onClick = {
                                        scope.launch { cacheBytes = store.cacheSizeBytes() }
                                        subPage = SettingsSubPage.Storage
                                    }
                                )
                            }
                        }

                        // 分组 4：关于与更新
                        item {
                            BentvCard(cornerRadius = 26.dp) {
                                SettingsNavRow(
                                    icon = Icons.Rounded.Info,
                                    tint = AccentSlate,
                                    title = "关于与更新",
                                    subtitle = "检查更新 · 项目地址 · 版本信息",
                                    badge = "v${appVersionInfo.first}",
                                    onClick = { subPage = SettingsSubPage.About }
                                )
                            }
                        }
                    }
                }
            } else {
                // MARK: - 二级子页面
                Column(modifier = Modifier.fillMaxSize()) {
                    BentvPageHeader(
                        title = activeSubPage.title,
                        leading = {
                            CircleIconButton(
                                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                                contentDescription = "返回",
                                onClick = { subPage = null }
                            )
                        }
                    )

                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .verticalScroll(rememberScrollState())
                            .padding(
                                start = 18.dp,
                                end = 18.dp,
                                top = 4.dp,
                                bottom = bentvBottomBarInsetPadding(extra = 14.dp)
                            ),
                        verticalArrangement = Arrangement.spacedBy(16.dp)
                    ) {
                        when (activeSubPage) {
                            SettingsSubPage.LiveSubs -> {
                                if (state.subscriptions.isEmpty()) {
                                    BentvCard {
                                        Text(
                                            "暂无直播订阅，可在「直播」页右上角 + 添加远程或本地 m3u 文件。",
                                            fontSize = 13.5.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            modifier = Modifier.padding(20.dp)
                                        )
                                    }
                                } else {
                                    BentvCard {
                                        state.subscriptions.forEachIndexed { idx, sub ->
                                            val chCount = state.channels.count { it.subscriptionId == sub.id }
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .padding(horizontal = 16.dp, vertical = 12.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                                            ) {
                                                TintedIconBadge(
                                                    icon = Icons.Rounded.LiveTv,
                                                    tint = if (sub.enabled) AccentSage else AccentSlate,
                                                    size = 38.dp
                                                )
                                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                    Text(
                                                        "${sub.title}（$chCount）",
                                                        fontSize = 14.5.sp,
                                                        fontWeight = FontWeight.Medium,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                    val meta = buildString {
                                                        if (sub.userAgent.isNotBlank()) append("UA: ${sub.userAgent} · ")
                                                        append(sub.url)
                                                    }
                                                    Text(
                                                        meta,
                                                        fontSize = 12.sp,
                                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                }
                                                IconButton(
                                                    onClick = { editingSub = sub },
                                                    modifier = Modifier.size(34.dp)
                                                ) {
                                                    Icon(Icons.Rounded.Edit, contentDescription = "编辑订阅与 UA", modifier = Modifier.size(19.dp))
                                                }
                                                if (!sub.url.startsWith("local://")) {
                                                    IconButton(
                                                        onClick = {
                                                            scope.launch {
                                                                runCatching { store.refreshSubscription(sub.id) }
                                                                    .onSuccess { count -> noticeMessage = "已刷新 ${sub.title}：$count 个频道" }
                                                                    .onFailure { err -> noticeMessage = "刷新失败：${err.message}" }
                                                            }
                                                        },
                                                        modifier = Modifier.size(34.dp)
                                                    ) {
                                                        Icon(Icons.Rounded.Refresh, contentDescription = "刷新订阅", modifier = Modifier.size(19.dp))
                                                    }
                                                }
                                                Switch(
                                                    checked = sub.enabled,
                                                    onCheckedChange = { store.toggleSubscriptionEnabled(sub.id, it) }
                                                )
                                                IconButton(
                                                    onClick = { store.deleteSubscription(sub.id) },
                                                    modifier = Modifier.size(34.dp)
                                                ) {
                                                    Icon(
                                                        Icons.Rounded.DeleteOutline,
                                                        contentDescription = "删除订阅",
                                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                                        modifier = Modifier.size(19.dp)
                                                    )
                                                }
                                            }
                                            if (idx < state.subscriptions.lastIndex) SettingsRowDivider()
                                        }
                                    }
                                }
                            }

                            SettingsSubPage.VodSources -> {
                                if (state.tvBoxConfigs.isEmpty()) {
                                    BentvCard {
                                        Text(
                                            "暂无点播站源，可在「点播」页右上角 + 添加链接或导入本地 .js / .json 文件。",
                                            fontSize = 13.5.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            modifier = Modifier.padding(20.dp)
                                        )
                                    }
                                } else {
                                    BentvCard {
                                        state.tvBoxConfigs.forEachIndexed { idx, cfg ->
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .padding(horizontal = 16.dp, vertical = 12.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                                            ) {
                                                TintedIconBadge(
                                                    icon = Icons.Rounded.Movie,
                                                    tint = if (cfg.enabled) AccentBlue else AccentSlate,
                                                    size = 38.dp
                                                )
                                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                    Text(
                                                        "${cfg.title}（${cfg.sites.size} 站）",
                                                        fontSize = 14.5.sp,
                                                        fontWeight = FontWeight.Medium,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                    Text(
                                                        cfg.sourceUrl,
                                                        fontSize = 12.sp,
                                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                }
                                                Switch(
                                                    checked = cfg.enabled,
                                                    onCheckedChange = { store.toggleTvBoxConfigEnabled(cfg.id, it) }
                                                )
                                                IconButton(
                                                    onClick = { store.deleteTvBoxConfig(cfg.id) },
                                                    modifier = Modifier.size(34.dp)
                                                ) {
                                                    Icon(
                                                        Icons.Rounded.DeleteOutline,
                                                        contentDescription = "删除站源",
                                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                                        modifier = Modifier.size(19.dp)
                                                    )
                                                }
                                            }
                                            if (idx < state.tvBoxConfigs.lastIndex) SettingsRowDivider()
                                        }
                                    }
                                }
                            }

                            SettingsSubPage.WebSites -> {
                                if (state.webSites.isEmpty()) {
                                    BentvCard {
                                        Text(
                                            "暂无网站书签，可在「网站」页右上角 + 添加常用影视或工具网页。",
                                            fontSize = 13.5.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            modifier = Modifier.padding(20.dp)
                                        )
                                    }
                                } else {
                                    BentvCard {
                                        state.webSites.forEachIndexed { idx, site ->
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .padding(horizontal = 16.dp, vertical = 12.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                                            ) {
                                                TintedIconBadge(
                                                    icon = Icons.Rounded.Public,
                                                    tint = if (site.enabled) AccentTeal else AccentSlate,
                                                    size = 38.dp
                                                )
                                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                    Text(
                                                        site.name,
                                                        fontSize = 14.5.sp,
                                                        fontWeight = FontWeight.Medium,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                    Text(
                                                        site.url,
                                                        fontSize = 12.sp,
                                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                }
                                                Switch(
                                                    checked = site.enabled,
                                                    onCheckedChange = { store.toggleWebSiteEnabled(site.id, it) }
                                                )
                                                IconButton(
                                                    onClick = { store.deleteWebSite(site.id) },
                                                    modifier = Modifier.size(34.dp)
                                                ) {
                                                    Icon(
                                                        Icons.Rounded.DeleteOutline,
                                                        contentDescription = "删除网站",
                                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                                        modifier = Modifier.size(19.dp)
                                                    )
                                                }
                                            }
                                            if (idx < state.webSites.lastIndex) SettingsRowDivider()
                                        }
                                    }
                                }
                            }

                            SettingsSubPage.Playback -> {
                                SettingsGroupSection("频道显示") {
                                    Column(
                                        modifier = Modifier.padding(horizontal = 18.dp, vertical = 16.dp),
                                        verticalArrangement = Arrangement.spacedBy(10.dp)
                                    ) {
                                        Text("频道排序方式", fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                            SoftPillChip(
                                                label = "按名称",
                                                selected = state.settings.channelSort != "group",
                                                onClick = { store.updateSettings { it.copy(channelSort = "name") } }
                                            )
                                            SoftPillChip(
                                                label = "按分组",
                                                selected = state.settings.channelSort == "group",
                                                onClick = { store.updateSettings { it.copy(channelSort = "group") } }
                                            )
                                        }
                                    }
                                    SettingsRowDivider()
                                    SettingsSwitchRow(
                                        title = "隐藏空分组 / 未分组标签",
                                        subtitle = "直播页顶部胶囊栏隐藏“未分组”标签",
                                        checked = state.settings.hideEmptyGroups,
                                        onCheckedChange = { checked ->
                                            store.updateSettings { it.copy(hideEmptyGroups = checked) }
                                        }
                                    )
                                    SettingsRowDivider()
                                    SettingsSwitchRow(
                                        title = "同名频道合并备选源",
                                        subtitle = "导入或刷新 m3u 时自动合并同组同名频道",
                                        checked = state.settings.mergeDuplicateChannels,
                                        onCheckedChange = { checked ->
                                            store.updateSettings { it.copy(mergeDuplicateChannels = checked) }
                                        }
                                    )
                                }

                                SettingsGroupSection("备选源容灾") {
                                    SettingsSwitchRow(
                                        title = "播放失败自动切换备选源",
                                        subtitle = "报错或超时 ${state.settings.alternativeTimeoutSeconds} 秒自动切下一路",
                                        checked = state.settings.alternativeAutoSwitch,
                                        onCheckedChange = { checked ->
                                            store.updateSettings { it.copy(alternativeAutoSwitch = checked) }
                                        }
                                    )
                                    SettingsRowDivider()
                                    Column(
                                        modifier = Modifier.padding(horizontal = 18.dp, vertical = 16.dp),
                                        verticalArrangement = Arrangement.spacedBy(10.dp)
                                    ) {
                                        Text("切源超时阈值", fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            listOf(5, 10, 15, 30).forEach { sec ->
                                                SoftPillChip(
                                                    label = "${sec}秒",
                                                    selected = state.settings.alternativeTimeoutSeconds == sec,
                                                    onClick = { store.updateSettings { it.copy(alternativeTimeoutSeconds = sec) } }
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            SettingsSubPage.Network -> {
                                BentvCard {
                                    Column(
                                        modifier = Modifier.padding(18.dp),
                                        verticalArrangement = Arrangement.spacedBy(12.dp)
                                    ) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                                        ) {
                                            TintedIconBadge(Icons.Rounded.Language, AccentTeal)
                                            Text(
                                                "全局默认网络参数",
                                                fontSize = 15.5.sp,
                                                fontWeight = FontWeight.SemiBold
                                            )
                                        }
                                        Text(
                                            "当单个直播订阅未指定 User-Agent 时，将使用下方全局默认 UA。",
                                            fontSize = 12.5.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                        OutlinedTextField(
                                            value = defaultUa,
                                            onValueChange = { defaultUa = it },
                                            label = { Text("全局默认 User-Agent") },
                                            placeholder = { Text("如 okhttp/4.12.0 或自定义 UA") },
                                            singleLine = true,
                                            shape = RoundedCornerShape(16.dp),
                                            modifier = Modifier.fillMaxWidth()
                                        )
                                        SecretTextField(
                                            value = tmdbKey,
                                            onValueChange = { tmdbKey = it },
                                            label = "TMDB API Key (v3，部分 JS 站源需要)"
                                        )
                                        Button(
                                            onClick = {
                                                store.updateSettings {
                                                    it.copy(
                                                        defaultUserAgent = defaultUa.trim().ifBlank {
                                                            "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36"
                                                        },
                                                        tmdbApiKey = tmdbKey.trim()
                                                    )
                                                }
                                                noticeMessage = "网络配置已保存"
                                            },
                                            shape = CircleShape,
                                            modifier = Modifier.align(Alignment.End)
                                        ) {
                                            Text("保存配置")
                                        }
                                    }
                                }
                            }

                            SettingsSubPage.Sync -> {
                                BentvCard {
                                    Column(
                                        modifier = Modifier.padding(18.dp),
                                        verticalArrangement = Arrangement.spacedBy(12.dp)
                                    ) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                                        ) {
                                            TintedIconBadge(Icons.Rounded.CloudSync, AccentSage)
                                            Text(
                                                "WebDAV 跨端同步",
                                                fontSize = 15.5.sp,
                                                fontWeight = FontWeight.SemiBold
                                            )
                                        }
                                        Text(
                                            "适配威联通 NAS / Lucky / 坚果云等标准 WebDAV，一键同步直播订阅（含 UA 与频道）、点播站源（含本地 JS 爬虫）、网站、收藏与播放历史。",
                                            fontSize = 12.5.sp,
                                            lineHeight = 18.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                        OutlinedTextField(
                                            value = davUrl,
                                            onValueChange = { davUrl = it },
                                            label = { Text("WebDAV 目录地址") },
                                            placeholder = { Text("https://nas:5006/BENTV") },
                                            singleLine = true,
                                            shape = RoundedCornerShape(16.dp),
                                            modifier = Modifier.fillMaxWidth()
                                        )
                                        OutlinedTextField(
                                            value = davUser,
                                            onValueChange = { davUser = it },
                                            label = { Text("用户名") },
                                            singleLine = true,
                                            shape = RoundedCornerShape(16.dp),
                                            modifier = Modifier.fillMaxWidth()
                                        )
                                        SecretTextField(
                                            value = davPass,
                                            onValueChange = { davPass = it },
                                            label = "密码"
                                        )
                                        Row(
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            modifier = Modifier.fillMaxWidth()
                                        ) {
                                            Button(
                                                enabled = !syncBusy && davUrl.isNotBlank(),
                                                onClick = {
                                                    persistDavConfig()
                                                    syncBusy = true
                                                    syncStatus = "正在上传至 WebDAV..."
                                                    syncIsError = false
                                                    scope.launch {
                                                        val res = store.uploadToWebDav()
                                                        syncBusy = false
                                                        syncIsError = res.isFailure
                                                        syncStatus = res.getOrElse { it.message ?: "上传失败" }
                                                    }
                                                },
                                                shape = CircleShape,
                                                modifier = Modifier.weight(1f)
                                            ) {
                                                if (syncBusy) {
                                                    CircularProgressIndicator(
                                                        modifier = Modifier.size(16.dp),
                                                        strokeWidth = 2.dp,
                                                        color = MaterialTheme.colorScheme.onPrimary
                                                    )
                                                } else {
                                                    Icon(Icons.Rounded.CloudUpload, contentDescription = null, modifier = Modifier.size(18.dp))
                                                }
                                                Spacer(Modifier.width(6.dp))
                                                Text("上传")
                                            }
                                            OutlinedButton(
                                                enabled = !syncBusy && davUrl.isNotBlank(),
                                                onClick = {
                                                    persistDavConfig()
                                                    syncBusy = true
                                                    syncStatus = "正在从 WebDAV 拉取合并..."
                                                    syncIsError = false
                                                    scope.launch {
                                                        val res = store.pullFromWebDav(overwrite = false)
                                                        syncBusy = false
                                                        syncIsError = res.isFailure
                                                        syncStatus = res.getOrElse { it.message ?: "拉取失败" }
                                                    }
                                                },
                                                shape = CircleShape,
                                                modifier = Modifier.weight(1f)
                                            ) {
                                                Icon(Icons.Rounded.CloudDownload, contentDescription = null, modifier = Modifier.size(18.dp))
                                                Spacer(Modifier.width(6.dp))
                                                Text("拉取合并")
                                            }
                                        }
                                        Row(
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically,
                                            modifier = Modifier.fillMaxWidth()
                                        ) {
                                            TextButton(
                                                enabled = !syncBusy && davUrl.isNotBlank(),
                                                onClick = {
                                                    persistDavConfig()
                                                    syncBusy = true
                                                    syncStatus = "正在测试连接..."
                                                    syncIsError = false
                                                    scope.launch {
                                                        val res = store.testWebDavConnection()
                                                        syncBusy = false
                                                        syncIsError = res.isFailure
                                                        syncStatus = res.getOrElse { it.message ?: "连接失败" }
                                                    }
                                                }
                                            ) { Text("测试连接") }

                                            TextButton(
                                                enabled = !syncBusy && davUrl.isNotBlank(),
                                                onClick = {
                                                    persistDavConfig()
                                                    syncBusy = true
                                                    syncStatus = "正在从 WebDAV 覆盖恢复..."
                                                    syncIsError = false
                                                    scope.launch {
                                                        val res = store.pullFromWebDav(overwrite = true)
                                                        syncBusy = false
                                                        syncIsError = res.isFailure
                                                        syncStatus = res.getOrElse { it.message ?: "覆盖恢复失败" }
                                                    }
                                                }
                                            ) { Text("覆盖恢复") }
                                        }
                                        if (syncStatus != null) {
                                            Surface(
                                                shape = RoundedCornerShape(14.dp),
                                                color = if (syncIsError) {
                                                    MaterialTheme.colorScheme.error.copy(alpha = 0.1f)
                                                } else {
                                                    MaterialTheme.colorScheme.primary.copy(alpha = 0.1f)
                                                },
                                                modifier = Modifier.fillMaxWidth()
                                            ) {
                                                Text(
                                                    text = syncStatus!!,
                                                    fontSize = 12.5.sp,
                                                    color = if (syncIsError) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                                                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp)
                                                )
                                            }
                                        } else if (state.settings.lastWebDavSyncAt > 0L) {
                                            val fullFmt = remember { SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault()) }
                                            Text(
                                                text = "上次同步：${fullFmt.format(Date(state.settings.lastWebDavSyncAt))}",
                                                fontSize = 12.sp,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant
                                            )
                                        }
                                    }
                                }
                            }

                            SettingsSubPage.Storage -> {
                                BentvCard {
                                    Column(
                                        modifier = Modifier.padding(18.dp),
                                        verticalArrangement = Arrangement.spacedBy(12.dp)
                                    ) {
                                        StatLine("直播频道", "${state.channels.size} 个")
                                        StatLine("点播站点", "${state.tvBoxConfigs.sumOf { it.sites.size }} 个")
                                        StatLine("网站书签", "${state.webSites.size} 个")
                                        StatLine("收藏与历史", "${state.vodFavorites.size} 条收藏 · ${state.playRecords.size} 条记录")
                                        StatLine("临时缓存占用", Formatter.formatShortFileSize(context, cacheBytes))
                                    }
                                }
                                BentvCard {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(horizontal = 18.dp, vertical = 14.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                                    ) {
                                        TintedIconBadge(Icons.Rounded.Storage, AccentCoral)
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text("清除海报与临时缓存", fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                                            Text(
                                                "不会删除你的订阅、站源与收藏数据",
                                                fontSize = 12.sp,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant
                                            )
                                        }
                                        Button(
                                            shape = CircleShape,
                                            onClick = {
                                                scope.launch {
                                                    cacheBytes = store.clearCache()
                                                    noticeMessage = "缓存已清除"
                                                }
                                            }
                                        ) { Text("清除") }
                                    }
                                }
                            }

                            SettingsSubPage.About -> {
                                BentvCard {
                                    Column(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(28.dp),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(64.dp)
                                                .clip(RoundedCornerShape(20.dp))
                                                .background(MaterialTheme.colorScheme.primary),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(
                                                Icons.Rounded.LiveTv,
                                                contentDescription = null,
                                                tint = Color.White,
                                                modifier = Modifier.size(34.dp)
                                            )
                                        }
                                        Spacer(Modifier.height(4.dp))
                                        Text(
                                            "BENTV for Android",
                                            fontSize = 18.sp,
                                            fontWeight = FontWeight.Bold
                                        )
                                        Surface(
                                            shape = CircleShape,
                                            color = MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)
                                        ) {
                                            Text(
                                                "v${appVersionInfo.first} (Build ${appVersionInfo.second})",
                                                fontSize = 12.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                color = MaterialTheme.colorScheme.primary,
                                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp)
                                            )
                                        }
                                        Spacer(Modifier.height(4.dp))
                                        Text(
                                            "Media3 ExoPlayer · 外部播放器 · JS Spider 引擎 · WebDAV 跨端同步",
                                            fontSize = 12.5.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            textAlign = TextAlign.Center
                                        )
                                    }
                                }

                                SettingsGroupSection("更新与开源仓库") {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clickable(enabled = !checkingUpdate) {
                                                val repo = state.settings.repoUrl.trim()
                                                if (repo.isBlank()) {
                                                    showRepoDialog = true
                                                } else {
                                                    checkingUpdate = true
                                                    scope.launch {
                                                        val res = AppUpdateChecker.checkGitHubRelease(repo, appVersionInfo.first)
                                                        checkingUpdate = false
                                                        res.onSuccess { info ->
                                                            updateResult = info
                                                        }.onFailure { err ->
                                                            noticeMessage = err.message ?: "检查更新失败"
                                                        }
                                                    }
                                                }
                                            }
                                            .padding(horizontal = 16.dp, vertical = 14.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                                    ) {
                                        TintedIconBadge(icon = Icons.Rounded.SystemUpdate, tint = AccentBlue)
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                            Text("检查更新", fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                                            Text(
                                                text = when {
                                                    checkingUpdate -> "正在检查 GitHub 最新版本..."
                                                    state.settings.repoUrl.isBlank() -> "点击先配置 GitHub 项目地址"
                                                    else -> "当前版本 v${appVersionInfo.first} · 检查最新 Release"
                                                },
                                                fontSize = 12.sp,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                        }
                                        if (checkingUpdate) {
                                            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                                        } else {
                                            Icon(
                                                Icons.Rounded.ChevronRight,
                                                contentDescription = null,
                                                tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.65f),
                                                modifier = Modifier.size(20.dp)
                                            )
                                        }
                                    }
                                    SettingsRowDivider()
                                    val repoUrl = state.settings.repoUrl.trim()
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clickable {
                                                if (repoUrl.isBlank()) {
                                                    showRepoDialog = true
                                                } else {
                                                    openExternalUrl(context, AppUpdateChecker.normalizeRepoUrl(repoUrl))
                                                }
                                            }
                                            .padding(horizontal = 16.dp, vertical = 14.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                                    ) {
                                        TintedIconBadge(icon = Icons.Rounded.Code, tint = AccentIndigo)
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                            Text("项目地址", fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                                            Text(
                                                text = repoUrl.ifBlank { "未配置，点击填写 GitHub 仓库地址" },
                                                fontSize = 12.sp,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                        }
                                        if (repoUrl.isNotBlank()) {
                                            IconButton(
                                                onClick = {
                                                    val normalized = AppUpdateChecker.normalizeRepoUrl(repoUrl)
                                                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                                    cm?.setPrimaryClip(ClipData.newPlainText("BENTV Repo", normalized))
                                                    Toast.makeText(context, "已复制项目地址", Toast.LENGTH_SHORT).show()
                                                },
                                                modifier = Modifier.size(34.dp)
                                            ) {
                                                Icon(
                                                    Icons.Rounded.ContentCopy,
                                                    contentDescription = "复制项目地址",
                                                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                                    modifier = Modifier.size(18.dp)
                                                )
                                            }
                                        }
                                        IconButton(
                                            onClick = { showRepoDialog = true },
                                            modifier = Modifier.size(34.dp)
                                        ) {
                                            Icon(
                                                Icons.Rounded.Edit,
                                                contentDescription = "编辑项目地址",
                                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                                modifier = Modifier.size(18.dp)
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    editingSub?.let { sub ->
        EditSubscriptionDialog(
            subscription = sub,
            onDismiss = { editingSub = null },
            onSave = { title, url, ua, user, pass, refreshNow ->
                store.updateSubscription(sub.id, title, url, ua, user, pass)
                editingSub = null
                if (refreshNow && !url.startsWith("local://")) {
                    scope.launch {
                        runCatching { store.refreshSubscription(sub.id) }
                            .onSuccess { count -> noticeMessage = "已保存并刷新：$count 个频道" }
                            .onFailure { err -> noticeMessage = "已保存，但刷新失败：${err.message}" }
                    }
                } else {
                    noticeMessage = "订阅配置已保存"
                }
            }
        )
    }

    updateResult?.let { info ->
        AlertDialog(
            onDismissRequest = { updateResult = null },
            title = {
                Text(if (info.hasUpdate) "发现新版本 ${info.latestVersion}" else "已是最新版本")
            },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "当前版本：v${info.currentVersion} · 最新版本：${info.latestVersion}",
                        fontSize = 13.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    if (info.releaseNotes.isNotBlank()) {
                        Text(
                            text = info.releaseNotes.take(400),
                            fontSize = 13.sp,
                            lineHeight = 19.sp
                        )
                    } else if (!info.hasUpdate) {
                        Text(
                            text = "当前安装的已经是仓库最新发布的版本。",
                            fontSize = 13.sp
                        )
                    }
                }
            },
            confirmButton = {
                val targetUrl = info.apkDownloadUrl ?: info.releaseUrl
                if (info.hasUpdate && targetUrl.isNotBlank()) {
                    Button(
                        shape = CircleShape,
                        onClick = {
                            updateResult = null
                            openExternalUrl(context, targetUrl)
                        }
                    ) {
                        Text(if (info.apkDownloadUrl != null) "下载 APK" else "前往 Release")
                    }
                } else {
                    TextButton(onClick = { updateResult = null }) { Text("好") }
                }
            },
            dismissButton = {
                if (info.hasUpdate) {
                    TextButton(onClick = { updateResult = null }) { Text("稍后") }
                }
            }
        )
    }

    if (showRepoDialog) {
        var draftRepo by remember(state.settings.repoUrl) { mutableStateOf(state.settings.repoUrl) }
        AlertDialog(
            onDismissRequest = { showRepoDialog = false },
            title = { Text("配置项目地址") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "填写 GitHub 仓库（支持完整链接或 owner/repo 简写），用于检查 Release 更新与快速访问项目主页。",
                        fontSize = 12.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    OutlinedTextField(
                        value = draftRepo,
                        onValueChange = { draftRepo = it },
                        label = { Text("GitHub 仓库") },
                        placeholder = { Text("owner/repo") },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            },
            confirmButton = {
                Button(
                    shape = CircleShape,
                    onClick = {
                        val normalized = AppUpdateChecker.normalizeRepoUrl(draftRepo)
                        store.updateSettings { it.copy(repoUrl = normalized) }
                        showRepoDialog = false
                        noticeMessage = if (normalized.isBlank()) "已清空项目地址" else "已保存项目地址：$normalized"
                    }
                ) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { showRepoDialog = false }) { Text("取消") }
            }
        )
    }

    noticeMessage?.let { msg ->
        AlertDialog(
            onDismissRequest = { noticeMessage = null },
            confirmButton = { TextButton(onClick = { noticeMessage = null }) { Text("好") } },
            title = { Text("提示") },
            text = { Text(msg) }
        )
    }
}

private fun readAppVersionInfo(context: Context): Pair<String, Long> {
    return runCatching {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.getPackageInfo(
                context.packageName,
                PackageManager.PackageInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0)
        }
        val name = info.versionName ?: "0.1.0"
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        name to code
    }.getOrDefault("0.1.0" to 1L)
}

private fun openExternalUrl(context: Context, url: String) {
    runCatching {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }.onFailure {
        Toast.makeText(context, "无法打开链接：$url", Toast.LENGTH_SHORT).show()
    }
}

@Composable
private fun SettingsGroupSection(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = title,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 8.dp)
        )
        BentvCard(cornerRadius = 26.dp) {
            content()
        }
    }
}

@Composable
private fun SettingsRowDivider() {
    HorizontalDivider(
        modifier = Modifier.padding(horizontal = 18.dp),
        thickness = 0.6.dp,
        color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f)
    )
}

@Composable
private fun SettingsNavRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    subtitle: String? = null,
    badge: String? = null,
    onClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        TintedIconBadge(icon = icon, tint = tint)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = title,
                fontSize = 14.5.sp,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    fontSize = 12.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
        if (!badge.isNullOrBlank()) {
            Surface(
                shape = CircleShape,
                color = MaterialTheme.colorScheme.surfaceVariant
            ) {
                Text(
                    text = badge,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 9.dp, vertical = 3.dp)
                )
            }
        }
        Icon(
            imageVector = Icons.Rounded.ChevronRight,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.65f),
            modifier = Modifier.size(20.dp)
        )
    }
}

@Composable
private fun SettingsSwitchRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    icon: ImageVector? = null,
    tint: Color = AccentSage
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        if (icon != null) {
            TintedIconBadge(icon = icon, tint = tint)
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
            Text(
                subtitle,
                fontSize = 12.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

@Composable
private fun SecretTextField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String
) {
    var visible by remember { mutableStateOf(false) }
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label) },
        singleLine = true,
        shape = RoundedCornerShape(16.dp),
        visualTransformation = if (visible) VisualTransformation.None else PasswordVisualTransformation(),
        trailingIcon = {
            IconButton(onClick = { visible = !visible }) {
                Icon(
                    imageVector = if (visible) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                    contentDescription = if (visible) "隐藏" else "显示",
                    modifier = Modifier.size(20.dp)
                )
            }
        },
        modifier = Modifier.fillMaxWidth()
    )
}

@Composable
private fun StatLine(label: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(label, fontSize = 13.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
    }
}
