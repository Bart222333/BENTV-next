// Widget 兼容层（WebHomeTV「Widget」协议站源，如 Pornhub ForwardWidget）。
// 在 FongMi __JS_SPIDER__ 之外提供第三种方言的最小运行时：
// - Widget.http.get/post：复用原生 req 桥（同步返回；await 普通对象立即 resolve）
// - Widget.html.load：迷你 cheerio（tag / tag.class / tag[attr='val'] 选择器 + text/attr/html/first/eq/find/length/each）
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

  function miniCheerio(html) {
    var root = String(html == null ? "" : html);

    function matchSelector(selector) {
      selector = String(selector).trim();
      var parsed = selector.match(
        /^([A-Za-z][A-Za-z0-9]*)?(?:\.([A-Za-z0-9_-]+))?(?:\[([^\]=]+)=["']?([^\]"']*)["']?\])?$/
      );
      if (!parsed) return [];
      var tag = (parsed[1] || "").toLowerCase();
      var cssClass = parsed[2];
      var attrKey = parsed[3];
      var attrValue = parsed[4];
      var pattern = /<([A-Za-z][A-Za-z0-9]*)(\s[^>]*)?>/gi;
      var nodes = [];
      var match;
      while ((match = pattern.exec(root)) !== null) {
        var start = match.index;
        var tagName = (match[1] || "").toLowerCase();
        var attrs = match[2] || "";
        if (tag && tagName !== tag) continue;
        if (cssClass) {
          var classRe = new RegExp(
            "\\bclass\\s*=\\s*[\"'][^\"']*\\b" + escapeRegExp(cssClass) + "\\b[^\"']*[\"']", "i"
          );
          if (!classRe.test(attrs)) continue;
        }
        if (attrKey) {
          var attrRe = new RegExp(
            "\\b" + escapeRegExp(attrKey) + "\\s*=\\s*[\"']" + escapeRegExp(attrValue || "") + "[\"']", "i"
          );
          if (!attrRe.test(attrs)) continue;
        }
        var closeIndex = root.indexOf("</" + tagName, start);
        var endIndex = closeIndex > 0 ? closeIndex : Math.min(start + 800, root.length);
        var inner = root.slice(start, endIndex);
        nodes.push({
          attrs: attrs,
          inner: inner,
          text: stripEntities(inner.replace(/<[^>]*>/g, " ")).trim()
        });
      }
      return nodes;
    }

    function wrap(nodes) {
      return {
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
        eq: function (index) { return wrap(nodes.slice(index, index + 1)); },
        find: function (selector) { return wrap(matchSelector(selector)); },
        each: function (callback) {
          for (var index = 0; index < nodes.length; index += 1) {
            callback(index, nodes[index].text);
          }
          return this;
        }
      };
    }

    return function (selector) { return wrap(matchSelector(selector)); };
  }

  globalThis.Widget = globalThis.Widget || {
    http: {
      get: function (url, options) {
        var response = req(url, {
          method: (options && options.method) || "GET",
          headers: (options && options.headers) || {}
        });
        return {
          data: response.content,
          status: response.statusCode,
          headers: response.headers || {},
          ok: response.statusCode >= 200 && response.statusCode < 300
        };
      },
      post: function (url, options) {
        var settings = options || {};
        var response = req(url, {
          method: "POST",
          headers: settings.headers || {},
          body: settings.body || settings.data || ""
        });
        return {
          data: response.content,
          status: response.statusCode,
          headers: response.headers || {},
          ok: response.statusCode >= 200 && response.statusCode < 300
        };
      }
    },
    html: { load: miniCheerio },
    cache: { get: function () { return null; }, set: function () {} }
  };

  // 宿主侧读取 WidgetMetadata 的桥
  globalThis.__widgetMetadataJSON = function () {
    return JSON.stringify(typeof WidgetMetadata !== "undefined" ? WidgetMetadata : {});
  };
})();
