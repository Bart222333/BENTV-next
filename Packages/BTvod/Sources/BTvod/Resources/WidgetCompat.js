// Widget 兼容层（WebHomeTV「Widget」协议站源，如 Pornhub ForwardWidget / Rex 官方模块）。
// 在 FongMi __JS_SPIDER__ 之外提供第三种方言的最小运行时：
// - Widget.http.get/post：复用原生 req 桥（同步返回；JSON 响应自动解析为对象）
// - Widget.tmdb.get：TMDB API v3 封装（api_key 经 globalThis.__tmdbApiKey 注入，
//   来源：设置→高级→TMDB API Key；参照 Arcane「TMDB Key」设置项）
// - Widget.html.load：迷你 cheerio（tag / .class / 多段 [attr] / [attr=val] 选择器，
//   可迭代、可 $(node) 重包——对齐真实 cheerio 的 for...of + $(el) 用法）
(function () {
  function escapeRegExp(text) {
    return String(text).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  }

  function stripEntities(text) {
    return String(text)
      .replace(/&amp;/gi, "&")
      .replace(/&quot;/gi, "\"")
      .replace(/&#39;/gi, "'")
      .replace(/&lt;/gi, "<")
      .replace(/&gt;/gi, ">")
      .replace(/&nbsp;/gi, " ");
  }

  // ---------------------------------------------------------------------------
  // 迷你 cheerio
  // ---------------------------------------------------------------------------

  function parseNodes(root) {
    var nodes = [];
    var pattern = /<([A-Za-z][A-Za-z0-9]*)(\s[^>]*)?>/gi;
    var match;
    while ((match = pattern.exec(root)) !== null) {
      var start = match.index;
      var tagName = match[1].toLowerCase();
      var attrs = match[2] || "";
      var closeIndex = root.indexOf("</" + tagName, start);
      var endIndex = closeIndex > 0 ? closeIndex : Math.min(start + 800, root.length);
      var inner = root.slice(start, endIndex);
      nodes.push({
        tag: tagName,
        attrs: attrs,
        inner: inner,
        text: stripEntities(inner.replace(/<[^>]*>/g, " ")).trim()
      });
    }
    return nodes;
  }

  // 选择器解析：tag? .class? ([name] | [name=val] | [name='val'] | [name="val"])*
  function parseSelector(selector) {
    var rest = String(selector == null ? "" : selector).trim();
    var tag = "";
    var tagMatch = rest.match(/^[A-Za-z][A-Za-z0-9]*/);
    if (tagMatch) {
      tag = tagMatch[0].toLowerCase();
      rest = rest.slice(tagMatch[0].length);
    }
    var cssClass = "";
    var classMatch = rest.match(/^\.([A-Za-z0-9_-]+)/);
    if (classMatch) {
      cssClass = classMatch[1];
      rest = rest.slice(classMatch[0].length);
    }
    var attrs = [];
    while (rest.length > 0) {
      var attrMatch = rest.match(
        /^\[\s*([A-Za-z0-9_:.-]+)\s*(?:=\s*("([^"]*)"|'([^']*)'|([^\]\s]*))\s*)?\]/
      );
      if (!attrMatch) return null;
      var value = attrMatch[3] !== undefined ? attrMatch[3]
        : attrMatch[4] !== undefined ? attrMatch[4]
        : attrMatch[5] !== undefined ? attrMatch[5]
        : null; // null = 仅存在性检查
      attrs.push({ name: attrMatch[1].toLowerCase(), value: value });
      rest = rest.slice(attrMatch[0].length);
    }
    if (!tag && !cssClass && attrs.length === 0) return null;
    return { tag: tag, cssClass: cssClass, attrs: attrs };
  }

  function nodeMatches(parsed, node) {
    if (parsed.tag && node.tag !== parsed.tag) return false;
    if (parsed.cssClass) {
      var classRe = new RegExp(
        "\\bclass\\s*=\\s*[\"'][^\"']*\\b" + escapeRegExp(parsed.cssClass) + "\\b[^\"']*[\"']", "i"
      );
      if (!classRe.test(node.attrs)) return false;
    }
    for (var index = 0; index < parsed.attrs.length; index += 1) {
      var clause = parsed.attrs[index];
      var attrRe = new RegExp(
        "\\b" + escapeRegExp(clause.name) + "\\s*=\\s*[\"']([^\"']*)[\"']", "i"
      );
      var found = node.attrs.match(attrRe);
      if (clause.value === null) {
        if (!found) return false;
      } else if (!found || found[1] !== clause.value) {
        return false;
      }
    }
    return true;
  }

  function wrap(nodes) {
    var result = {
      length: nodes.length,
      text: function () { return nodes.length ? nodes[0].text : ""; },
      html: function () { return nodes.length ? nodes[0].inner : ""; },
      attr: function (name) {
        if (!nodes.length) return null;
        var re = new RegExp("\\b" + escapeRegExp(name) + "\\s*=\\s*[\"']([^\"']*)[\"']", "i");
        var found = nodes[0].attrs.match(re);
        return found ? found[1] : null;
      },
      first: function () { return wrap(nodes.slice(0, 1)); },
      eq: function (index) { return wrap(nodes.slice(index)); },
      find: function (selector) {
        var parsed = parseSelector(selector);
        if (!parsed) return wrap([]);
        var found = [];
        for (var index = 0; index < nodes.length; index += 1) {
          var inner = nodes[index].inner;
          var pattern = /<([A-Za-z][A-Za-z0-9]*)(\s[^>]*)?>/gi;
          var match;
          while ((match = pattern.exec(inner)) !== null) {
            var start = match.index;
            var tagName = match[1].toLowerCase();
            var attrs = match[2] || "";
            var closeIndex = inner.indexOf("</" + tagName, start);
            var endIndex = closeIndex > 0 ? closeIndex : Math.min(start + 800, inner.length);
            var child = {
              tag: tagName,
              attrs: attrs,
              inner: inner.slice(start, endIndex),
              text: stripEntities(inner.slice(start, endIndex).replace(/<[^>]*>/g, " ")).trim()
            };
            if (nodeMatches(parsed, child)) found.push(child);
          }
        }
        return wrap(found);
      },
      // each 回调收节点对象（真实 cheerio 传元素；$(node) 可重包）
      each: function (callback) {
        for (var index = 0; index < nodes.length; index += 1) {
          callback(index, nodes[index]);
        }
        return this;
      }
    };
    // for...of 迭代（rex 官方模块用法：for (const item of $(sel))）
    if (typeof Symbol !== "undefined" && Symbol.iterator) {
      result[Symbol.iterator] = function () {
        var index = 0;
        return {
          next: function () {
            if (index < nodes.length) return { done: false, value: nodes[index++] };
            return { done: true, value: undefined };
          }
        };
      };
    }
    return result;
  }

  function htmlLoad(html) {
    var text = String(html == null ? "" : html);
    var nodes = null;
    // 惰性解析：首次选择器查询才跑 parseNodes。大页面全量解析昂贵
    //（实测 Pornhub 1.5MB 页 ~40s：每标签 indexOf+slice+双正则 的 O(n²)），
    // 而 Pornhub_TuT loadDetail 的 $("h1.title") 被 video_title 短路——
    // 惰性化后该开销归零。
    function ensureNodes() {
      if (nodes === null) nodes = parseNodes(text);
      return nodes;
    }
    return function (input) {
      // $(node) 重包：cheerio 的 $(element) 语义
      if (input && typeof input === "object") {
        if (input.attrs !== undefined) return wrap([input]);
        if (input.length !== undefined && typeof input.text === "function") return input;
        return wrap([]);
      }
      var parsed = parseSelector(input);
      if (!parsed) return wrap([]);
      var all = ensureNodes();
      var found = [];
      for (var index = 0; index < all.length; index += 1) {
        if (nodeMatches(parsed, all[index])) found.push(all[index]);
      }
      return wrap(found);
    };
  }

  // ---------------------------------------------------------------------------
  // JSON 自动解析（rex 模块约定：JSON 端点 .data 为对象，HTML 端点为字符串）
  // ---------------------------------------------------------------------------

  function maybeParseJson(text) {
    if (typeof text !== "string") return text;
    var trimmed = text.trim();
    if (trimmed.length === 0) return text;
    var first = trimmed.charAt(0);
    if (first !== "{" && first !== "[") return text;
    try {
      return JSON.parse(trimmed);
    } catch (error) {
      return text;
    }
  }

  // ---------------------------------------------------------------------------
  // Widget.http GET 响应缓存（120s / 上限 24 条）
  // 动机：loadDetail 与 loadResource 对同一页面 URL 各拉一次（Pornhub_TuT
  // 实测 1.5MB/次）；同 URL 短窗口内直接命中，播放点击免二次全页下载。
  // 仅缓存 GET；命中返回浅拷贝（data 引用共享）。
  // ---------------------------------------------------------------------------

  var HTTP_CACHE_TTL_MS = 120000;
  var HTTP_CACHE_MAX = 24;
  var httpResponseCache = [];

  function httpCacheKey(url, headers) {
    var names = Object.keys(headers || {}).sort();
    var parts = [];
    for (var i = 0; i < names.length; i += 1) {
      parts.push(names[i] + "=" + String(headers[names[i]]));
    }
    return String(url) + "|" + parts.join("&");
  }

  function httpCacheGet(key) {
    var now = Date.now();
    for (var i = httpResponseCache.length - 1; i >= 0; i -= 1) {
      var entry = httpResponseCache[i];
      if (entry.key !== key) continue;
      if (now - entry.at > HTTP_CACHE_TTL_MS) {
        httpResponseCache.splice(i, 1);
        return null;
      }
      return entry;
    }
    return null;
  }

  function httpCacheSet(key, response) {
    httpResponseCache.push({ key: key, at: Date.now(), response: response });
    while (httpResponseCache.length > HTTP_CACHE_MAX) {
      httpResponseCache.shift();
    }
  }

  globalThis.Widget = globalThis.Widget || {
    http: {
      get: function (url, options) {
        var settings = options || {};
        var headers = settings.headers || {};
        var key = httpCacheKey(url, headers);
        var cached = httpCacheGet(key);
        if (cached) {
          var hit = cached.response;
          return {
            data: hit.data,
            status: hit.status,
            headers: hit.headers,
            ok: hit.ok
          };
        }
        var response = req(url, {
          method: settings.method || "GET",
          headers: headers
        });
        var built = {
          data: maybeParseJson(response.content),
          dataBase64: response.contentBase64 || "",
          status: response.statusCode,
          headers: response.headers || {},
          ok: response.statusCode >= 200 && response.statusCode < 300
        };
        if (built.ok) httpCacheSet(key, built);
        return built;
      },
      post: function (url, options) {
        var settings = options || {};
        var request = {
          method: "POST",
          headers: settings.headers || {}
        };
        // bodyBase64：二进制请求体无损透传（宿主 req 桥解码为原始字节）
        if (settings.bodyBase64 !== undefined && settings.bodyBase64 !== null && settings.bodyBase64 !== "") {
          request.bodyBase64 = settings.bodyBase64;
        } else {
          request.body = settings.body || settings.data || "";
        }
        var response = req(url, request);
        return {
          data: maybeParseJson(response.content),
          dataBase64: response.contentBase64 || "",
          status: response.statusCode,
          headers: response.headers || {},
          ok: response.statusCode >= 200 && response.statusCode < 300
        };
      }
    },
    tmdb: {
      // Widget.tmdb.get(api, {params}) → TMDB API v3 JSON（rex.tmdb 模块依赖）
      get: function (api, options) {
        var settings = options || {};
        var key = String(globalThis.__tmdbApiKey || "");
        if (!key) {
          throw new Error("缺少 TMDB API Key——设置→高级→TMDB API Key（themoviedb.org 免费申请 v3 key）");
        }
        var path = String(api == null ? "" : api).replace(/^\/+/, "");
        var query = ["api_key=" + encodeURIComponent(key)];
        var params = settings.params || {};
        for (var name in params) {
          if (!Object.prototype.hasOwnProperty.call(params, name)) continue;
          var value = params[name];
          if (value === null || value === undefined || value === "") continue;
          query.push(encodeURIComponent(name) + "=" + encodeURIComponent(String(value)));
        }
        var response = req("https://api.tmdb.org/3/" + path + "?" + query.join("&"), {
          headers: settings.headers || {}
        });
        if (response.statusCode < 200 || response.statusCode >= 300) return null;
        try {
          return JSON.parse(response.content);
        } catch (error) {
          return null;
        }
      }
    },
    html: { load: htmlLoad },
    cache: { get: function () { return null; }, set: function () {} }
  };

  // 宿主侧读取 WidgetMetadata 的桥
  globalThis.__widgetMetadataJSON = function () {
    return JSON.stringify(typeof WidgetMetadata !== "undefined" ? WidgetMetadata : {});
  };
})();
