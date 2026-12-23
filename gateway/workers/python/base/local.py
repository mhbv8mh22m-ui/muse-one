"""base.local 垫片：本地键值存储（存 worker 沙箱目录）。"""
import json
import os

_PATH = os.path.join(os.getcwd(), "local.json")


def _load():
    try:
        return json.load(open(_PATH, encoding="utf-8"))
    except Exception:
        return {}


def get(key, default=None):
    return _load().get(key, default)


def set(key, value):
    data = _load()
    data[key] = value
    json.dump(data, open(_PATH, "w", encoding="utf-8"), ensure_ascii=False)


def delete(key):
    data = _load()
    data.pop(key, None)
    json.dump(data, open(_PATH, "w", encoding="utf-8"), ensure_ascii=False)
