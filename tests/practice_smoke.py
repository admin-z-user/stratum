"""Run on the isolated emulator build, starting on a fresh offline practice question."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_probe import hdc, nodes, shot, tap_xy


def screen():
    mission = hdc("shell", "aa dump -a").split("mission name #", 1)
    assert len(mission) == 2 and mission[1].startswith("[#com.deveco.stratumreview1218:")
    return {n["text"]: n for n in nodes() if n["text"] and n["cy"] > 0}


def press(items, label):
    item = items[label]
    tap_xy(item["cx"], item["cy"])
    return screen()


def question(items):
    assert "查看参考答案" in items and "本地判定" in items and "我不知道" in items
    assert not any(t.startswith(("重点", "已回答", "原题 ·", "收起参考答案")) for t in items)
    return next(t for t in items if "？" in t)


if __name__ == "__main__":
    items = screen()
    original = question(items)
    shot("practice-start")
    items = press(items, "查看参考答案")
    assert "收起参考答案" in items
    shot("practice-open")
    items = press(items, "收起参考答案")
    for _ in range(2):
        items = press(items, "我不知道")
        assert question(items) == original
        assert "去设置" in items and any("换题需要 AI" in t for t in items)
    shot("practice-ai-required")
    items = press(items, "去设置")
    assert "用大模型判定和出题" in items
    items = press(items, "返回")
    assert question(items) == original
    print("No local replacement when AI is unavailable")
