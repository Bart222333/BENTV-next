# -*- coding: utf-8 -*-
"""Python spider sidecar 宿主（M8）。

协议：stdin 逐行 JSON 请求 {"id": n, "method": "...", "args": [...]}，
stdout 逐行 JSON 响应 {"id": n, "result": ...} 或 {"id": n, "error": "..."}。
用法：python3 host.py <script.py> <base_dir>
base_dir 内含 base/spider.py（CatVod Spider 基类桩）。
"""
import importlib.util
import json
import sys
import traceback


def main() -> None:
    if len(sys.argv) < 3:
        sys.stderr.write("usage: host.py <script.py> <base_dir>\n")
        sys.exit(2)
    script_path, base_dir = sys.argv[1], sys.argv[2]
    sys.path.insert(0, base_dir)

    spec = importlib.util.spec_from_file_location("user_spider", script_path)
    if spec is None or spec.loader is None:
        sys.stderr.write("cannot load spider module\n")
        sys.exit(3)
    module = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(module)
    except Exception:  # noqa: BLE001
        sys.stderr.write(traceback.format_exc())
        sys.exit(4)

    spider_class = getattr(module, "Spider", None)
    if spider_class is None:
        sys.stderr.write("spider module has no class Spider\n")
        sys.exit(5)
    spider = spider_class()
    try:
        spider.init("")
    except Exception:  # noqa: BLE001
        sys.stderr.write(traceback.format_exc())

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except Exception:  # noqa: BLE001
            continue
        request_id = request.get("id")
        method = request.get("method", "")
        args = request.get("args", []) or []
        try:
            function = getattr(spider, method, None)
            if function is None:
                raise AttributeError(f"spider has no method {method}")
            result = function(*args)
            payload = {"id": request_id, "result": result}
        except Exception as error:  # noqa: BLE001
            payload = {"id": request_id, "error": f"{error.__class__.__name__}: {error}"}
        try:
            sys.stdout.write(json.dumps(payload, ensure_ascii=False, default=str) + "\n")
        except Exception:  # noqa: BLE001
            sys.stdout.write(json.dumps({"id": request_id, "error": "unserializable result"}) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
