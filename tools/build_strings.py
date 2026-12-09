#!/usr/bin/env python3
"""由原始 Localizable.strings + 译文 zh.json 生成 TableData.h

- zh.json  : {"英文原文": "中文"}
- 原始词表: Tailscale.app/Base.lproj/Localizable.strings（key -> 英文文案）
- 输出    : 同 key -> 中文的二进制 plist，base64 后写进 TableData.h

用法: python3 tools/build_strings.py ts_loc.strings zh.json TableData.h
"""
import base64
import json
import plistlib
import re
import sys

PH = re.compile(r"%#@\w+@|%\d+\$[@dsfc]|%[@dsfc]|%\d+[@dsfc]")


def sig(s):
    return sorted(PH.findall(s))


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        return 2
    orig_path, zh_path, out_path = sys.argv[1:4]
    orig = plistlib.load(open(orig_path, "rb"))
    zh = json.load(open(zh_path, encoding="utf-8"))

    out = {}
    missing = []
    badph = []
    for k, en in orig.items():
        if en in zh:
            t = zh[en]
            if sig(en) != sig(t):
                badph.append((k, en, t))
                continue
            out[k] = t
        else:
            missing.append((k, en))
            out[k] = en

    blob = plistlib.dumps(out, fmt=plistlib.FMT_BINARY, sort_keys=True)
    b64 = base64.b64encode(blob).decode()
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("// 自动生成，勿手改（tools/build_strings.py）\n")
        f.write("static const char kTSZHTableB64[] =\n")
        for i in range(0, len(b64), 240):
            f.write('    "%s"\n' % b64[i:i + 240])
        f.write(";\n")

    print("词条: %d 条，已翻译 %d，保持英文 %d，占位符冲突 %d" %
          (len(out), len(out) - len(missing), len(missing), len(badph)))
    for k, en, t in badph[:10]:
        print("  占位符冲突: %s | %r -> %r" % (k, en, t))
    for k, en in missing[:15]:
        print("  未译: %s = %r" % (k, en))
    print("输出: %s (%d 字节 plist)" % (out_path, len(blob)))
    return 0


if __name__ == "__main__":
    sys.exit(main())