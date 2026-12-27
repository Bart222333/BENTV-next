#!/usr/bin/env python3
"""UA 回显服务器：验证订阅级 User-Agent 是否生效。

原理：服务器把请求携带的 User-Agent 原样写进返回 m3u 的频道名。
在 BENTV 里添加一条指向本服务器的订阅（可填 User-Agent 字段），
「直播」频道列表里会出现名为「服务器收到的UA=…」的频道——
显示的就是服务器实际收到的 UA（逗号已替换为全角以免截断）。

用法：python3 Tools/ua-echo-server.py [端口]   （默认 8931，仅绑定 127.0.0.1）
验证后：订阅管理里删掉这条回声订阅即可；Ctrl-C 关闭服务器。
"""
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8931


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        ua = self.headers.get("User-Agent", "（未携带 User-Agent 头）")
        ua = ua.replace(",", "，")  # 全角逗号，避免 m3u 频道名被截断
        body = (
            "#EXTM3U\n"
            f'#EXTINF:-1 group-title="UA验证",服务器收到的UA={ua}\n'
            "http://127.0.0.1/echo-demo\n"
        ).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/x-mpegURL; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        sys.stderr.write("[ua-echo] %s\n" % (fmt % args))


if __name__ == "__main__":
    print(f"UA 回显服务器已启动：http://127.0.0.1:{PORT}/playlist.m3u8")
    print("在 BENTV 添加订阅指向该地址，频道名即回显服务器收到的 UA。Ctrl-C 退出。")
    HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()