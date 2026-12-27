#!/usr/bin/env python3
"""频道 URL 并发探活：判定旧版频道有效性。

两段式（避免在死主机上逐 URL 空等超时）：
  阶段一：按 host:port 分组探主机根路径——连接级失败（超时/DNS/拒绝）= 死主机，
          其下全部 URL 直接判无效；只要有任何 HTTP 响应（含 404/403）= 活主机。
  阶段二：活主机下的 URL 逐个探（Range bytes=0-2047 只取头部），
          2xx/3xx/401/403 = 有效；4xx/5xx/超时 = 无效。
输出 Tools/channel-validity.json（键为剥离 # 片段后的基址）。
"""
from __future__ import annotations

import json
import os
import socket
import ssl
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "old-db-channels.json")
OUT = os.path.join(HERE, "channel-validity.json")

HOST_TIMEOUT = 4
URL_TIMEOUT = 5
HOST_WORKERS = 60
URL_WORKERS = 100
UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) BENTV-probe/1.0"


def base_of(url: str) -> str:
    return url.split("#")[0]


def host_key(url: str) -> str:
    parsed = urllib.parse.urlparse(url if "://" in url else "https://" + url)
    port = parsed.port
    default = {"http": 80, "https": 443}.get(parsed.scheme or "http")
    return f"{parsed.scheme or 'http'}://{parsed.hostname}:{port if port else default}"


def probe_host(host: str) -> bool:
    try:
        req = urllib.request.Request(host + "/", headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=HOST_TIMEOUT) as resp:
            resp.read(1024)
            return True
    except urllib.error.HTTPError:
        return True  # 有 HTTP 响应即主机活
    except ssl.SSLError:
        return True  # TLS 握手完成即主机活
    except (socket.timeout, urllib.error.URLError, OSError):
        return False


def probe_url(url: str) -> tuple[int | None, str | None]:
    target = url if "://" in url else "https://" + url
    req = urllib.request.Request(
        target,
        headers={"Range": "bytes=0-2047", "User-Agent": UA},
    )
    try:
        with urllib.request.urlopen(req, timeout=URL_TIMEOUT) as resp:
            resp.read(2048)
            return resp.status, None
    except urllib.error.HTTPError as exc:
        return exc.code, None
    except ssl.SSLError as exc:
        return None, f"tls:{exc.__class__.__name__}"
    except socket.timeout:
        return None, "timeout"
    except urllib.error.URLError as exc:
        return None, f"urlerror:{type(exc.reason).__name__}"
    except Exception as exc:  # noqa: BLE001
        return None, exc.__class__.__name__


def main() -> None:
    with open(SRC, encoding="utf-8") as fh:
        channels = json.load(fh)

    bases = sorted({base_of(ch["url"]) for ch in channels if ch["url"]})
    hosts = sorted({host_key(b) for b in bases})
    print(f"unique urls: {len(bases)}  unique hosts: {len(hosts)}", flush=True)

    # 阶段一：主机探活
    alive: dict[str, bool] = {}
    done = 0
    with ThreadPoolExecutor(max_workers=HOST_WORKERS) as pool:
        for host, ok in zip(hosts, pool.map(probe_host, hosts)):
            alive[host] = ok
            done += 1
            if done % 100 == 0:
                print(f"host probe {done}/{len(hosts)}", flush=True)
    dead_hosts = sum(1 for ok in alive.values() if not ok)
    print(f"hosts alive={len(hosts) - dead_hosts} dead={dead_hosts}", flush=True)

    # 阶段二：活主机下逐 URL
    results: dict[str, dict] = {}
    todo = [b for b in bases if alive.get(host_key(b), False)]
    skipped = len(bases) - len(todo)
    print(f"url probes: {len(todo)} (host-dead skipped: {skipped})", flush=True)
    done = 0
    with ThreadPoolExecutor(max_workers=URL_WORKERS) as pool:
        for base, (code, error) in zip(todo, pool.map(probe_url, todo)):
            valid = code is not None and (200 <= code < 400 or code in (401, 403))
            results[base] = {"code": code, "valid": valid, "error": error}
            done += 1
            if done % 2000 == 0:
                print(f"url probe {done}/{len(todo)}", flush=True)
    for base in bases:
        if base not in results:
            results[base] = {"code": None, "valid": False, "error": "host-dead"}

    with open(OUT, "w", encoding="utf-8") as fh:
        json.dump(results, fh, ensure_ascii=False)

    per_config: dict[int, dict] = {}
    for ch in channels:
        cfg = per_config.setdefault(ch["config"], {"total": 0, "valid": 0, "invalid": 0})
        cfg["total"] += 1
        entry = results.get(base_of(ch["url"]))
        if entry and entry["valid"]:
            cfg["valid"] += 1
        else:
            cfg["invalid"] += 1

    errors = Counter(v["error"] for v in results.values() if v["error"])
    print(json.dumps({"perConfig": per_config, "topErrors": errors.most_common(8)},
                     ensure_ascii=False, indent=1))
    print(f"written: {OUT}")


if __name__ == "__main__":
    main()
