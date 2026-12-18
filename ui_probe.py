# -*- coding: utf-8 -*-
"""Reusable, read-only UI capture helpers for the connected STRATUM emulator."""
from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SDK = Path(os.environ.get("DEVECO_SDK_HOME", r"D:\deveco\DevEco Studio\sdk"))
HDC = os.environ.get("HDC", str(SDK / "default/openharmony/toolchains/hdc.exe"))
TARGET = os.environ.get("HDC_TARGET", "127.0.0.1:5555")
OUT = Path(os.environ.get("STRATUM_UI_OUT", str(Path(tempfile.gettempdir()) / "stratum-ui")))
OUT.mkdir(parents=True, exist_ok=True)


def hdc(*args: object, timeout: int = 60) -> str:
    result = subprocess.run([HDC, "-t", TARGET, *map(str, args)], capture_output=True,
                            text=True, encoding="utf-8", errors="replace", timeout=timeout)
    if result.returncode:
        raise RuntimeError(f"hdc {' '.join(map(str, args))}: {result.stdout} {result.stderr}")
    return result.stdout


def launch() -> None:
    hdc("shell", "aa force-stop com.deveco.boundary")
    hdc("shell", "aa start -a EntryAbility -b com.deveco.boundary")
    time.sleep(7)


def nodes() -> list[dict[str, object]]:
    remote = "/data/local/tmp/stratum-ui-layout.json"
    local = OUT / "layout.json"
    hdc("shell", f"uitest dumpLayout -p {remote}")
    local.unlink(missing_ok=True)
    hdc("file", "recv", remote, local)
    root = json.loads(local.read_text(encoding="utf-8", errors="replace"))
    found: list[dict[str, object]] = []

    def walk(node: object) -> None:
        if not isinstance(node, dict):
            return
        attrs = node.get("attributes") or {}
        if not isinstance(attrs, dict):
            return
        bounds = attrs.get("bounds") or ""
        match = re.fullmatch(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", bounds)
        if match:
            x1, y1, x2, y2 = map(int, match.groups())
            found.append({"type": attrs.get("type") or "", "text": attrs.get("text") or "",
                          "b": (x1, y1, x2, y2), "cx": (x1+x2)//2, "cy": (y1+y2)//2})
        children = node.get("children") or []
        for child in children:
            walk(child)
    walk(root)
    (OUT / "layout-latest.json").write_text(json.dumps(found, ensure_ascii=False, indent=2), encoding="utf-8")
    return found


def shot(name: str) -> Path:
    remote = f"/data/local/tmp/{name}.jpeg"
    local = OUT / f"{name}.jpeg"
    hdc("shell", f"snapshot_display -f {remote}")
    local.unlink(missing_ok=True)
    hdc("file", "recv", remote, local)
    print(f"SHOT {local}")
    return local


def capture(name: str) -> list[dict[str, object]]:
    time.sleep(1)
    result = nodes()
    (OUT / f"{name}.json").write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    shot(name)
    summary = " | ".join(n["text"] for n in result if n["text"])
    print(f"PAGE {name}: " + summary.encode("gbk", errors="replace").decode("gbk", errors="replace"))
    return result


def tap_text(label: str, index: int = 0) -> None:
    matches = [n for n in nodes() if label in n["text"]]
    if len(matches) <= index:
        raise AssertionError(f"missing text {label!r} index {index}")
    target = matches[index]
    hdc("shell", f"uinput -T -c {target['cx']} {target['cy']}")
    time.sleep(1)


def tap_xy(x: int, y: int) -> None:
    hdc("shell", f"uinput -T -c {x} {y}")
    time.sleep(1)


def swipe(x1: int, y1: int, x2: int, y2: int, duration: int = 400) -> None:
    hdc("shell", f"uinput -M -g {x1} {y1} {x2} {y2} {duration}")
    time.sleep(2)


def install() -> None:
    hap = ROOT / "entry/build/default/outputs/default/entry-default-unsigned.hap"
    hdc("install", "-r", hap, timeout=300)
