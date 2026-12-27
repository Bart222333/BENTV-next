#!/usr/bin/env python3
"""从旧版 BENTV 的 Core Data 库抽取频道清单（M2 迁移与有效性清理共用）。

旧库 ZCONFIG.ZCHANNELS 为 NSKeyedArchiver 二进制 plist：
  $top.root → 数组对象 {"NS.objects": [UID...], "$class": ...}
  每个元素 = 键控字典 {"NS.keys": [UID...], "NS.objects": [UID...], "$class": ...}
  字段：name / groupTitle / url / logo / tvgName / seq / httpHeader / httpUserAgent / httpReferrer / id

输出：Tools/old-db-channels.json
"""
import json
import os
import plistlib
import sqlite3
import sys

DB = os.path.expanduser(
    "~/Library/Application Support/BENTV/GroupContainer/group.com.kimen.aptv/private.sqlite"
)
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "old-db-channels.json")


def extract(db_path: str) -> list[dict]:
    db = sqlite3.connect(db_path)
    rows = db.execute(
        "SELECT Z_PK, ZTITLE, ZCHANNELCOUNT, ZCHANNELS FROM ZCONFIG ORDER BY Z_PK"
    ).fetchall()
    channels: list[dict] = []
    for pk, title, declared_count, blob in rows:
        obj = plistlib.loads(blob)
        objs = obj["$objects"]

        def deref(v):
            return objs[v.data] if isinstance(v, plistlib.UID) else v

        # root 本身即数组对象
        root_dict = objs[obj["$top"]["root"].data]
        items = [deref(u) for u in root_dict["NS.objects"]]
        for item in items:
            if not isinstance(item, dict):
                continue
            keys = [deref(u) for u in item["NS.keys"]]
            vals = [deref(u) for u in item["NS.objects"]]
            record = dict(zip(keys, vals))
            channels.append(
                {
                    "config": pk,
                    "configTitle": title,
                    "declaredCount": declared_count,
                    "name": record.get("name") or "",
                    "group": record.get("groupTitle") or "",
                    "url": record.get("url") or "",
                    "logo": record.get("logo") or "",
                    "tvgName": record.get("tvgName") or "",
                    "seq": record.get("seq"),
                    "httpHeader": record.get("httpHeader") or "",
                    "httpUserAgent": record.get("httpUserAgent") or "",
                    "httpReferrer": record.get("httpReferrer") or "",
                }
            )
    return channels


def main() -> None:
    channels = extract(DB)
    with open(OUT, "w", encoding="utf-8") as fh:
        json.dump(channels, fh, ensure_ascii=False)
    per_config: dict[int, int] = {}
    for ch in channels:
        per_config[ch["config"]] = per_config.get(ch["config"], 0) + 1
    print(json.dumps(per_config, ensure_ascii=False))
    print(f"written: {OUT} ({len(channels)} channels)")


if __name__ == "__main__":
    main()
