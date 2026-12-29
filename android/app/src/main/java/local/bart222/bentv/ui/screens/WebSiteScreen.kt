package local.bart222.bentv.ui.screens

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.net.Uri
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.material3.Surface
import kotlinx.coroutines.delay
import local.bart222.bentv.data.BentvState
import local.bart222.bentv.data.BentvStore
import local.bart222.bentv.data.PlayerRequest
import local.bart222.bentv.data.WebHomeBridge
import local.bart222.bentv.data.WebSite
import local.bart222.bentv.ui.theme.AccentBlue
import local.bart222.bentv.ui.theme.AccentSlate
import local.bart222.bentv.ui.theme.BentvCard
import local.bart222.bentv.ui.theme.BentvPageHeader
import local.bart222.bentv.ui.theme.CircleIconButton
import local.bart222.bentv.ui.theme.SoftEmptyState
import local.bart222.bentv.ui.theme.TintedIconBadge
import local.bart222.bentv.ui.theme.bentvBottomBarInsetPadding

@Composable
fun WebSiteScreen(
    state: BentvState,
    store: BentvStore,
    onPlay: (PlayerRequest) -> Unit
) {
    var activeSite by remember { mutableStateOf<WebSite?>(null) }
    var showAddDialog by remember { mutableStateOf(false) }
    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var loadProgress by remember(activeSite?.id) { mutableIntStateOf(0) }

    BackHandler(enabled = activeSite != null) {
        val wv = webViewRef
        if (wv != null && wv.canGoBack()) {
            wv.goBack()
        } else {
            activeSite = null
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
    ) {
        if (activeSite == null) {
            BentvPageHeader(
                title = "网站",
                subtitle = if (state.webSites.isNotEmpty()) "${state.webSites.size} 个书签" else null,
                actions = {
                    CircleIconButton(
                        icon = Icons.Rounded.Add,
                        contentDescription = "添加网站",
                        tint = MaterialTheme.colorScheme.primary,
                        onClick = { showAddDialog = true }
                    )
                }
            )
        } else {
            BentvPageHeader(
                title = activeSite?.name.orEmpty(),
                leading = {
                    CircleIconButton(
                        icon = Icons.Rounded.Close,
                        contentDescription = "返回列表",
                        onClick = { activeSite = null }
                    )
                },
                actions = {
                    CircleIconButton(
                        icon = Icons.AutoMirrored.Rounded.ArrowBack,
                        contentDescription = "后退",
                        onClick = { webViewRef?.takeIf { it.canGoBack() }?.goBack() }
                    )
                    CircleIconButton(
                        icon = Icons.AutoMirrored.Rounded.ArrowForward,
                        contentDescription = "前进",
                        onClick = { webViewRef?.takeIf { it.canGoForward() }?.goForward() }
                    )
                    CircleIconButton(
                        icon = Icons.Rounded.Refresh,
                        contentDescription = "刷新",
                        onClick = { webViewRef?.reload() }
                    )
                }
            )
            if (loadProgress in 1..99) {
                LinearProgressIndicator(
                    progress = { loadProgress / 100f },
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(2.5.dp)
                )
            }
        }

        val current = activeSite
        if (current != null) {
            EmbeddedWebView(
                site = current,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(bottom = 84.dp),
                onWebViewReady = { webViewRef = it },
                onProgressChanged = { loadProgress = it },
                onInterceptMedia = { mediaUrl, title, headers ->
                    val req = store.recordVodOrWebPlayed(
                        title = title.ifBlank { current.name },
                        url = mediaUrl,
                        sourceLabel = "网站·${current.name}",
                        headers = headers
                    )
                    onPlay(req)
                }
            )
        } else if (state.webSites.isEmpty()) {
            Box(
                modifier = Modifier.weight(1f).fillMaxWidth(),
                contentAlignment = Alignment.Center
            ) {
                SoftEmptyState(
                    icon = Icons.Rounded.Public,
                    title = "还没有网站源",
                    subtitle = "添加聚合影视网页，支持拦截 m3u8 / mp4 直连原生播放器播放",
                    actionLabel = "添加网站",
                    onAction = { showAddDialog = true }
                )
            }
        } else {
            LazyColumn(
                contentPadding = PaddingValues(
                    start = 18.dp,
                    end = 18.dp,
                    top = 4.dp,
                    bottom = bentvBottomBarInsetPadding(extra = 10.dp)
                ),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.weight(1f).fillMaxWidth()
            ) {
                items(state.webSites, key = { it.id }) { site ->
                    BentvCard(
                        cornerRadius = 22.dp,
                        onClick = if (site.enabled) ({ activeSite = site }) else null
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            TintedIconBadge(
                                icon = Icons.Rounded.Public,
                                tint = if (site.enabled) AccentBlue else AccentSlate,
                                size = 40.dp
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    site.name,
                                    fontSize = 15.sp,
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
                                    contentDescription = "删除",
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

    if (showAddDialog) {
        var name by remember { mutableStateOf("") }
        var url by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { showAddDialog = false },
            shape = RoundedCornerShape(26.dp),
            title = { Text("添加网站", fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(
                        value = name,
                        onValueChange = { name = it },
                        label = { Text("名称") },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = url,
                        onValueChange = { url = it },
                        label = { Text("网址（https://…）") },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = url.isNotBlank(),
                    onClick = {
                        store.addWebSite(name, url)
                        showAddDialog = false
                    }
                ) { Text("添加") }
            },
            dismissButton = {
                TextButton(onClick = { showAddDialog = false }) { Text("取消") }
            }
        )
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun EmbeddedWebView(
    site: WebSite,
    modifier: Modifier = Modifier,
    onWebViewReady: (WebView) -> Unit,
    onProgressChanged: (Int) -> Unit = {},
    onInterceptMedia: (url: String, title: String, headers: Map<String, String>) -> Unit
) {
    var bridgeRef by remember(site.id) { mutableStateOf<WebHomeBridge?>(null) }
    var cfChallengeUrl by remember(site.id) { mutableStateOf<String?>(null) }
    var cfChallengeCallback by remember(site.id) { mutableStateOf<((Boolean, String?) -> Unit)?>(null) }

    fun finishChallenge(passed: Boolean, html: String? = null) {
        val cb = cfChallengeCallback
        cfChallengeCallback = null
        cfChallengeUrl = null
        runCatching { CookieManager.getInstance().flush() }
        cb?.invoke(passed, html)
    }

    var embeddedWebViewRef by remember(site.id) { mutableStateOf<WebView?>(null) }

    DisposableEffect(site.id) {
        onDispose {
            cfChallengeCallback?.invoke(false, null)
            cfChallengeCallback = null
            cfChallengeUrl = null
            bridgeRef?.destroy()
            bridgeRef = null
            embeddedWebViewRef?.let { wv ->
                runCatching {
                    wv.removeJavascriptInterface("_bentvFmBridge")
                    wv.stopLoading()
                    wv.removeAllViews()
                    wv.destroy()
                }
            }
            embeddedWebViewRef = null
        }
    }

    AndroidView(
        factory = { ctx ->
            WebView(ctx).apply {
                embeddedWebViewRef = this
                CookieManager.getInstance().setAcceptCookie(true)
                CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                settings.mediaPlaybackRequiresUserGesture = false
                webChromeClient = object : WebChromeClient() {
                    override fun onProgressChanged(view: WebView?, newProgress: Int) {
                        super.onProgressChanged(view, newProgress)
                        onProgressChanged(newProgress)
                    }
                }

                val bridge = WebHomeBridge(
                    context = ctx,
                    webView = this,
                    siteName = site.name,
                    siteUrl = site.url,
                    onPlay = onInterceptMedia,
                    onCloudflareChallenge = { url, onResolved ->
                        cfChallengeCallback = onResolved
                        cfChallengeUrl = url
                    }
                )
                bridgeRef = bridge
                addJavascriptInterface(bridge, "_bentvFmBridge")

                webViewClient = object : WebViewClient() {
                    override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                        super.onPageStarted(view, url, favicon)
                        bridge.injectSdk(dispatchReadyEventOnlyIfExists = false)
                    }

                    override fun onPageFinished(view: WebView?, url: String?) {
                        super.onPageFinished(view, url)
                        bridge.injectSdk(dispatchReadyEventOnlyIfExists = true)
                    }

                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?
                    ): WebResourceResponse? {
                        if (request != null) {
                            bridge.handleNativeResourceRequest(request)?.let { return it }
                        }
                        return super.shouldInterceptRequest(view, request)
                    }

                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                        val uri = request?.url ?: return false
                        val u = uri.toString()
                        val path = uri.path?.lowercase().orEmpty()
                        if (path.endsWith(".m3u8") || path.endsWith(".mp4") || path.endsWith(".flv")) {
                            onInterceptMedia(u, site.name, emptyMap())
                            return true
                        }
                        return false
                    }
                }
                loadUrl(site.url)
                onWebViewReady(this)
            }
        },
        modifier = modifier
    )

    cfChallengeUrl?.let { targetUrl ->
        CloudflareChallengeDialog(
            url = targetUrl,
            onCompleted = { html -> finishChallenge(true, html) },
            onDismiss = { finishChallenge(false, null) }
        )
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun CloudflareChallengeDialog(
    url: String,
    onCompleted: (String?) -> Unit,
    onDismiss: () -> Unit
) {
    val host = remember(url) { Uri.parse(url).host.orEmpty().ifBlank { url } }
    val initialClearance = remember(url) { extractCfClearance(url) }
    var finished by remember(url) { mutableStateOf(false) }
    var challengeWebViewRef by remember(url) { mutableStateOf<WebView?>(null) }

    DisposableEffect(url) {
        onDispose {
            challengeWebViewRef?.let { wv ->
                runCatching {
                    wv.stopLoading()
                    wv.removeAllViews()
                    wv.destroy()
                }
            }
            challengeWebViewRef = null
        }
    }

    fun completeWithCapturedHtml() {
        if (finished) return
        finished = true
        val wv = challengeWebViewRef
        if (wv == null) {
            onCompleted(null)
            return
        }
        wv.evaluateJavascript("(function(){return document.documentElement ? document.documentElement.outerHTML : '';})()") { raw ->
            val html = runCatching {
                if (raw.isNullOrBlank() || raw == "null") null
                else org.json.JSONArray("[$raw]").getString(0)
            }.getOrNull()
            onCompleted(html)
        }
    }

    fun checkIfPagePassed(wv: WebView?) {
        if (finished || wv == null) return
        val probe = """
            (function(){
              var t = (document.title || '').toLowerCase();
              var b = (document.body ? (document.body.innerText || '') : '');
              var bl = b.toLowerCase();
              var isCf = t.indexOf('just a moment') >= 0 ||
                t.indexOf('attention required') >= 0 ||
                t.indexOf('请稍候') >= 0 ||
                bl.indexOf('checking your browser') >= 0 ||
                bl.indexOf('verify you are human') >= 0 ||
                bl.indexOf('enable javascript and cookies') >= 0;
              return (!isCf && b.trim().length > 200) ? 'PASS' : 'WAIT';
            })();
        """.trimIndent()
        wv.evaluateJavascript(probe) { result ->
            if (!finished && result != null && result.contains("PASS")) {
                completeWithCapturedHtml()
            }
        }
    }

    LaunchedEffect(url) {
        while (!finished) {
            delay(800L)
            val currentClearance = extractCfClearance(url)
            if (currentClearance != null && currentClearance != initialClearance) {
                delay(300L)
                completeWithCapturedHtml()
            } else {
                checkIfPagePassed(challengeWebViewRef)
            }
        }
    }

    Dialog(
        onDismissRequest = {
            if (!finished) {
                finished = true
                onDismiss()
            }
        },
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 12.dp, vertical = 28.dp),
            shape = RoundedCornerShape(24.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(modifier = Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 10.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    IconButton(
                        onClick = {
                            if (!finished) {
                                finished = true
                                onDismiss()
                            }
                        }
                    ) {
                        Icon(Icons.Rounded.Close, contentDescription = "关闭")
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "安全验证 · $host",
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = "验证通过后自动返回",
                            fontSize = 12.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    TextButton(onClick = { completeWithCapturedHtml() }) {
                        Text("已完成", maxLines = 1)
                    }
                }

                AndroidView(
                    factory = { ctx ->
                        WebView(ctx).apply {
                            challengeWebViewRef = this
                            CookieManager.getInstance().setAcceptCookie(true)
                            CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                            settings.javaScriptEnabled = true
                            settings.domStorageEnabled = true
                            settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                            webChromeClient = WebChromeClient()
                            webViewClient = object : WebViewClient() {
                                override fun shouldInterceptRequest(
                                    view: WebView?,
                                    request: WebResourceRequest?
                                ): WebResourceResponse? {
                                    // 验证弹窗内仅放行当前站点主域与 Cloudflare 验证资源，屏蔽所有无关第三方广告/浮窗
                                    if (request != null && !request.isForMainFrame && !isAllowedChallengeHost(request.url, host)) {
                                        return WebResourceResponse(
                                            "text/plain",
                                            "utf-8",
                                            java.io.ByteArrayInputStream(ByteArray(0))
                                        )
                                    }
                                    return super.shouldInterceptRequest(view, request)
                                }

                                override fun onPageFinished(view: WebView?, loadedUrl: String?) {
                                    super.onPageFinished(view, loadedUrl)
                                    val checkUrl = loadedUrl ?: url
                                    val currentClearance = extractCfClearance(checkUrl)
                                    if (!finished && currentClearance != null && currentClearance != initialClearance) {
                                        completeWithCapturedHtml()
                                    } else {
                                        checkIfPagePassed(view)
                                    }
                                }
                            }
                            loadUrl(url)
                        }
                    },
                    modifier = Modifier.weight(1f).fillMaxWidth()
                )
            }
        }
    }
}

private fun isAllowedChallengeHost(uri: Uri?, primaryHost: String): Boolean {
    val reqHost = uri?.host?.lowercase().orEmpty()
    if (reqHost.isEmpty()) return true
    val target = primaryHost.lowercase()
    val baseDomain = target.split('.').takeLast(2).joinToString(".")
    return reqHost == target ||
        reqHost.endsWith(".$baseDomain") ||
        reqHost == baseDomain ||
        reqHost.endsWith("cloudflare.com") ||
        reqHost.endsWith("cloudflareinsights.com") ||
        reqHost.endsWith("gstatic.com") ||
        reqHost.endsWith("googleapis.com")
}

private fun extractCfClearance(url: String): String? {
    val raw = runCatching { CookieManager.getInstance().getCookie(url) }.getOrNull() ?: return null
    return raw.split(';')
        .map { it.trim() }
        .firstOrNull { it.startsWith("cf_clearance=") }
}
