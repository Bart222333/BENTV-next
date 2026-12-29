// Widget 兼容层离线探针：mini cheerio 选择器 + async 调用链
var WidgetMetadata = {
  modules: [{ id: "probeModule", title: "probe", functionName: "probeAsync" }],
  search: { functionName: "probeAsync", params: [] }
};

function probeSync() {
  var $ = Widget.html.load(
    '<h1 class="title">Hello</h1>' +
    '<meta property="og:title" content="OGTitle">' +
    '<div class="a x">T1</div><div class="a">T2</div>'
  );
  return JSON.stringify({
    t: $("h1.title").text(),
    og: $("meta[property='og:title']").attr("content"),
    n: $("div").length
  });
}

async function probeAsync(params) {
  return JSON.stringify({ async: true, page: params.page });
}

// 增强层探针（Rex 官方模块用法）：多属性选择器 + for...of 迭代 + $(node) 重包 + each 节点对象
function probeEnhanced() {
  var $ = Widget.html.load(
    '<div data-id="11" data-media-type="movie"><a href="/movie/11">A</a></div>' +
    '<div data-id="22" data-media-type="tv"><a href="/tv/22">B</a></div>' +
    '<div class="plain">C</div>'
  );
  var out = { count: 0, iterated: 0, hrefs: [], eachText: "" };
  var optionElements = $("[data-id][data-media-type]");
  out.count = optionElements.length;
  for (const item of optionElements) {
    out.iterated += 1;
    var $item = $(item);
    out.hrefs.push($item.find("a").attr("href"));
  }
  var links = $("a");
  links.each(function (index, node) { out.eachText += node.text; });
  return JSON.stringify(out);
}

// 无 TMDB Key 时 Widget.tmdb.get 应抛出可指引的错误
function probeTmdbNoKey() {
  try {
    Widget.tmdb.get("movie/popular", { params: {} });
    return JSON.stringify({ ok: true });
  } catch (error) {
    return JSON.stringify({ ok: false, error: String((error && error.message) || error) });
  }
}
