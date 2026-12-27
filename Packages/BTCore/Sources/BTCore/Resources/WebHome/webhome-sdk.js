window.flutter_inappwebview={callHandler:function(name,msg){window.webkit.messageHandlers.fm.postMessage(msg);}};
(function () {
  var resourceOrigin = 'native-resource://local';
  // 消息转发器：优先走 flutter_inappwebview 桥（macOS WKWebView），
  // 否则回退 Windows WebView2 的 window.chrome.webview.postMessage。
  function post(method, payload, withPromise) {
    var id = '__fq' + (Date.now() * 1000 + Math.floor(Math.random() * 1000));
    var msg = { id: id, method: method, payload: payload || {} };
    if (!withPromise) {
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) window.flutter_inappwebview.callHandler('fm', msg);
      else window.chrome.webview.postMessage(msg);
      return undefined;
    }
    return new Promise(function (resolve, reject) {
      var native = window.fongmiNative = window.fongmiNative || { _res: {} };
      native._res[id] = { resolve: resolve, reject: reject };
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) window.flutter_inappwebview.callHandler('fm', msg);
      else window.chrome.webview.postMessage(msg);
      setTimeout(function () {
        if (!native._res[id]) return;
        delete native._res[id];
        reject(new Error('Native call timeout: ' + method));
      }, 60000);
    });
  }
  function noopResolver() {
    // 无需回程的调用：立即 resolve 空值，避免页面 await 永久挂起。
    return new Promise(function (resolve) { resolve({ code: 0 }); });
  }

  // invoke 协议：与 fongmi SDK 保持一致，调用方 await 其返回的 Promise。
  function fmInvoke(method, payload) { return post(method, payload, true); }

  // 播放器相关
  var player = {
    playUrl: function (url, title, options) {
      return post('player.playUrl', Object.assign({}, options || {}, { url: url, title: title }), true);
    },
    playVod: function (siteKey, vodId, title, pic, options) {
      if (siteKey && typeof siteKey === 'object') return post('player.playVod', siteKey, true);
      return post('player.playVod', Object.assign({}, options || {}, { siteKey: siteKey, vodId: vodId, title: title, pic: pic }), true);
    },
    playVodInline: function (opt) { return post('player.playVodInline', opt || {}, true); },
    preloadArtwork: function (pic, wallPic) { return post('player.preloadArtwork', { pic: pic, wallPic: wallPic }, true); },
    control: function (action) { return post('player.control', { action: action }, true); },
    status: function () { return post('player.status', {}, true); },
    play: function (url, title, options) {
      return post('player.playUrl', Object.assign({}, options || {}, { url: url, title: title }), true);
    }
  };
  var app = {
    search: function (query) { return post('app.search', { query: query }, true); },
    openVod: function (opt) { return post('app.openVod', opt || {}, true); },
    openLive: function () { return post('app.openLive', {}, true); },
    openKeep: function () { return post('app.openKeep', {}, true); },
    openSetting: function () { return post('app.openSetting', {}, true); },
    history: function () { return post('app.history', {}, true); }
  };
  var nav = {
    back: function () { return post('navigation.back', {}, true); },
    reload: function () { return post('navigation.reload', {}, true); }
  };
  var cache = {
    set: function (k, v, rule) { return post('cache.set', { k: k, v: v, rule: rule || '' }, true); },
    get: function (k, rule) { return post('cache.get', { k: k, rule: rule || '' }, true); },
    del: function (k, rule) { return post('cache.del', { k: k, rule: rule || '' }, true); },
    clear: function (rule) { return post('cache.clear', { rule: rule || '' }, true); }
  };
  var net = {
    request: function (url, opt) {
      if (url && typeof url === 'object') return post('net.request', url, true);
      return post('net.request', Object.assign({}, opt || {}, { url: url }), true);
    },
    resourceUrl: function (url, options) { return fmRes(url, options); }
  };
  // ---- WebHTV 函数式接口：页面以 fm.req(url,opt) / fm.config() 等形态调用 ----
  // 对齐 HomeWebController.getSdk() 的 window.fm 定义，函数式与对象式并存。
  function fmReq(url, opt) {
    return post('net.request', Object.assign({}, opt || {}, { url: url }), true);
  }
  // 同步返回本地资源网关地址；网关为图片、DASH 分片注入页面指定的请求头。
  function fmRes(url, options) {
    if (!resourceOrigin || !url) return url;
    var out = resourceOrigin + '/webResource?url=' + encodeURIComponent(url);
    options = options || {};
    if (options.headers) out += '&headers=' + encodeURIComponent(JSON.stringify(options.headers));
    if (options.credentials === 'include') out += '&credentials=include';
    return out;
  }
  // config：函数式，返回 {id,url,desc,driveCheck}（Dart _configInfo 已给出）；同时挂 .info 兼容对象式调用。
  function fmConfig() { return post('config.info', {}, true); }
  fmConfig.info = fmConfig;
  function fmSearch(keyword) { return post('app.search', { query: keyword }, true); }
  function fmBack() { return post('navigation.back', {}, true); }
  function fmReload() { return post('navigation.reload', {}, true); }
  var fmPan = { play: function (payload) { return post('pan.play', payload || {}, true); } };
  fmPan.check = function (items) { return post('pan.check', { items: items || [] }, true); };
  var fmUi = {
    setChrome: function (options) { return post('ui.setChrome', options || {}, true); },
    setToolbar: function (visible) { return post('ui.setToolbar', { visible: visible !== false }, true); },
    restoreChrome: function () { return post('ui.restoreChrome', {}, true); },
    getViewport: function () { return post('ui.getViewport', {}, true); }
  };
  var fmExt = {
    info: function () { return post('ext.info', {}, true); },
    log: function (message, data) { return post('ext.log', { message: message, data: data }, true); },
    toast: function (message) { return post('ext.toast', { message: message }, true); }
  };
  var config = { info: fmConfig };
  var site = { info: function () { return post('site.info', {}, true); } };
  var device = { info: function () { return post('device.info', {}, true); } };
  var ext = { info: function () { return post('ext.info', {}, true); } };
  var history = { list: function () { return post('app.history', {}, true); } };
  function fmHistory() { return post('app.history', {}, true); }
  fmHistory.list = fmHistory;

  window.fm = {
    invoke: fmInvoke,
    player: player,
    net: net,
    app: app,
    navigation: nav,
    cache: cache,
    config: config,
    site: site,
    device: device,
    history: history,
    // WebHTV 函数式别名
    req: fmReq,
    res: fmRes,
    play: player.playUrl,
    vod: player.playVod,
    vodInline: player.playVodInline,
    search: fmSearch,
    config_info: fmConfig,
    pan: fmPan,
    ui: fmUi,
    ext: fmExt,
    back: fmBack,
    reload: fmReload,
    history_list: fmHistory
  };
  window.fm.preloadArtwork = player.preloadArtwork;
  window.fm.ctrl = player.control;
  window.fm.stat = player.status;
  window.fm.openVod = app.openVod;
  window.fm.openLive = app.openLive;
  window.fm.openKeep = app.openKeep;
  window.fm.openSetting = app.openSetting;
  // 函数式入口也直接可用：fm.config() / fm.site() / fm.device() / fm.history()。
  window.fm.config = fmConfig;
  window.fm.site = site.info;
  window.fm.device = device.info;
  window.fm.history = fmHistory;
  window.fm.cache = cache;
  window.fongmi = window.fm;
  window.webhome = window.fm;

  // 兼容部分站调用 window.fm.net.request 无 Promise 形态。
  if (!window.fm.net.request) window.fm.net.request = net.request;
  if (!window.fm.player.playUrl) window.fm.player.playUrl = player.playUrl;
  // 页面等待的桥就绪事件（对齐 webhtv getSdk 的 CustomEvent('fmsdk')）。
  try {
    if (window.document && window.document.documentElement) window.document.documentElement.classList.add('fm-native');
    if (window.CustomEvent) window.dispatchEvent(new CustomEvent('fmsdk'));
  } catch (e) {}
})();
