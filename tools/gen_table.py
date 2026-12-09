#!/usr/bin/env python3
"""把 zh.json（{英文原文: 中文}）编译成 TableData.h（base64 二进制 plist 的 C 字符串常量）。

用法：python3 tools/gen_table.py zh.json TableData.h
校验：占位符数量/顺序必须与原文一致，否则逐条报错并以非零码退出。
"""
import json
import plistlib
import re
import sys

PLACEHOLDER_RE = re.compile(r"%#@\w+@|%\d+\$[@dsfc]|%[@dsfc]|%\d+[@dsfc]")


def sig(text: str):
    return sorted(PLACEHOLDER_RE.findall(text))


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    data = json.load(open(src, encoding="utf-8"))
    bad = []
    table = {}
    for en, zh in data.items():
        if not isinstance(zh, str) or not zh:
            continue
        if sig(en) != sig(zh):
            bad.append((en, zh, sig(en), sig(zh)))
            continue
        if en != zh:
            table[en] = zh
    for en, zh, a, b in bad[:20]:
        print("占位符不一致: %r -> %r (%s vs %s)" % (en, zh, a, b))
    if bad:
        print("共 %d 条占位符不一致，已拒绝写入" % len(bad))
        return 1

    blob = plistlib.dumps(table, fmt=plistlib.FMT_BINARY, sort_keys=True)
    import base64
    b64 = base64.b64encode(blob).decode()
    lines = [b64[i:i + 240] for i in range(0, len(b64), 240)]
    with open(dst, "w", encoding="utf-8") as f:
        f.write("// 自动生成，勿手改：由 zh.json 编译而来\n")
        f.write('static const char kTSZHTableB64[] =\n')
        for ln in lines:
            f.write('    "%s"\n' % ln)
        f.write(";\n")
    print("词条 %d 条，plist %d 字节，头文件 %s" % (len(table), len(blob), dst))
    return 0


if __name__ == "__main__":
    sys.exit(main())