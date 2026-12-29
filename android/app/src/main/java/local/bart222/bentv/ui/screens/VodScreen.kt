package local.bart222.bentv.ui.screens

import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import local.bart222.bentv.data.BentvState
import local.bart222.bentv.data.BentvStore
import local.bart222.bentv.data.JsSpiderEngine
import local.bart222.bentv.data.PlayerRequest
import local.bart222.bentv.data.TvBoxClient
import local.bart222.bentv.data.TvBoxSite
import local.bart222.bentv.data.VodActor
import local.bart222.bentv.data.VodCategory
import local.bart222.bentv.data.VodDetail
import local.bart222.bentv.data.VodEpisode
import local.bart222.bentv.data.VodFavorite
import local.bart222.bentv.data.VodItem
import local.bart222.bentv.data.VodListResult
import local.bart222.bentv.ui.theme.BentvGlassSurface
import local.bart222.bentv.ui.theme.BentvPageHeader
import local.bart222.bentv.ui.theme.CircleIconButton
import local.bart222.bentv.ui.theme.SoftEmptyState
import local.bart222.bentv.ui.theme.SoftPillChip
import local.bart222.bentv.ui.theme.SoftSearchBar
import local.bart222.bentv.ui.theme.bentvBottomBarInsetPadding

private fun TvBoxSite.isJsSpider(): Boolean =
    type == 3 || api.substringBefore('?').endsWith(".js", ignoreCase = true) || scriptContent.isNotBlank()

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VodScreen(
    state: BentvState,
    store: BentvStore,
    onPlay: (PlayerRequest) -> Unit,
    pendingFavorite: VodFavorite? = null,
    onConsumePendingFavorite: () -> Unit = {}
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val enabledSites = remember(state.tvBoxConfigs) {
        state.tvBoxConfigs.filter { it.enabled }.flatMap { it.sites }.filter { it.enabled }
    }

    var selectedSite by remember(enabledSites) { mutableStateOf(enabledSites.firstOrNull()) }
    var showSiteMenu by remember { mutableStateOf(false) }
    var showAddDialog by remember { mutableStateOf(false) }

    var categories by remember(selectedSite?.id) { mutableStateOf<List<VodCategory>>(emptyList()) }
    var selectedTid by remember(selectedSite?.id) { mutableStateOf<String?>(null) }
    var selectedFilters by remember(selectedSite?.id, selectedTid) { mutableStateOf<Map<String, String>>(emptyMap()) }
    var activeActor by remember(selectedSite?.id) { mutableStateOf<VodActor?>(null) }
    var keyword by remember(selectedSite?.id) { mutableStateOf("") }
    var submittedKeyword by remember(selectedSite?.id) { mutableStateOf("") }
    var page by remember(selectedSite?.id) { mutableIntStateOf(1) }
    var retryNonce by remember { mutableIntStateOf(0) }

    var jsEngine by remember { mutableStateOf<JsSpiderEngine?>(null) }
    var jsEngineSiteId by remember { mutableStateOf<String?>(null) }

    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var result by remember(selectedSite?.id) { mutableStateOf<VodListResult?>(null) }

    var activeDetail by remember { mutableStateOf<VodDetail?>(null) }
    var detailLoading by remember { mutableStateOf(false) }
    var playResolving by remember { mutableStateOf(false) }
    var toastMsg by remember { mutableStateOf<String?>(null) }

    BackHandler(enabled = activeActor != null || submittedKeyword.isNotBlank()) {
        if (activeActor != null) {
            activeActor = null
            page = 1
        } else if (submittedKeyword.isNotBlank()) {
            keyword = ""
            submittedKeyword = ""
            page = 1
        }
    }

    // 处理从「收藏」页跳入指定点播影片详情
    LaunchedEffect(pendingFavorite, enabledSites, jsEngineSiteId) {
        val fav = pendingFavorite ?: return@LaunchedEffect
        val matchedSite = enabledSites.firstOrNull { it.api == fav.siteApi }
            ?: state.tvBoxConfigs.flatMap { it.sites }.firstOrNull { it.api == fav.siteApi }
        if (matchedSite == null) {
            toastMsg = "收藏对应的站源已不存在：${fav.siteName.ifBlank { fav.siteApi }}"
            onConsumePendingFavorite()
            return@LaunchedEffect
        }
        if (selectedSite?.id != matchedSite.id) {
            selectedSite = matchedSite
            return@LaunchedEffect
        }
        if (matchedSite.isJsSpider() && (jsEngine == null || jsEngineSiteId != matchedSite.id)) {
            return@LaunchedEffect
        }
        onConsumePendingFavorite()
        detailLoading = true
        runCatching {
            if (matchedSite.isJsSpider()) {
                val eng = jsEngine ?: error("JS 引擎未就绪")
                eng.loadDetail(fav.vodId)
            } else {
                TvBoxClient.fetchDetail(matchedSite.api, fav.vodId)
            }
        }.onSuccess { activeDetail = it }
            .onFailure { toastMsg = it.message ?: "收藏影片详情加载失败" }
        detailLoading = false
    }

    DisposableEffect(Unit) {
        onDispose {
            val engineToClose = jsEngine
            if (engineToClose != null) {
                scope.launch { engineToClose.destroy() }
            }
        }
    }

    LaunchedEffect(selectedSite?.id, retryNonce) {
        val site = selectedSite
        if (site == null || !site.isJsSpider()) {
            jsEngine?.destroy()
            jsEngine = null
            jsEngineSiteId = null
            return@LaunchedEffect
        }
        if (jsEngine != null && jsEngineSiteId == site.id) return@LaunchedEffect

        loading = true
        error = null
        jsEngine?.destroy()
        jsEngine = null
        jsEngineSiteId = null

        runCatching {
            val source = when {
                site.scriptContent.isNotBlank() -> site.scriptContent
                site.api.contains("://") -> TvBoxClient.fetchText(site.api)
                else -> error("缺少 JS 脚本内容（请从 Mac 端重新上传 WebDAV 或本地导入 .js 文件）")
            }
            val engine = JsSpiderEngine.create(
                context = context,
                scriptSource = source,
                ext = site.ext,
                tmdbApiKey = state.settings.tmdbApiKey
            )
            val cats = engine.loadCategories()
            engine to cats
        }.onSuccess { (engine, cats) ->
            jsEngine = engine
            jsEngineSiteId = site.id
            categories = cats
        }.onFailure { err ->
            error = err.message ?: "JS 站源初始化失败"
            loading = false
        }
    }

    LaunchedEffect(selectedSite?.id, jsEngineSiteId, selectedTid, selectedFilters, activeActor, submittedKeyword, page, retryNonce) {
        val site = selectedSite ?: return@LaunchedEffect
        if (site.isJsSpider()) {
            val engine = jsEngine
            if (engine == null || jsEngineSiteId != site.id) return@LaunchedEffect
            loading = true
            error = null
            runCatching {
                val actor = activeActor
                if (actor != null) {
                    engine.loadActorVideos(actor = actor, page = page)
                } else {
                    engine.loadList(
                        page = page,
                        tid = selectedTid,
                        keyword = submittedKeyword.ifBlank { null },
                        extraParams = selectedFilters
                    )
                }
            }.onSuccess { res ->
                result = res
            }.onFailure { err ->
                error = err.message ?: "JS 站源加载失败"
            }
            loading = false
        } else {
            loading = true
            error = null
            runCatching {
                TvBoxClient.fetchList(
                    api = site.api,
                    page = page,
                    tid = selectedTid,
                    keyword = submittedKeyword.ifBlank { null }
                )
            }.onSuccess { res ->
                result = res
                if (res.categories.isNotEmpty()) categories = res.categories
            }.onFailure { err ->
                error = err.message ?: "加载失败"
            }
            loading = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
    ) {
        BentvPageHeader(
            title = selectedSite?.name ?: "点播",
            subtitle = selectedSite?.let { if (it.isJsSpider()) "JS Spider 站源" else "TVBox / HTTP 站源" },
            onTitleClick = if (enabledSites.size > 1) ({ showSiteMenu = true }) else null,
            showDropdownChevron = enabledSites.size > 1,
            titleDropdownMenu = {
                DropdownMenu(expanded = showSiteMenu, onDismissRequest = { showSiteMenu = false }) {
                    enabledSites.forEach { site ->
                        DropdownMenuItem(
                            text = {
                                val tag = if (site.isJsSpider()) " [JS]" else ""
                                Text(site.name + tag + if (site.id == selectedSite?.id) " ✓" else "")
                            },
                            onClick = {
                                selectedSite = site
                                showSiteMenu = false
                            }
                        )
                    }
                }
            },
            actions = {
                CircleIconButton(
                    icon = Icons.Rounded.Add,
                    contentDescription = "导入站源",
                    tint = MaterialTheme.colorScheme.primary,
                    onClick = { showAddDialog = true }
                )
            }
        )

        if (selectedSite == null) {
            Box(modifier = Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                SoftEmptyState(
                    icon = Icons.Rounded.Movie,
                    title = "还没有点播站源",
                    subtitle = "导入本地 .js / .json 文件或输入远程站源地址，也可通过 WebDAV 从 Mac 同步",
                    actionLabel = "导入站源",
                    onAction = { showAddDialog = true }
                )
            }
        } else {
            SoftSearchBar(
                value = keyword,
                onValueChange = {
                    keyword = it
                    if (it.isBlank() && submittedKeyword.isNotBlank()) {
                        submittedKeyword = ""
                        page = 1
                    }
                },
                placeholder = "搜索影片…",
                onSearch = {
                    activeActor = null
                    submittedKeyword = keyword.trim()
                    page = 1
                },
                modifier = Modifier.padding(horizontal = 18.dp, vertical = 4.dp)
            )

            val currentActor = activeActor
            val activeFilters = if (currentActor == null && categories.isNotEmpty() && submittedKeyword.isBlank()) {
                categories.find { it.id == selectedTid }?.filters.orEmpty()
            } else {
                emptyList()
            }
            val hasTopOverlay = currentActor != null || (categories.isNotEmpty() && submittedKeyword.isBlank())
            val gridTopPadding = when {
                currentActor != null -> 58.dp
                hasTopOverlay -> 56.dp + (activeFilters.size * 48).dp
                else -> 8.dp
            }
            val gridBottomPadding = bentvBottomBarInsetPadding(extra = if (result != null) 58.dp else 10.dp)

            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                when {
                    loading -> {
                        CircularProgressIndicator(modifier = Modifier.align(Alignment.Center))
                    }
                    error != null -> {
                        Column(
                            modifier = Modifier.align(Alignment.Center).padding(24.dp),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            Text(error.orEmpty(), color = MaterialTheme.colorScheme.error, fontSize = 13.5.sp)
                            Spacer(Modifier.height(12.dp))
                            Button(onClick = { retryNonce += 1 }, shape = CircleShape) { Text("重试") }
                        }
                    }
                    else -> {
                        val items = result?.list.orEmpty()
                        val currentSite = selectedSite!!
                        LazyVerticalGrid(
                            columns = GridCells.Adaptive(minSize = 112.dp),
                            contentPadding = PaddingValues(
                                start = 18.dp,
                                end = 18.dp,
                                top = gridTopPadding,
                                bottom = gridBottomPadding
                            ),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                            modifier = Modifier.fillMaxSize()
                        ) {
                            items(items, key = { it.id }) { item ->
                                val isFav = state.vodFavorites.any {
                                    it.siteApi == currentSite.api && it.vodId == item.id
                                }
                                VodPosterCard(
                                    item = item,
                                    isFavorited = isFav,
                                    onClick = {
                                        detailLoading = true
                                        scope.launch {
                                            runCatching {
                                                if (currentSite.isJsSpider()) {
                                                    val eng = jsEngine ?: error("JS 引擎未就绪")
                                                    eng.loadDetail(item.id)
                                                } else {
                                                    TvBoxClient.fetchDetail(currentSite.api, item.id)
                                                }
                                            }.onSuccess { activeDetail = it }
                                                .onFailure { toastMsg = it.message ?: "详情加载失败" }
                                            detailLoading = false
                                        }
                                    },
                                    onToggleFav = {
                                        store.toggleVodFavorite(
                                            title = item.name,
                                            picUrl = item.picUrl,
                                            remarks = item.remarks,
                                            siteName = currentSite.name,
                                            siteApi = currentSite.api,
                                            vodId = item.id
                                        )
                                    }
                                )
                            }
                        }
                    }
                }

                // 顶部悬浮 Liquid Glass 分类 / 筛选 / 演员栏（海报从玻璃底下滚过）
                if (hasTopOverlay) {
                    Column(
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp, vertical = 6.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        if (currentActor != null) {
                            BentvGlassSurface(
                                shape = CircleShape,
                                tint = MaterialTheme.colorScheme.primary,
                                shadowElevation = 8.dp,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    Icon(
                                        imageVector = Icons.Rounded.Person,
                                        contentDescription = null,
                                        tint = MaterialTheme.colorScheme.primary,
                                        modifier = Modifier.size(18.dp)
                                    )
                                    val kindLabel = when (currentActor.kind.lowercase()) {
                                        "pornstar" -> "演员主页"
                                        "model" -> "模特主页"
                                        "channels" -> "频道主页"
                                        else -> "TA 的作品"
                                    }
                                    Text(
                                        text = "$kindLabel · ${currentActor.name}",
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = MaterialTheme.colorScheme.onSurface,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f)
                                    )
                                    IconButton(
                                        onClick = {
                                            activeActor = null
                                            page = 1
                                        },
                                        modifier = Modifier.size(30.dp)
                                    ) {
                                        Icon(
                                            imageVector = Icons.Rounded.Close,
                                            contentDescription = "返回列表",
                                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                            modifier = Modifier.size(18.dp)
                                        )
                                    }
                                }
                            }
                        } else {
                            BentvGlassSurface(
                                shape = CircleShape,
                                shadowElevation = 8.dp,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = 6.dp, vertical = 4.dp),
                                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                                ) {
                                    item {
                                        SoftPillChip(
                                            label = "全部",
                                            selected = selectedTid == null,
                                            inGlassBar = true,
                                            onClick = {
                                                activeActor = null
                                                selectedTid = null
                                                page = 1
                                            }
                                        )
                                    }
                                    items(categories, key = { it.id }) { cat ->
                                        SoftPillChip(
                                            label = cat.name,
                                            selected = selectedTid == cat.id,
                                            inGlassBar = true,
                                            onClick = {
                                                activeActor = null
                                                selectedTid = cat.id
                                                page = 1
                                            }
                                        )
                                    }
                                }
                            }

                            activeFilters.forEach { group ->
                                val currentValue = selectedFilters[group.name] ?: group.defaultValue
                                BentvGlassSurface(
                                    shape = CircleShape,
                                    shadowElevation = 6.dp,
                                    modifier = Modifier.fillMaxWidth()
                                ) {
                                    LazyRow(
                                        contentPadding = PaddingValues(horizontal = 6.dp, vertical = 4.dp),
                                        horizontalArrangement = Arrangement.spacedBy(4.dp)
                                    ) {
                                        items(group.options, key = { "${group.name}:${it.value}" }) { opt ->
                                            SoftPillChip(
                                                label = opt.title,
                                                selected = currentValue == opt.value,
                                                inGlassBar = true,
                                                onClick = {
                                                    activeActor = null
                                                    selectedFilters = selectedFilters + (group.name to opt.value)
                                                    page = 1
                                                }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 底部悬浮 Liquid Glass 分页胶囊（位于悬浮底栏正上方）
                result?.let { res ->
                    BentvGlassSurface(
                        shape = CircleShape,
                        shadowElevation = 10.dp,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .navigationBarsPadding()
                            .padding(bottom = 86.dp)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            IconButton(
                                enabled = page > 1,
                                onClick = { page -= 1 },
                                modifier = Modifier.size(34.dp)
                            ) {
                                Icon(Icons.Rounded.ChevronLeft, contentDescription = "上一页")
                            }
                            val label = if (jsEngine?.isWidgetMode == true) {
                                "第 $page 页 · 本页 ${res.total} 条"
                            } else {
                                "第 $page / ${res.pageCount} 页 · 共 ${res.total} 部"
                            }
                            Text(
                                text = label,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            IconButton(
                                enabled = page < res.pageCount,
                                onClick = { page += 1 },
                                modifier = Modifier.size(34.dp)
                            ) {
                                Icon(Icons.Rounded.ChevronRight, contentDescription = "下一页")
                            }
                        }
                    }
                }

                if (detailLoading || playResolving) {
                    BentvGlassSurface(
                        shape = RoundedCornerShape(22.dp),
                        shadowElevation = 12.dp,
                        modifier = Modifier.align(Alignment.Center)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 22.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                            Text(if (playResolving) "正在解析播放地址…" else "正在拉取详情…", fontSize = 13.5.sp)
                        }
                    }
                }
            }
        }
    }

    val detail = activeDetail
    val currentSite = selectedSite
    if (detail != null && currentSite != null) {
        val isFav = state.vodFavorites.any { it.siteApi == currentSite.api && it.vodId == detail.id }
        ModalBottomSheet(
            onDismissRequest = { activeDetail = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = MaterialTheme.colorScheme.surface,
            shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)
        ) {
            VodDetailSheetContent(
                detail = detail,
                siteName = currentSite.name,
                isFavorited = isFav,
                onToggleFav = {
                    store.toggleVodFavorite(
                        title = detail.name,
                        picUrl = detail.picUrl,
                        remarks = detail.remarks,
                        siteName = currentSite.name,
                        siteApi = currentSite.api,
                        vodId = detail.id
                    )
                },
                onSelectActor = { actor ->
                    activeDetail = null
                    keyword = ""
                    submittedKeyword = ""
                    activeActor = actor
                    page = 1
                },
                onPlayEpisode = { episode ->
                    activeDetail = null
                    scope.launch {
                        playResolving = true
                        val resolved = runCatching {
                            if (currentSite.isJsSpider()) {
                                val eng = jsEngine ?: error("JS 引擎未就绪")
                                eng.resolvePlay(detail, episode)
                            } else {
                                JsSpiderEngine.ResolvedPlay(url = episode.url)
                            }
                        }
                        playResolving = false
                        resolved.onSuccess { play ->
                            val req = store.recordVodOrWebPlayed(
                                title = "${detail.name} · ${episode.episodeName}",
                                url = play.url,
                                sourceLabel = currentSite.name,
                                headers = play.headers,
                                qualityStreams = play.qualityStreams,
                                picUrl = detail.picUrl,
                                siteApi = currentSite.api,
                                vodId = detail.id
                            )
                            onPlay(req)
                        }.onFailure { err ->
                            toastMsg = err.message ?: "解析播放地址失败"
                        }
                    }
                }
            )
        }
    }

    if (showAddDialog) {
        AddTvBoxDialog(
            onDismiss = { showAddDialog = false },
            onConfirmUrl = { title, url ->
                scope.launch {
                    runCatching { store.addTvBoxConfig(title, url) }
                        .onSuccess { count ->
                            showAddDialog = false
                            toastMsg = "导入成功：$count 个站源"
                        }
                        .onFailure { err ->
                            toastMsg = err.message ?: "导入失败"
                        }
                }
            },
            onConfirmLocalFile = { fileName, content ->
                runCatching { store.addLocalTvBoxOrJsScript(fileName, content) }
                    .onSuccess { count ->
                        showAddDialog = false
                        toastMsg = "本地导入成功：$fileName（$count 个站源）"
                    }
                    .onFailure { err ->
                        toastMsg = err.message ?: "本地文件解析失败"
                    }
            }
        )
    }

    toastMsg?.let { msg ->
        AlertDialog(
            onDismissRequest = { toastMsg = null },
            confirmButton = { TextButton(onClick = { toastMsg = null }) { Text("好") } },
            title = { Text("提示") },
            text = { Text(msg) }
        )
    }
}

@Composable
fun VodPosterCard(
    item: VodItem,
    isFavorited: Boolean,
    onClick: () -> Unit,
    onToggleFav: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
    ) {
        Surface(
            shape = RoundedCornerShape(16.dp),
            color = MaterialTheme.colorScheme.surfaceVariant,
            shadowElevation = 2.dp,
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
        ) {
            Box(modifier = Modifier.fillMaxSize()) {
                if (item.picUrl.isNotBlank()) {
                    AsyncImage(
                        model = item.picUrl,
                        contentDescription = item.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize()
                    )
                }
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(6.dp)
                        .size(28.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.45f))
                        .clickable(onClick = onToggleFav)
                ) {
                    Icon(
                        imageVector = if (isFavorited) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                        contentDescription = "收藏",
                        tint = if (isFavorited) MaterialTheme.colorScheme.primary else Color.White,
                        modifier = Modifier.size(15.dp)
                    )
                }
                if (item.remarks.isNotBlank()) {
                    Text(
                        text = item.remarks,
                        color = Color.White,
                        fontSize = 10.5.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(6.dp)
                            .background(Color.Black.copy(alpha = 0.62f), RoundedCornerShape(8.dp))
                            .padding(horizontal = 7.dp, vertical = 2.dp)
                    )
                }
            }
        }
        Spacer(Modifier.height(7.dp))
        Text(
            text = item.name,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.onBackground,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            lineHeight = 16.sp
        )
    }
}

@Composable
private fun VodDetailSheetContent(
    detail: VodDetail,
    siteName: String,
    isFavorited: Boolean,
    onToggleFav: () -> Unit,
    onSelectActor: (VodActor) -> Unit,
    onPlayEpisode: (VodEpisode) -> Unit
) {
    val grouped = remember(detail.episodes) {
        detail.episodes.groupBy { it.sourceName }.entries.toList()
    }
    var selectedSourceIdx by remember(detail.id) { mutableIntStateOf(0) }
    val activeEpisodes = grouped.getOrNull(selectedSourceIdx)?.value.orEmpty()

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp)
            .padding(bottom = 28.dp)
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Surface(
                shape = RoundedCornerShape(16.dp),
                color = MaterialTheme.colorScheme.surfaceVariant,
                shadowElevation = 2.dp,
                modifier = Modifier
                    .width(96.dp)
                    .aspectRatio(2f / 3f)
            ) {
                if (detail.picUrl.isNotBlank()) {
                    AsyncImage(
                        model = detail.picUrl,
                        contentDescription = detail.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize()
                    )
                }
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    detail.name,
                    fontSize = 19.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(Modifier.height(6.dp))
                val meta = listOf(detail.year, detail.area, detail.typeName, siteName)
                    .filter { it.isNotBlank() }
                    .joinToString(" · ")
                if (meta.isNotBlank()) {
                    Text(meta, fontSize = 12.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Spacer(Modifier.height(14.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    activeEpisodes.firstOrNull()?.let { first ->
                        Button(onClick = { onPlayEpisode(first) }, shape = CircleShape) {
                            Icon(Icons.Rounded.PlayArrow, contentDescription = null)
                            Spacer(Modifier.width(4.dp))
                            Text("立即播放")
                        }
                    }
                    CircleIconButton(
                        icon = if (isFavorited) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                        contentDescription = "收藏",
                        tint = if (isFavorited) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                        containerColor = MaterialTheme.colorScheme.surfaceVariant,
                        onClick = onToggleFav
                    )
                }
            }
        }

        val actorChips = remember(detail.actors, detail.actor) {
            if (detail.actors.isNotEmpty()) {
                detail.actors
            } else if (detail.actor.isNotBlank()) {
                detail.actor.split(",", "，", "/", "、")
                    .map { it.trim() }
                    .filter { it.isNotBlank() }
                    .distinct()
                    .map { VodActor(name = it) }
            } else {
                emptyList()
            }
        }
        if (actorChips.isNotEmpty()) {
            Spacer(Modifier.height(14.dp))
            Text("演员 / 频道", fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(8.dp))
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(actorChips, key = { "${it.kind}:${it.path}:${it.name}" }) { actor ->
                    Surface(
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.surfaceVariant,
                        modifier = Modifier
                            .clip(CircleShape)
                            .clickable { onSelectActor(actor) }
                    ) {
                        Text(
                            text = actor.name,
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.Medium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(horizontal = 13.dp, vertical = 7.dp)
                        )
                    }
                }
            }
        }

        if (detail.summary.isNotBlank()) {
            Spacer(Modifier.height(14.dp))
            Text(
                text = detail.summary,
                fontSize = 13.sp,
                lineHeight = 19.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        if (grouped.isNotEmpty()) {
            Spacer(Modifier.height(18.dp))
            Text("选集播放", fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            if (grouped.size > 1) {
                LazyRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.padding(vertical = 10.dp)
                ) {
                    items(grouped.indices.toList()) { idx ->
                        SoftPillChip(
                            label = "${grouped[idx].key} (${grouped[idx].value.size})",
                            selected = idx == selectedSourceIdx,
                            onClick = { selectedSourceIdx = idx }
                        )
                    }
                }
            } else {
                Spacer(Modifier.height(10.dp))
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                activeEpisodes.chunked(3).forEach { rowItems ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        rowItems.forEach { ep ->
                            Surface(
                                shape = RoundedCornerShape(14.dp),
                                color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.7f),
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(14.dp))
                                    .clickable { onPlayEpisode(ep) }
                            ) {
                                Text(
                                    text = ep.episodeName,
                                    fontSize = 12.5.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = MaterialTheme.colorScheme.onPrimaryContainer,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 10.dp)
                                )
                            }
                        }
                        repeat(3 - rowItems.size) {
                            Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun AddTvBoxDialog(
    onDismiss: () -> Unit,
    onConfirmUrl: (title: String, url: String) -> Unit,
    onConfirmLocalFile: (fileName: String, content: String) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var title by remember { mutableStateOf("") }
    var url by remember { mutableStateOf("") }
    var localErr by remember { mutableStateOf<String?>(null) }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    var name = "local_spider.js"
                    context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0 && cursor.moveToFirst()) {
                            name = cursor.getString(idx) ?: name
                        }
                    }
                    val content = context.contentResolver.openInputStream(uri)
                        ?.bufferedReader()
                        ?.use { it.readText() }
                        .orEmpty()
                    if (content.isBlank()) error("文件内容为空")
                    name to content
                }
            }.onSuccess { (name, content) ->
                onConfirmLocalFile(name, content)
            }.onFailure { err ->
                localErr = err.message ?: "读取文件失败"
            }
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        shape = RoundedCornerShape(26.dp),
        title = { Text("导入点播站源", fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(
                    onClick = { filePicker.launch(arrayOf("*/*")) },
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Rounded.FolderOpen, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("从手机选择本地 .js / .json 文件")
                }
                if (localErr != null) {
                    Text(localErr!!, fontSize = 12.sp, color = MaterialTheme.colorScheme.error)
                }
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    label = { Text("名称（可选）") },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = url,
                    onValueChange = { url = it },
                    label = { Text("远程 TVBox JSON / maccms / .js 地址") },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
            }
        },
        confirmButton = {
            TextButton(enabled = url.isNotBlank(), onClick = { onConfirmUrl(title, url) }) { Text("导入链接") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}
