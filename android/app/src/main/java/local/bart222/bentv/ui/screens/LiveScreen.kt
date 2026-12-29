package local.bart222.bentv.ui.screens

import android.net.Uri
import android.provider.OpenableColumns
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import local.bart222.bentv.data.BentvState
import local.bart222.bentv.data.BentvStore
import local.bart222.bentv.data.Channel
import local.bart222.bentv.data.PlayerRequest
import local.bart222.bentv.data.Subscription
import local.bart222.bentv.ui.theme.BentvCard
import local.bart222.bentv.ui.theme.BentvGlassSurface
import local.bart222.bentv.ui.theme.BentvPageHeader
import local.bart222.bentv.ui.theme.CircleIconButton
import local.bart222.bentv.ui.theme.SoftEmptyState
import local.bart222.bentv.ui.theme.SoftPillChip
import local.bart222.bentv.ui.theme.SoftSearchBar
import local.bart222.bentv.ui.theme.bentvBottomBarInsetPadding

@Composable
fun LiveScreen(
    state: BentvState,
    store: BentvStore,
    onPlay: (PlayerRequest) -> Unit
) {
    val scope = rememberCoroutineScope()
    val enabledSubs = remember(state.subscriptions) { state.subscriptions.filter { it.enabled } }
    val activeSub = remember(enabledSubs) {
        enabledSubs.firstOrNull { it.isSelected } ?: enabledSubs.firstOrNull()
    }

    var searchQuery by remember { mutableStateOf("") }
    var selectedGroup by remember(activeSub?.id) { mutableStateOf<String?>(null) }
    var showSubMenu by remember { mutableStateOf(false) }
    var showAddDialog by remember { mutableStateOf(false) }
    var editingSub by remember { mutableStateOf<Subscription?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    var toastMessage by remember { mutableStateOf<String?>(null) }

    val subChannels = remember(state.channels, activeSub?.id) {
        val sid = activeSub?.id ?: return@remember emptyList()
        state.channels.filter { it.subscriptionId == sid }
    }

    val groups = remember(subChannels, state.settings.hideEmptyGroups) {
        subChannels
            .map { it.groupTitle }
            .filter { !state.settings.hideEmptyGroups || (it.isNotBlank() && it != "未分组") }
            .distinct()
            .sorted()
    }

    val filteredChannels = remember(subChannels, selectedGroup, searchQuery, state.settings.channelSort) {
        val q = searchQuery.trim()
        val matched = subChannels.filter { ch ->
            (selectedGroup == null || ch.groupTitle == selectedGroup) &&
                (q.isEmpty() || ch.name.contains(q, ignoreCase = true) || ch.groupTitle.contains(q, ignoreCase = true))
        }
        when (state.settings.channelSort) {
            "group" -> matched.sortedWith(compareBy<Channel> { it.groupTitle }.thenBy { it.name })
            else -> matched.sortedBy { it.name }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
    ) {
        BentvPageHeader(
            title = activeSub?.title ?: "直播",
            subtitle = if (activeSub != null) "${subChannels.size} 个频道" else null,
            onTitleClick = if (enabledSubs.size > 1) ({ showSubMenu = true }) else null,
            showDropdownChevron = enabledSubs.size > 1,
            titleDropdownMenu = {
                DropdownMenu(expanded = showSubMenu, onDismissRequest = { showSubMenu = false }) {
                    enabledSubs.forEach { sub ->
                        DropdownMenuItem(
                            text = { Text(sub.title + if (sub.id == activeSub?.id) " ✓" else "") },
                            onClick = {
                                store.selectSubscription(sub.id)
                                selectedGroup = null
                                showSubMenu = false
                            }
                        )
                    }
                }
            },
            actions = {
                if (activeSub != null) {
                    CircleIconButton(
                        icon = Icons.Rounded.Edit,
                        contentDescription = "编辑订阅与 UA",
                        onClick = { editingSub = activeSub }
                    )
                    if (!activeSub.url.startsWith("local://")) {
                        CircleIconButton(
                            icon = Icons.Rounded.Refresh,
                            contentDescription = "刷新订阅",
                            loading = refreshing,
                            onClick = {
                                refreshing = true
                                scope.launch {
                                    runCatching { store.refreshSubscription(activeSub.id) }
                                        .onSuccess { count -> toastMessage = "已刷新：$count 个频道" }
                                        .onFailure { err -> toastMessage = err.message ?: "刷新失败" }
                                    refreshing = false
                                }
                            }
                        )
                    }
                }
                CircleIconButton(
                    icon = Icons.Rounded.Add,
                    contentDescription = "添加订阅",
                    tint = MaterialTheme.colorScheme.primary,
                    onClick = { showAddDialog = true }
                )
            }
        )

        if (activeSub == null) {
            Box(modifier = Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                SoftEmptyState(
                    icon = Icons.Rounded.LiveTv,
                    title = "还没有直播订阅",
                    subtitle = "添加远程 m3u / m3u8 / txt 或导入本地文件，支持自定义 User-Agent 与鉴权",
                    actionLabel = "添加订阅",
                    onAction = { showAddDialog = true }
                )
            }
        } else {
            SoftSearchBar(
                value = searchQuery,
                onValueChange = { searchQuery = it },
                placeholder = "搜索频道或分组…",
                modifier = Modifier.padding(horizontal = 18.dp, vertical = 4.dp)
            )

            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                LazyColumn(
                    contentPadding = PaddingValues(
                        start = 18.dp,
                        end = 18.dp,
                        top = if (groups.isNotEmpty()) 58.dp else 6.dp,
                        bottom = bentvBottomBarInsetPadding(extra = 10.dp)
                    ),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.fillMaxSize()
                ) {
                    items(filteredChannels, key = { it.id }) { channel ->
                        ChannelCardRow(
                            channel = channel,
                            onPlay = { onPlay(store.recordChannelPlayed(channel)) },
                            onToggleFavorite = { store.toggleChannelFavorite(channel.id) }
                        )
                    }
                }

                if (groups.isNotEmpty()) {
                    BentvGlassSurface(
                        shape = CircleShape,
                        shadowElevation = 8.dp,
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp, vertical = 6.dp)
                    ) {
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = 6.dp, vertical = 4.dp),
                            horizontalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            item {
                                SoftPillChip(
                                    label = "全部 ${subChannels.size}",
                                    selected = selectedGroup == null,
                                    inGlassBar = true,
                                    onClick = { selectedGroup = null }
                                )
                            }
                            items(groups) { group ->
                                SoftPillChip(
                                    label = group,
                                    selected = selectedGroup == group,
                                    inGlassBar = true,
                                    onClick = { selectedGroup = group }
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showAddDialog) {
        AddSubscriptionDialog(
            onDismiss = { showAddDialog = false },
            onConfirmRemote = { title, url, ua, user, pass ->
                scope.launch {
                    runCatching {
                        store.addSubscription(
                            title = title,
                            rawUrl = url,
                            userAgent = ua,
                            username = user,
                            password = pass
                        )
                    }.onSuccess { count ->
                        showAddDialog = false
                        toastMessage = "导入成功：$count 个频道"
                    }.onFailure { err ->
                        toastMessage = err.message ?: "导入失败"
                    }
                }
            },
            onConfirmLocal = { fileName, content, ua ->
                runCatching { store.addLocalSubscription(fileName, content, ua) }
                    .onSuccess { count ->
                        showAddDialog = false
                        toastMessage = "本地导入成功：$fileName（$count 个频道）"
                    }
                    .onFailure { err ->
                        toastMessage = err.message ?: "本地文件解析失败"
                    }
            }
        )
    }

    editingSub?.let { sub ->
        EditSubscriptionDialog(
            subscription = sub,
            onDismiss = { editingSub = null },
            onSave = { title, url, ua, user, pass, refreshNow ->
                store.updateSubscription(sub.id, title, url, ua, user, pass)
                editingSub = null
                if (refreshNow && !url.startsWith("local://")) {
                    refreshing = true
                    scope.launch {
                        runCatching { store.refreshSubscription(sub.id) }
                            .onSuccess { count -> toastMessage = "已保存并刷新：$count 个频道" }
                            .onFailure { err -> toastMessage = "已保存，但刷新失败：${err.message}" }
                        refreshing = false
                    }
                } else {
                    toastMessage = "订阅配置已保存（新 UA 即时生效）"
                }
            }
        )
    }

    toastMessage?.let { msg ->
        AlertDialog(
            onDismissRequest = { toastMessage = null },
            confirmButton = { TextButton(onClick = { toastMessage = null }) { Text("好") } },
            title = { Text("提示") },
            text = { Text(msg) }
        )
    }
}

@Composable
fun ChannelCardRow(
    channel: Channel,
    sourceBadge: String? = null,
    onPlay: () -> Unit,
    onToggleFavorite: () -> Unit
) {
    BentvCard(
        cornerRadius = 22.dp,
        onClick = onPlay
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.11f)),
                contentAlignment = Alignment.Center
            ) {
                if (channel.logoUrl.isNotBlank()) {
                    AsyncImage(
                        model = channel.logoUrl,
                        contentDescription = channel.name,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(4.dp)
                    )
                } else {
                    Icon(
                        Icons.Rounded.LiveTv,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(22.dp)
                    )
                }
            }

            Spacer(Modifier.width(12.dp))

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(
                    text = channel.name,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Row(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = channel.groupTitle,
                        fontSize = 12.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (!sourceBadge.isNullOrBlank()) {
                        Surface(
                            shape = CircleShape,
                            color = MaterialTheme.colorScheme.primary.copy(alpha = 0.11f)
                        ) {
                            Text(
                                text = sourceBadge,
                                fontSize = 10.5.sp,
                                fontWeight = FontWeight.Medium,
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.padding(horizontal = 7.dp, vertical = 1.5.dp)
                            )
                        }
                    }
                    if (channel.alternatives.isNotEmpty()) {
                        Surface(
                            shape = CircleShape,
                            color = MaterialTheme.colorScheme.primary.copy(alpha = 0.11f)
                        ) {
                            Text(
                                text = "${channel.alternatives.size + 1} 源",
                                fontSize = 10.5.sp,
                                fontWeight = FontWeight.Medium,
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.padding(horizontal = 7.dp, vertical = 1.5.dp)
                            )
                        }
                    }
                }
            }

            IconButton(
                onClick = onToggleFavorite,
                modifier = Modifier.size(36.dp)
            ) {
                Icon(
                    imageVector = if (channel.isFavorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                    contentDescription = "收藏",
                    tint = if (channel.isFavorite) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.65f),
                    modifier = Modifier.size(20.dp)
                )
            }
            Spacer(Modifier.width(4.dp))
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    Icons.Rounded.PlayArrow,
                    contentDescription = "播放",
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(19.dp)
                )
            }
        }
    }
}

@Composable
fun AddSubscriptionDialog(
    onDismiss: () -> Unit,
    onConfirmRemote: (title: String, url: String, userAgent: String, user: String, pass: String) -> Unit,
    onConfirmLocal: (fileName: String, content: String, userAgent: String) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var title by remember { mutableStateOf("") }
    var url by remember { mutableStateOf("") }
    var userAgent by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var localErr by remember { mutableStateOf<String?>(null) }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    var name = "local.m3u"
                    context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0 && cursor.moveToFirst()) name = cursor.getString(idx) ?: name
                    }
                    val content = context.contentResolver.openInputStream(uri)
                        ?.bufferedReader()
                        ?.use { it.readText() }
                        .orEmpty()
                    if (content.isBlank()) error("文件内容为空")
                    name to content
                }
            }.onSuccess { (name, content) ->
                onConfirmLocal(name, content, userAgent)
            }.onFailure { err ->
                localErr = err.message ?: "读取文件失败"
            }
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        shape = RoundedCornerShape(26.dp),
        title = { Text("添加直播订阅", fontWeight = FontWeight.Bold) },
        text = {
            Column(
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.verticalScroll(rememberScrollState())
            ) {
                OutlinedButton(
                    onClick = { filePicker.launch(arrayOf("*/*")) },
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Rounded.FolderOpen, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("从手机选择本地 .m3u / .txt 文件")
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
                    label = { Text("远程订阅地址（m3u / m3u8 / txt）") },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = userAgent,
                    onValueChange = { userAgent = it },
                    label = { Text("User-Agent（如 qqlive，用于拉取与播放）") },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = username,
                        onValueChange = { username = it },
                        label = { Text("用户名") },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier.weight(1f)
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text("密码") },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = url.isNotBlank(),
                onClick = { onConfirmRemote(title, url, userAgent, username, password) }
            ) { Text("导入链接") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}

@Composable
fun EditSubscriptionDialog(
    subscription: Subscription,
    onDismiss: () -> Unit,
    onSave: (title: String, url: String, userAgent: String, user: String, pass: String, refreshNow: Boolean) -> Unit
) {
    var title by remember(subscription.id) { mutableStateOf(subscription.title) }
    var url by remember(subscription.id) { mutableStateOf(subscription.url) }
    var userAgent by remember(subscription.id) { mutableStateOf(subscription.userAgent) }
    var username by remember(subscription.id) { mutableStateOf(subscription.username) }
    var password by remember(subscription.id) { mutableStateOf(subscription.password) }

    AlertDialog(
        onDismissRequest = onDismiss,
        shape = RoundedCornerShape(26.dp),
        title = { Text("编辑直播订阅", fontWeight = FontWeight.Bold) },
        text = {
            Column(
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.verticalScroll(rememberScrollState())
            ) {
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    label = { Text("订阅名称") },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = url,
                    onValueChange = { url = it },
                    label = { Text("订阅地址") },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = userAgent,
                    onValueChange = { userAgent = it },
                    label = { Text("User-Agent（如 qqlive，拉取和播放均生效）") },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth()
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = username,
                        onValueChange = { username = it },
                        label = { Text("用户名") },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier.weight(1f)
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text("密码") },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        },
        confirmButton = {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (!url.startsWith("local://")) {
                    TextButton(
                        enabled = url.isNotBlank(),
                        onClick = { onSave(title, url, userAgent, username, password, true) }
                    ) { Text("保存并刷新") }
                }
                TextButton(
                    enabled = url.isNotBlank(),
                    onClick = { onSave(title, url, userAgent, username, password, false) }
                ) { Text("保存") }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}
