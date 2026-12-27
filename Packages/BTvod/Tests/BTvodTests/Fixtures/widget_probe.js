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
