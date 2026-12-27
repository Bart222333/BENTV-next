#!/usr/bin/env python3
"""探活补查：对首轮判无效且属网络级失败（timeout/TLS/连接错误）的 URL，
带上频道自带的 HTTP 头（http-header / http-user-agent / http-referrer）与 10s 超时复探。
反盗链源不带正确头会被首轮误判。结果合并回 channel-validity.json。
"""
from __future__ import annotations

import json
import os
import socket
import ssl
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "old-db-channels.json")
VAL = os.path.join(HERE, "channel-validity.json")

TIMEOUT = 10
WORKERS = 80
NET_ERRORS = {"timeout", "urlerror:timeout"}


def headers_of(record: dict) -> dict:
    headers: dict[str, str] = {}
    ua = record.get("httpUserAgent") or ""
    if ua:
        headers["User-Agent"] = ua
    ref = record.get("httpReferrer") or ""
    if ref:
        headers["Referer"] = ref
    raw = record.get("httpHeader") or ""
    # 形如 "Key: Value" 或 "Key=Value" 的原始头
    for part in raw.replace("\n", ";").split(";"):
        part = part.strip()
        if not part:
            continue
        if ":" in part:
            key, value = part.split(":", 1)
        elif "=" in part:
            key, value = part.split("=", 1)
        else:
            continue
        headers[key.strip()] = value.strip()
    return headers


def main() -> None:
    with open(SRC, encoding="utf-8") as fh:
        channels = json.load(fh)
    with open(VAL, encoding="utf-8") as fh:
        validity = json.load(fh)

    # url(基址) → 首条记录的原始头
    headers_by_base: dict[str, dict] = {}
    for record in channels:
        base = record["url"].split("#")[0]
        if base not in headers_by_base:
            headers_by_base[base] = headers_of(record)

    retry = [
        base for base, entry in validity.items()
        if not entry["valid"]
        and (entry["error"] in NET_ERRORS or entry["error"] is None or entry["error"].startswith(("tls:", "urlerror:")))
    ]
    print(f"retry with headers: {len(retry)}", flush=True)

    def probe(base: str):
        target = base if "://" in base else "https://" + base
        headers = {"Range": "bytes=0-2047", **headers_by_base.get(base, {})}
        req = urllib.request.Request(target, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
                resp.read(2048)
                return base, resp.status, None
        except urllib.error.HTTPError as exc:
            return base, exc.code, None
        except ssl.SSLError:
            return base, None, "tls"
        except socket.timeout:
            return base, None, "timeout"
        except urllib.error.URLError as exc:
            return base, None, f"urlerror:{type(exc.reason).__name__}"
        except Exception as exc:  # noqa: BLE001
            return base, None, exc.__class__.__name__

    flipped = 0
    done = 0
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        for base, code, error in pool.map(probe, retry):
            done += 1
            if done % 1000 == 0:
                print(f"retry {done}/{len(retry)}", flush=True)
            if code is None:
                validity[base] = {"code": None, "valid": False, "error": error}
                continue
            valid = 200 <= code < 400 or code in (401, 403)
            if valid and not validity[base]["valid"]:
                flipped += 1
            validity[base] = {"code": code, "valid": valid, "error": None if valid else error}

    with open(VAL, "w", encoding="utf-8") as fh:
        json.dump(validity, fh, ensure_ascii=False)

    per_config: dict[int, dict] = {}
    for record in channels:
        cfg = per_config.setdefault(record["config"], {"total": 0, "valid": 0})
        cfg["total"] += 1
        entry = validity.get(record["url"].split("#")[0])
        if entry and entry["valid"]:
            cfg["valid"] += 1
    print(json.dumps({"flippedToValid": flipped, "perConfig": per_config}, ensure_ascii=False))


if __name__ == "__main__":
    main()
