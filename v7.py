# -*- coding: utf-8 -*-
"""当前首页手势冒烟：下滑展开能力树、点收起、上滑进入历史、返回首页。

用法：python v7.py [entry-default-unsigned.hap]
通过环境变量 HDC、HDC_TARGET、HAP、STRATUM_OUT 可覆盖工具、设备和路径。
任何 hdc 命令、页面状态或布局断言失败，进程均以非零码退出。
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SDK = Path(os.environ.get("DEVECO_SDK_HOME", r"D:\deveco\DevEco Studio\sdk"))
HDC = os.environ.get("HDC", str(SDK / "default" / "openharmony" / "toolchains" / "hdc.exe"))
TARGET = os.environ.get("HDC_TARGET", "127.0.0.1:5555")
HAP = Path(os.environ.get("HAP", str(ROOT / "entry/build/default/outputs/default/entry-default-unsigned.hap")))
OUT = Path(os.environ.get("STRATUM_OUT", str(Path(tempfile.gettempdir()) / "stratum-v7")))
BUNDLE = "com.deveco.boundary"


def hdc(*args, timeout=120):
    """每条命令都检查返回码，避免安装/拉取失败后继续制造假阳性。"""
    r = subprocess.run([HDC, "-t", TARGET, *map(str, args)], capture_output=True,
                       text=True, encoding="utf-8", errors="replace", timeout=timeout)
    if r.returncode != 0:
        raise RuntimeError(f"hdc {' '.join(map(str, args))} -> {r.returncode}\n{r.stdout}\n{r.stderr}")
    return r.stdout


def require(ok, message):
    if not ok:
        raise AssertionError(message)
    print(f"PASS  {message}")


def flat():
    remote = "/data/local/tmp/stratum-v7-layout.json"
    local = OUT / "layout.json"
    hdc("shell", f"uitest dumpLayout -p {remote}", timeout=60)
    local.unlink(missing_ok=True)
    hdc("file", "recv", remote, local, timeout=60)
    require(local.is_file() and local.stat().st_size > 0, "布局文件已拉取且非空")
    root = json.loads(local.read_text(encoding="utf-8", errors="replace"))
    nodes = []

    def walk(node):
        if not isinstance(node, dict):
            return
        attrs = node.get("attributes") or {}
        m = re.fullmatch(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", attrs.get("bounds") or "")
        if m:
            x1, y1, x2, y2 = map(int, m.groups())
            nodes.append({"type": attrs.get("type") or "", "text": attrs.get("text") or "",
                          "b": (x1, y1, x2, y2), "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2})
        for child in node.get("children") or []:
            walk(child)

    walk(root)
    return nodes


def texts(nodes):
    return "\n".join(n["text"] for n in nodes)


def tap(nodes, label):
    matches = [n for n in nodes if label in n["text"]]
    require(bool(matches), f"找到并点击「{label}」")
    node = matches[0]
    hdc("shell", f"uinput -T -c {node['cx']} {node['cy']}")


def drag(x1, y1, x2, y2):
    # 当前设备帮助确认的 mouse drag 语法；事件落在内容层，避开底部系统手势区。
    hdc("shell", f"uinput -M -g {x1} {y1} {x2} {y2} 400")


def shot(name):
    remote = f"/data/local/tmp/{name}.jpeg"
    local = OUT / f"{name}.jpeg"
    hdc("shell", f"snapshot_display -f {remote}", timeout=60)
    local.unlink(missing_ok=True)
    hdc("file", "recv", remote, local, timeout=60)
    require(local.is_file() and local.stat().st_size > 0, f"截图 {name} 已保存")


def launch():
    hdc("shell", f"aa force-stop {BUNDLE}")
    hdc("shell", f"aa start -a EntryAbility -b {BUNDLE}")
    time.sleep(8)


def main():
    if len(sys.argv) > 1:
        global HAP
        HAP = Path(sys.argv[1]).resolve()
    require(HDC and Path(HDC).is_file(), f"hdc 存在：{HDC}")
    require(HAP.is_file(), f"HAP 存在：{HAP}")
    OUT.mkdir(parents=True, exist_ok=True)
    hdc("install", "-r", HAP, timeout=300)
    launch()
    home = flat()
    require("层理" in texts(home), "冷启动进入首页")
    require("下滑看你的能力树" not in texts(home), "旧下滑把手已移除")
    shot("G1-home")

    # 模拟器当前为 1320×2232；滑动 500px，超过代码中 60vp 的展开阈值。
    drag(660, 1250, 660, 1750)
    time.sleep(3)
    expanded = flat()
    require("收起" in texts(expanded), "下滑后能力树展开且出现收起按钮")
    canvases = [n for n in expanded if n["type"] == "Canvas"]
    require(bool(canvases), "展开页存在能力树 Canvas")
    for n in canvases:
        print("Canvas bounds =", n["b"])
    shot("G2-tree-expanded")
    tap(expanded, "收起")
    time.sleep(2)
    require("收起" not in texts(flat()), "收起后回到首页内容层")

    drag(660, 1750, 660, 1250)
    time.sleep(3)
    history = flat()
    require("历史" in texts(history), "上滑进入历史记录")
    shot("G3-history")
    tap(history, "返回")
    time.sleep(2)
    require("层理" in texts(flat()), "从历史返回首页")
    print(f"全部手势检查通过。截图：{OUT}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (AssertionError, RuntimeError, subprocess.SubprocessError, OSError, ValueError) as exc:
        print(f"FAIL  {exc}", file=sys.stderr)
        sys.exit(1)
