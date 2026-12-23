#!/usr/bin/env python3
"""Python spider worker：JSON Lines 协议，常驻一个站点实例。"""
import importlib.machinery
import importlib.util
import inspect
import json
import os
import sys
import traceback

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "python"))


def send(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def call_method(spider, name, *args):
    fn = getattr(spider, name, None)
    if fn is None:
        raise ValueError(f"Python 源没有实现 {name}")
    params = [p for p in inspect.signature(fn).parameters.values()
              if p.kind in (p.POSITIONAL_ONLY, p.POSITIONAL_OR_KEYWORD)]
    return fn(*args[:len(params)])


def main():
    spider = None
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            payload = json.loads(line)
            if spider is None:
                loader = importlib.machinery.SourceFileLoader(
                    "muse_py_spider", payload["scriptPath"])
                spec = importlib.util.spec_from_loader(
                    "muse_py_spider", loader)
                module = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(module)
                cls = getattr(module, "Spider", None)
                if cls is None:
                    raise ValueError("Python 源里没有 Spider 类")
                spider = cls()
                spider.siteKey = payload.get("siteKey", "")
                try:
                    call_method(spider, "init", payload.get("ext", ""))
                except TypeError:
                    spider.init()
                send({"ok": True})
                continue
            action = payload.get("action", "")
            args = payload.get("arguments") or {}
            if action == "home":
                result = call_method(spider, "homeContent",
                                     bool(args.get("filter", True)))
                if isinstance(result, dict) and not result.get("list"):
                    try:
                        videos = call_method(spider, "homeVideoContent")
                        if isinstance(videos, dict) and videos.get("list"):
                            result = {**result, **videos}
                    except Exception:
                        pass
            elif action == "category":
                result = call_method(
                    spider, "categoryContent", str(args.get("tid", "")),
                    str(args.get("page", 1)), bool(args.get("filter", True)),
                    args.get("extend") or {})
            elif action == "search":
                result = call_method(
                    spider, "searchContent", str(args.get("keyword", "")),
                    bool(args.get("quick", False)),
                    str(args.get("page", 1)))
            elif action == "detail":
                result = call_method(spider, "detailContent",
                                     list(args.get("ids") or []))
            elif action == "play":
                result = call_method(
                    spider, "playerContent", str(args.get("flag", "")),
                    str(args.get("id", "")), list(args.get("vipFlags") or []))
            else:
                raise ValueError(f"未知 action: {action}")
            if not isinstance(result, str):
                result = json.dumps(result or {}, ensure_ascii=False)
            send({"ok": True, "result": result})
        except Exception as exc:  # noqa: BLE001
            traceback.print_exc(file=sys.stderr)
            send({"ok": False, "error": f"Python 源出错: {exc}"})


if __name__ == "__main__":
    main()
