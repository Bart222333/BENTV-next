# -*- coding: utf-8 -*-
"""CatVod `base.spider.Spider` 桌面桩（M8 sidecar 专用）。

Android 端 CatVod 经 okhttp 桥提供 req；桌面 sidecar 内用 urllib 自给自足。
响应对象提供 statusCode / text / content / headers / ok，覆盖 FongMi python spider 常用面。
"""
import json as _json
import ssl
import urllib.error
import urllib.request


class Response:
    def __init__(self, status_code, content, headers=None):
        self.status_code = int(status_code)
        self.content = content or b""
        self.headers = headers or {}

    @property
    def text(self):
        return self.content.decode("utf-8", errors="replace")

    @property
    def status(self):
        return self.status_code

    @property
    def ok(self):
        return 200 <= self.status_code < 300

    def json(self):
        return _json.loads(self.text)

    def __repr__(self):
        return f"<Response {self.status_code}>"


class Spider:
    """最小基类：init/req 及 FongMi python spider 常用别名。"""

    def init(self, extend=""):
        self.extend = extend or ""

    def req(self, url, headers=None, method="GET", body=None, timeout=20):
        data = None
        if body is not None:
            data = body.encode("utf-8") if isinstance(body, str) else body
        request = urllib.request.Request(url, data=data, method=method.upper())
        for key, value in (headers or {}).items():
            request.add_header(key, value)
        context = ssl.create_default_context()
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
        try:
            with urllib.request.urlopen(request, timeout=timeout, context=context) as response:
                return Response(response.status, response.read(), dict(response.headers))
        except urllib.error.HTTPError as error:
            return Response(error.code, error.read() or b"", dict(error.headers or {}))
        except Exception as error:  # noqa: BLE001
            return Response(0, str(error).encode("utf-8"))

    # FongMi 系别名
    def get(self, url, headers=None, **kwargs):
        return self.req(url, headers=headers, method="GET", **kwargs)

    def post(self, url, headers=None, body=None, **kwargs):
        return self.req(url, headers=headers, method="POST", body=body, **kwargs)

    # 桌面桩不提供 Android 原生能力；保留占位避免属性错误
    def local(self, *args, **kwargs):
        return {}
