#!/usr/bin/env python3
"""分析 xhs-capture.jsonl：判断哪些 header 是固定的、哪些每次请求都变。

用法：
    python Tools/analyze_capture.py xhs-capture.jsonl

输出：
    - 每个接口出现次数
    - 该接口下每个 header 的稳定性（固定 / 变化 / 部分出现）
    - 直接给出「能不能用抓包模板」的结论
"""

import base64
import json
import sys
from collections import defaultdict

# 这些头天生每请求变化，判断「能否固化」时要排除
KNOWN_VOLATILE = {
    "shield", "x-s", "x-t", "x-s-common", "xy-tt", "xy-common-params",
    "x-mini-sig", "x-mini-mua", "x-mini-gid", "content-length",
    "x-b3-traceid", "x-xhs-traceid", "x-xhs-algorithm-session",
}


def load(path):
    rows = []
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except Exception:
                continue
    return rows


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    rows = load(sys.argv[1])
    if not rows:
        print("没有可用记录")
        return 1

    requests = [r for r in rows if r.get("source", "").startswith("- dataTask") or r.get("source") == "dataTask"]
    if not requests:
        requests = [r for r in rows if "headers" in r]

    by_path = defaultdict(list)
    for r in requests:
        url = r.get("url", "")
        path = url.split("?")[0]
        path = path.split("xiaohongshu.com")[-1] or path
        by_path[path].append(r)

    print("总记录 %d 条，请求 %d 条，接口 %d 个\n" % (len(rows), len(requests), len(by_path)))

    verdicts = []
    for path, items in sorted(by_path.items(), key=lambda kv: -len(kv[1])):
        print("=" * 70)
        print("%s  (%d 次)" % (path, len(items)))
        if len(items) < 2:
            print("  样本不足，无法判断稳定性")
            continue

        values = defaultdict(list)
        for r in items:
            for k, v in (r.get("headers") or {}).items():
                values[k.lower()].append(v)

        stable, volatile, partial = [], [], []
        for k, vs in sorted(values.items()):
            present = len(vs)
            unique = len(set(vs))
            if present < len(items):
                partial.append((k, present, len(items)))
            elif unique == 1:
                stable.append((k, vs[0]))
            else:
                volatile.append((k, unique))

        print("  固定 (%d):" % len(stable))
        for k, v in stable:
            shown = v if len(v) <= 60 else v[:57] + "..."
            print("    %-28s = %s" % (k, shown))
        print("  每次变化 (%d):" % len(volatile))
        for k, unique in volatile:
            tag = "  <- 已知易变" if k in KNOWN_VOLATILE else ""
            print("    %-28s %d 种取值%s" % (k, unique, tag))
        if partial:
            print("  部分请求才有 (%d):" % len(partial))
            for k, present, total in partial:
                print("    %-28s %d/%d" % (k, present, total))

        blocking = [k for k, _ in volatile if k in KNOWN_VOLATILE]
        if blocking:
            verdicts.append((path, "必须实时签名，模板不可用", blocking))
        else:
            verdicts.append((path, "可以用抓包模板固化", []))

    print("\n" + "=" * 70)
    print("结论")
    for path, verdict, blocking in verdicts:
        print("  %-50s %s" % (path, verdict))
        if blocking:
            print("      需要实时计算: %s" % ", ".join(blocking))
    return 0


if __name__ == "__main__":
    sys.exit(main())
