#!/usr/bin/env python3
"""端到端冒烟测试：按 Cloud.ets 实际发出的请求形状打真实后端。

覆盖六个场景：
  1. 存档写入 + 列表返回
  2. 幂等：同一条重复推送不新增行，只更新
  3. 跨设备：模拟第二台设备推一条，第一台能拉到
  4. 录音上传 + 取回字节一致
  5. 不存在的资源返回 404
  6. 删除后列表减少

用法：
  python -m uvicorn app:app --port 8080     # 另开一个终端
  python smoke_test.py http://127.0.0.1:8080
"""
from __future__ import annotations

import json
import os
import sys
import time
import urllib.error
import urllib.request

BASE = (sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8080").rstrip("/")
TOKEN = os.environ.get("API_TOKEN", "")   # 与服务端一致；留空表示服务端未开鉴权

PASS = 0
FAIL = 0


def check(name: str, ok: bool, extra: str = "") -> None:
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f"  PASS  {name}")
    else:
        FAIL += 1
        print(f"  FAIL  {name}  {extra}")


def req(method: str, path: str, body: bytes | None = None, ctype: str = "application/json"):
    url = BASE + path
    r = urllib.request.Request(url, data=body, method=method)
    if body is not None:
        r.add_header("Content-Type", ctype)
    if TOKEN:
        r.add_header("X-API-Token", TOKEN)
    try:
        with urllib.request.urlopen(r, timeout=15) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


def record(ts: int, deepest: int, cut: str, asked: int, levels: list[int]) -> dict:
    """形状与 Types.ets 的 SessionRecord 一致。"""
    return {
        "ts": ts,
        "deepest": deepest,
        "cutName": cut,
        "asked": asked,
        "levels": levels,
        "frags": [],
        "weak": [],
        "audio": {"file": f"take_{ts}.wav", "bytes": 64, "segs": []},
    }


def push(user: str, rec: dict):
    body = json.dumps({
        "client_uid": str(rec["ts"]),
        "user_id": user,
        "tree_version": "v7",
        "record": rec,
    }, ensure_ascii=False).encode()
    return req("POST", "/api/sessions", body)


def pull(user: str) -> list[dict]:
    st, raw = req("GET", f"/api/sessions?user_id={user}&limit=50")
    if st != 200:
        return []
    return json.loads(raw.decode())["items"]


def main() -> int:
    user = f"u{int(time.time())}"  # 每次跑用新用户，不污染历史数据
    now = int(time.time() * 1000)

    print(f"目标：{BASE}  测试用户：{user}\n")

    print("[0] 健康检查")
    st, raw = req("GET", "/health")
    h = json.loads(raw.decode())
    check("/health 返回 200", st == 200, str(st))
    check("status=ok", h.get("status") == "ok", h.get("status"))
    print(f"       db={h.get('db')} storage={h.get('storage')} sessions={h.get('sessions')}")

    print("\n[1] 设备 A：推送两次测量")
    r1 = record(now - 86400000, 3, "重排与召回评估", 18, [1, 1, 2, 0, 0, 0, 1, 0, 0, 0, 2, 0, 1, 0])
    r2 = record(now, 5, "", 42, [2, 2, 2, 1, 1, 0, 2, 1, 0, 0, 2, 1, 2, 1])
    st, _ = push(user, r1)
    check("第一条写入成功", st == 200, str(st))
    st, _ = push(user, r2)
    check("第二条写入成功", st == 200, str(st))

    items = pull(user)
    check("列表返回 2 条", len(items) == 2, f"实际 {len(items)}")
    check("按时间倒序（新的在最前）", items[0]["ts"] == r2["ts"], items[0]["ts"] if items else "-")
    check("payload 完整还原（levels 一致）",
          items[0]["record"]["levels"] == r2["levels"], "levels 不一致")
    check("cutName 正确入库", items[1]["record"]["cutName"] == "重排与召回评估",
          items[1]["record"].get("cutName"))

    print("\n[2] 幂等：A 把旧记录再推一次（模拟网络重试）")
    changed = dict(r1, deepest=4, asked=22)
    st, _ = push(user, changed)
    items = pull(user)
    check("仍然只有 2 条（没新增行）", len(items) == 2, f"实际 {len(items)}")
    old = [i for i in items if i["ts"] == r1["ts"]][0]
    check("内容被更新（deepest 3→4）", old["record"]["deepest"] == 4,
          old["record"].get("deepest"))

    print("\n[3] 跨设备：设备 B 用同一账号推一条，A 应能拉到")
    before = len(pull(user))
    r3 = record(now + 1000, 2, "工具契约", 9, [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    push(user, r3)
    after = pull(user)
    check(f"设备 A 拉取从 {before} 条变成 {before + 1} 条", len(after) == before + 1,
          f"实际 {len(after)}")
    check("能看到 B 推的那条", any(i["ts"] == r3["ts"] for i in after), "未找到")

    print("\n[4] 录音上传与取回")
    wav = b"RIFF" + b"\x00" * 40 + b"WAVEfmt fake-pcm-data-for-smoke-test"
    st, raw = req("PUT", f"/api/audio/{r3['ts']}?user_id={user}", wav, "audio/wav")
    check("上传返回 200", st == 200, str(st))
    info = json.loads(raw.decode())
    print(f"       mode={info.get('mode')} bytes={info.get('bytes')} key={info.get('audio_key')}")
    st, back = req("GET", f"/api/audio/{r3['ts']}?user_id={user}")
    check("下载返回 200", st == 200, str(st))
    check("字节完全一致", back == wav, f"长度 {len(back)} vs {len(wav)}")

    print("\n[5] 异常路径")
    st, _ = req("GET", f"/api/sessions/does-not-exist?user_id={user}")
    check("不存在的存档 → 404", st == 404, str(st))
    st, _ = req("GET", f"/api/audio/does-not-exist?user_id={user}")
    check("不存在的录音 → 404", st == 404, str(st))
    st, _ = req("PUT", f"/api/audio/{r3['ts']}?user_id={user}", b"", "audio/wav")
    check("已有存档的空 body → 400", st == 400, str(st))
    st, _ = req("PUT", f"/api/audio/does-not-exist?user_id={user}", b"", "audio/wav")
    check("不存在存档的录音 → 404（不留下孤儿对象）", st == 404, str(st))

    print("\n[6] 删除")
    before = len(pull(user))
    st, _ = req("DELETE", f"/api/sessions/{r3['ts']}?user_id={user}")
    check("删除返回 200", st == 200, str(st))
    after = pull(user)
    check(f"条数从 {before} 减到 {before - 1}", len(after) == before - 1, f"实际 {len(after)}")
    check("被删的记录不在列表里", not any(i["ts"] == r3["ts"] for i in after), "仍存在")

    print("\n[7] 客户端合并规则（模拟 Cloud.sync：按 ts 去重 → 倒序 → 只留 20 条）")
    u2 = user + "b"
    base = now
    for k in range(25):
        push(u2, record(base + k * 1000, 1, "", 5, [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))

    remote = pull(u2)
    check("云端有 25 条", len(remote) == 25, f"实际 {len(remote)}")

    # 端侧本地只有最近 20 条（和 Store.save 的 slice(0,20) 一致）
    local = [i["record"] for i in remote[:20]]
    remote_recs = [i["record"] for i in remote]

    merged: dict[int, dict] = {}
    for rec in remote_recs:
        merged[rec["ts"]] = rec
    for rec in local:
        merged.setdefault(rec["ts"], rec)
    ordered = sorted(merged.values(), key=lambda r: r["ts"], reverse=True)[:20]

    check("合并后正好 20 条（不超上限）", len(ordered) == 20, f"实际 {len(ordered)}")
    check("无重复 ts", len({r["ts"] for r in ordered}) == len(ordered), "有重复")
    check("按时间倒序", all(ordered[i]["ts"] > ordered[i + 1]["ts"] for i in range(len(ordered) - 1)),
          "顺序不对")

    print("\n[8] 鉴权")
    if TOKEN:
        bad = urllib.request.Request(BASE + "/api/sessions?user_id=x")
        code = 0
        try:
            with urllib.request.urlopen(bad, timeout=10) as resp:
                code = resp.status
        except urllib.error.HTTPError as exc:
            code = exc.code
        check("不带 token 访问 → 401", code == 401, str(code))

        ok = urllib.request.Request(BASE + "/api/sessions?user_id=x")
        ok.add_header("X-API-Token", TOKEN)
        with urllib.request.urlopen(ok, timeout=10) as resp:
            check("带正确 token → 200", resp.status == 200, str(resp.status))

        st, _ = req("GET", "/health")
        check("/health 不需要 token", st == 200, str(st))
    else:
        print("  SKIP  服务端未设 API_TOKEN，跳过鉴权用例")

    print("\n" + "=" * 46)
    print(f"结果：PASS {PASS} / FAIL {FAIL}")
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
