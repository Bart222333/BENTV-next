package local.bart222.bentv.ui.screens

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.DeleteSweep
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import local.bart222.bentv.data.BentvState
import local.bart222.bentv.data.BentvStore
import local.bart222.bentv.data.PlayerRequest
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import local.bart222.bentv.data.VodFavorite
import local.bart222.bentv.ui.theme.BentvCard
import local.bart222.bentv.ui.theme.BentvPageHeader
import local.bart222.bentv.ui.theme.CircleIconButton
import local.bart222.bentv.ui.theme.SoftEmptyState
import local.bart222.bentv.ui.theme.SoftSegmentedControl
import local.bart222.bentv.ui.theme.bentvBottomBarInsetPadding

@Composable
fun LibraryScreen(
    state: BentvState,
    store: BentvStore,
    onPlay: (PlayerRequest) -> Unit,
    onOpenVodFavorite: (VodFavorite) -> Unit = {}
) {
    var tabIndex by remember { mutableIntStateOf(0) }
    val favChannels = remember(state.channels) { state.channels.filter { it.isFavorite } }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
    ) {
        BentvPageHeader(
            title = "收藏与记录",
            actions = {
                if (tabIndex == 1 && state.playRecords.isNotEmpty()) {
                    CircleIconButton(
                        icon = Icons.Rounded.DeleteSweep,
                        contentDescription = "清空记录",
                        onClick = { store.clearPlayRecords() }
                    )
                }
            }
        )

        SoftSegmentedControl(
            options = listOf("收藏", "最近播放"),
            selectedIndex = tabIndex,
            onSelect = { tabIndex = it },
            modifier = Modifier.padding(horizontal = 18.dp, vertical = 4.dp)
        )

        Spacer(Modifier.height(6.dp))

        Crossfade(
            targetState = tabIndex,
            animationSpec = tween(160),
            modifier = Modifier.weight(1f).fillMaxWidth(),
            label = "library_tab"
        ) { currentTab ->
            if (currentTab == 0) {
                if (state.vodFavorites.isEmpty() && favChannels.isEmpty()) {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        SoftEmptyState(
                            icon = Icons.Rounded.Favorite,
                            title = "还没有收藏",
                            subtitle = "在直播频道或点播影片中点击爱心，即可快速收藏到这里"
                        )
                    }
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(
                            start = 18.dp,
                            end = 18.dp,
                            top = 6.dp,
                            bottom = bentvBottomBarInsetPadding(extra = 10.dp)
                        ),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize()
                    ) {
                        if (state.vodFavorites.isNotEmpty()) {
                            item {
                                Text(
                                    "点播收藏 (${state.vodFavorites.size})",
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(start = 4.dp)
                                )
                            }
                            items(state.vodFavorites.chunked(3)) { row ->
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    row.forEach { fav ->
                                        Column(
                                            modifier = Modifier
                                                .weight(1f)
                                                .clip(RoundedCornerShape(16.dp))
                                                .clickable { onOpenVodFavorite(fav) }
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
                                                    if (fav.picUrl.isNotBlank()) {
                                                        AsyncImage(
                                                            model = fav.picUrl,
                                                            contentDescription = fav.title,
                                                            contentScale = ContentScale.Crop,
                                                            modifier = Modifier.fillMaxSize()
                                                        )
                                                    }
                                                    Box(
                                                        contentAlignment = Alignment.Center,
                                                        modifier = Modifier
                                                            .align(Alignment.TopEnd)
                                                            .padding(5.dp)
                                                            .size(26.dp)
                                                            .clip(CircleShape)
                                                            .background(Color.Black.copy(alpha = 0.48f))
                                                            .clickable {
                                                                store.toggleVodFavorite(
                                                                    title = fav.title,
                                                                    picUrl = fav.picUrl,
                                                                    remarks = fav.remarks,
                                                                    siteName = fav.siteName,
                                                                    siteApi = fav.siteApi,
                                                                    vodId = fav.vodId
                                                                )
                                                            }
                                                    ) {
                                                        Icon(
                                                            imageVector = Icons.Rounded.Favorite,
                                                            contentDescription = "取消收藏",
                                                            tint = MaterialTheme.colorScheme.primary,
                                                            modifier = Modifier.size(14.dp)
                                                        )
                                                    }
                                                    if (fav.siteName.isNotBlank()) {
                                                        Text(
                                                            text = fav.siteName,
                                                            color = Color.White,
                                                            fontSize = 10.sp,
                                                            modifier = Modifier
                                                                .align(Alignment.BottomEnd)
                                                                .padding(5.dp)
                                                                .background(Color.Black.copy(alpha = 0.62f), RoundedCornerShape(7.dp))
                                                                .padding(horizontal = 6.dp, vertical = 2.dp)
                                                        )
                                                    }
                                                }
                                            }
                                            Spacer(Modifier.height(5.dp))
                                            Text(
                                                fav.title,
                                                fontSize = 12.5.sp,
                                                fontWeight = FontWeight.Medium,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                        }
                                    }
                                    repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                                }
                            }
                        }

                        if (favChannels.isNotEmpty()) {
                            item {
                                Text(
                                    "直播频道 (${favChannels.size})",
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(start = 4.dp, top = 4.dp)
                                )
                            }
                            items(favChannels, key = { it.id }) { ch ->
                                ChannelCardRow(
                                    channel = ch,
                                    onPlay = { onPlay(store.recordChannelPlayed(ch)) },
                                    onToggleFavorite = { store.toggleChannelFavorite(ch.id) }
                                )
                            }
                        }
                    }
                }
            } else {
                if (state.playRecords.isEmpty()) {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        SoftEmptyState(
                            icon = Icons.Rounded.History,
                            title = "还没有播放记录",
                            subtitle = "你播放过的直播频道和点播影片会自动记录在这里"
                        )
                    }
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(
                            start = 18.dp,
                            end = 18.dp,
                            top = 6.dp,
                            bottom = bentvBottomBarInsetPadding(extra = 10.dp)
                        ),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier.fillMaxSize()
                    ) {
                        items(state.playRecords, key = { it.id }) { record ->
                            BentvCard(
                                cornerRadius = 22.dp,
                                onClick = {
                                    onPlay(
                                        PlayerRequest(
                                            title = record.title,
                                            url = record.url,
                                            headers = record.headers,
                                            alternatives = record.alternatives,
                                            isLive = record.isLive
                                        )
                                    )
                                }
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
                                        if (record.picUrl.isNotBlank()) {
                                            AsyncImage(
                                                model = record.picUrl,
                                                contentDescription = record.title,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize()
                                            )
                                        } else {
                                            Icon(
                                                if (record.isLive) Icons.Rounded.LiveTv else Icons.Rounded.PlayCircle,
                                                contentDescription = null,
                                                tint = MaterialTheme.colorScheme.primary,
                                                modifier = Modifier.size(22.dp)
                                            )
                                        }
                                    }
                                    Spacer(Modifier.width(12.dp))
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(
                                            record.title,
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                        Text(
                                            "${if (record.isLive) "直播" else "点播"} · ${record.sourceLabel}",
                                            fontSize = 12.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            maxLines = 1
                                        )
                                    }
                                    IconButton(
                                        onClick = { store.deletePlayRecord(record.id) },
                                        modifier = Modifier.size(34.dp)
                                    ) {
                                        Icon(
                                            Icons.Rounded.DeleteOutline,
                                            contentDescription = "删除记录",
                                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                            modifier = Modifier.size(19.dp)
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
