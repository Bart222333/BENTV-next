package local.bart222.bentv

import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import local.bart222.bentv.data.BentvStore
import local.bart222.bentv.data.PlayerRequest
import local.bart222.bentv.data.VodFavorite
import local.bart222.bentv.ui.screens.LibraryScreen
import local.bart222.bentv.ui.screens.LiveScreen
import local.bart222.bentv.ui.screens.PlayerScreen
import local.bart222.bentv.ui.screens.SettingsScreen
import local.bart222.bentv.ui.screens.VodScreen
import local.bart222.bentv.ui.screens.WebSiteScreen
import local.bart222.bentv.ui.screens.launchExternalPlayer
import local.bart222.bentv.ui.theme.BentvGlassSurface
import local.bart222.bentv.ui.theme.BentvTheme

enum class AppTab(val label: String, val icon: ImageVector) {
    VOD("点播", Icons.Rounded.Movie),
    LIVE("直播", Icons.Rounded.LiveTv),
    WEB("网站", Icons.Rounded.Public),
    LIBRARY("收藏", Icons.Rounded.Favorite),
    SETTINGS("设置", Icons.Rounded.Settings)
}

class MainActivity : ComponentActivity() {
    private lateinit var store: BentvStore

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        store = BentvStore(applicationContext)

        setContent {
            BentvTheme {
                BentvAppRoot(store = store)
            }
        }
    }
}

@Composable
private fun BentvAppRoot(store: BentvStore) {
    val context = LocalContext.current
    val state by store.state.collectAsState()
    var activeTab by remember { mutableStateOf(AppTab.LIVE) }
    var activePlayer by remember { mutableStateOf<PlayerRequest?>(null) }
    var pendingVodFavorite by remember { mutableStateOf<VodFavorite?>(null) }

    val handlePlay: (PlayerRequest) -> Unit = { request ->
        if (state.settings.useExternalPlayer) {
            val launched = launchExternalPlayer(
                context = context,
                title = request.title,
                url = request.url,
                headers = request.headers,
                defaultUserAgent = state.settings.defaultUserAgent
            )
            if (!launched) {
                Toast.makeText(context, "未找到外部播放器，已回退至内置播放器", Toast.LENGTH_SHORT).show()
                activePlayer = request
            }
        } else {
            activePlayer = request
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
    ) {
        // 内容通栏铺到底部，海报与频道列表直接从悬浮玻璃底栏下方滚过
        Crossfade(
            targetState = activeTab,
            animationSpec = tween(durationMillis = 180),
            label = "tab_crossfade",
            modifier = Modifier.fillMaxSize()
        ) { tab ->
            when (tab) {
                AppTab.VOD -> VodScreen(
                    state = state,
                    store = store,
                    onPlay = handlePlay,
                    pendingFavorite = pendingVodFavorite,
                    onConsumePendingFavorite = { pendingVodFavorite = null }
                )
                AppTab.LIVE -> LiveScreen(state = state, store = store, onPlay = handlePlay)
                AppTab.WEB -> WebSiteScreen(state = state, store = store, onPlay = handlePlay)
                AppTab.LIBRARY -> LibraryScreen(
                    state = state,
                    store = store,
                    onPlay = handlePlay,
                    onOpenVodFavorite = { fav ->
                        pendingVodFavorite = fav
                        activeTab = AppTab.VOD
                    }
                )
                AppTab.SETTINGS -> SettingsScreen(state = state, store = store)
            }
        }

        // 悬浮 Liquid Glass 底栏
        FloatingBottomBar(
            activeTab = activeTab,
            onSelect = { activeTab = it },
            modifier = Modifier.align(Alignment.BottomCenter)
        )

        // 全屏播放器叠层（返回键关闭播放器）
        activePlayer?.let { request ->
            BackHandler { activePlayer = null }
            PlayerScreen(
                request = request,
                settings = state.settings,
                onClose = { activePlayer = null }
            )
        }
    }
}

@Composable
private fun FloatingBottomBar(
    activeTab: AppTab,
    onSelect: (AppTab) -> Unit,
    modifier: Modifier = Modifier
) {
    Box(
        modifier = modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(horizontal = 18.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center
    ) {
        BentvGlassSurface(
            shape = RoundedCornerShape(28.dp),
            shadowElevation = 12.dp,
            modifier = Modifier.fillMaxWidth()
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 6.dp, vertical = 5.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.CenterVertically
            ) {
                AppTab.entries.forEach { tab ->
                    val selected = tab == activeTab
                    val pillColor by animateColorAsState(
                        targetValue = if (selected) {
                            MaterialTheme.colorScheme.primary.copy(alpha = 0.16f)
                        } else {
                            Color.Transparent
                        },
                        label = "nav_pill"
                    )
                    val contentColor by animateColorAsState(
                        targetValue = if (selected) {
                            MaterialTheme.colorScheme.primary
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        label = "nav_tint"
                    )
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(22.dp))
                            .background(pillColor)
                            .clickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = null,
                                onClick = { onSelect(tab) }
                            )
                            .padding(vertical = 6.dp)
                    ) {
                        Icon(
                            imageVector = tab.icon,
                            contentDescription = tab.label,
                            tint = contentColor,
                            modifier = Modifier.size(21.dp)
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = tab.label,
                            fontSize = 11.sp,
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                            color = contentColor,
                            maxLines = 1
                        )
                    }
                }
            }
        }
    }
}
