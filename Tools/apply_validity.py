#!/usr/bin/env python3
"""把探活结果回写旧库：删除无效频道（保留备份）。

步骤：
1. WAL checkpoint 后备份 private.sqlite → private.sqlite.bak-pre-clean
2. 逐配置过滤 ZCONFIG.ZCHANNELS 的 root 数组（仅保留有效频道 UID）
3. 同步更新 ZCHANNELCOUNT；写回 ZCHANNELS
4. 另存有效子集 Tools/old-db-channels-valid.json（M2 迁移直接输入）

前置：先杀掉旧版 BENTV 进程（避免其回写覆盖）。
"""
import json
import os
import plistlib
import shutil
import sqlite3
import sys
from collections import OrderedDict

HERE = os.path.dirname(os.path.abspath(__file__))
DB = os.path.expanduser(
    "~/Library/Application Support/BENTV/GroupContainer/group.com.kimen.aptv/private.sqlite"
)
CHANNELS = os.path.join(HERE, "old-db-channels.json")
VALIDITY = os.path.join(HERE, "channel-validity.json")
VALID_OUT = os.path.join(HERE, "old-db-channels-valid.json")
BACKUP = DB + ".bak-pre-clean"


def main() -> None:
    with open(CHANNELS, encoding="utf-8") as fh:
        channels = json.load(fh)
    with open(VALIDITY, encoding="utf-8") as fh:
        validity = json.load(fh)

    if not os.path.exists(BACKUP):
        con = sqlite3.connect(DB)
        con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        con.close()
        shutil.copy2(DB, BACKUP)
        print(f"backup: {BACKUP}")

    db = sqlite3.connect(DB)
    rows = db.execute(
        "SELECT Z_PK, ZTITLE, ZCHANNELS FROM ZCONFIG ORDER BY Z_PK"
    ).fetchall()

    valid_channels = []
    for pk, title, blob in rows:
        cfg_channels = [ch for ch in channels if ch["config"] == pk]
        obj = plistlib.loads(blob)
        objs = obj["$objects"]

        def deref(v):
            return objs[v.data] if isinstance(v, plistlib.UID) else v

        root_dict = objs[obj["$top"]["root"].data]
        uids = list(root_dict["NS.objects"])
        kept_uids = []
        for index, uid in enumerate(uids):
            if index >= len(cfg_channels):
                kept_uids.append(uid)  # 结构外元素保守保留
                continue
            entry = validity.get(cfg_channels[index]["url"].split("#")[0])
            if entry and entry["valid"]:
                kept_uids.append(uid)
                valid_channels.append(cfg_channels[index])
        root_dict["NS.objects"] = kept_uids

        new_blob = plistlib.dumps(obj, fmt=plistlib.FMT_BINARY)
        db.execute(
            "UPDATE ZCONFIG SET ZCHANNELS = ?, ZCHANNELCOUNT = ? WHERE Z_PK = ?",
            (new_blob, len(kept_uids), pk),
        )
        print(f"config {pk} ({title}): {len(uids)} -> {len(kept_uids)}")

    db.commit()
    db.close()

    with open(VALID_OUT, "w", encoding="utf-8") as fh:
        json.dump(valid_channels, fh, ensure_ascii=False)
    print(f"valid subset written: {VALID_OUT} ({len(valid_channels)})")


if __name__ == "__main__":
    main()
