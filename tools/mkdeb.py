#!/usr/bin/env python3
"""TailscaleZH 打包器（data-only deb，不依赖 dpkg-deb）

用法:
  python3 tools/mkdeb.py <版本> [rootless|roothide|both]

说明:
  - rootless → Architecture: iphoneos-arm64，安装前缀 /var/jb
  - roothide → Architecture: iphoneos-arm64e，前缀由 jbroot 映射，脚本内按 dpkg 实际解包位置查找
  - 两种变体内容一致（纯资源，无可执行文件），差异只在架构字段与包名后缀
"""
import io
import json
import os
import plistlib
import sys
import tarfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "resources")
PKG = os.path.join(ROOT, "packaging")
OUT = os.path.join(ROOT, "packages")
PKGID = "com.knight914.tailscalezh"

ARCH = {
    "rootless": "iphoneos-arm64",
    "roothide": "iphoneos-arm64e",
}


def build_table():
    """resources/zh.json + ts_loc.strings -> key -> 中文 的二进制 plist"""
    orig = plistlib.load(open(os.path.join(RES, "ts_loc.strings"), "rb"))
    zh = json.load(open(os.path.join(RES, "zh.json"), encoding="utf-8"))
    table = {k: zh.get(v, v) for k, v in orig.items()}
    return plistlib.dumps(table, fmt=plistlib.FMT_BINARY, sort_keys=True), table


def add_file(tar, name, data, mode=0o644):
    ti = tarfile.TarInfo(name)
    ti.size = len(data)
    ti.mode = mode
    ti.mtime = int(time.time())
    ti.uid = ti.gid = 0
    ti.uname, ti.gname = "root", "wheel"
    tar.addfile(ti, io.BytesIO(data))


def add_dir(tar, name):
    ti = tarfile.TarInfo(name)
    ti.type = tarfile.DIRTYPE
    ti.mode = 0o755
    ti.mtime = int(time.time())
    ti.uid = ti.gid = 0
    ti.uname, ti.gname = "root", "wheel"
    tar.addfile(ti)


def ar_member(name, data):
    hdr = b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (
        name.encode(), int(time.time()), 0, 0, b"100644", len(data))
    return hdr + data + (b"\n" if len(data) % 2 else b"")


def build(version, env):
    arch = ARCH[env]
    table_blob, table = build_table()
    sdzh = open(os.path.join(RES, "Localizable.stringsdict.zh.plist"), "rb").read()
    rootzh = open(os.path.join(RES, "Root.plist.zh.plist"), "rb").read()
    postinst = open(os.path.join(PKG, "postinst"), "rb").read()
    prerm = open(os.path.join(PKG, "prerm"), "rb").read()
    applys = open(os.path.join(PKG, "apply.sh"), "rb").read()
    wrapper = open(os.path.join(PKG, "tszh-apply"), "rb").read()

    control = (
        "Package: %s\n"
        "Name: Tailscale 汉化\n"
        "Version: %s\n"
        "Architecture: %s\n"
        "Description: Tailscale iOS 简体中文界面汉化（写入中文资源，卸载自动还原）\n"
        "Maintainer: knight914\n"
        "Author: knight914\n"
        "Section: Tweaks\n"
        "Priority: optional\n"
    ) % (PKGID, version, arch)

    cbuf = io.BytesIO()
    with tarfile.open(fileobj=cbuf, mode="w:gz", format=tarfile.GNU_FORMAT) as t:
        add_file(t, "./control", control.encode())
        add_file(t, "./postinst", postinst, 0o755)
        add_file(t, "./prerm", prerm, 0o755)

    dbuf = io.BytesIO()
    with tarfile.open(fileobj=dbuf, mode="w:gz", format=tarfile.GNU_FORMAT) as t:
        for d in ("./Library", "./Library/Application Support",
                  "./Library/Application Support/TailscaleZH",
                  "./usr", "./usr/local", "./usr/local/bin"):
            add_dir(t, d)
        base = "./Library/Application Support/TailscaleZH/"
        add_file(t, base + "Localizable.strings", table_blob)
        add_file(t, base + "Localizable.stringsdict.zh.plist", sdzh)
        add_file(t, base + "Root.plist.zh.plist", rootzh)
        add_file(t, base + "apply.sh", applys, 0o755)
        add_file(t, "./usr/local/bin/tszh-apply", wrapper, 0o755)

    blob = b"!<arch>\n"
    blob += ar_member("debian-binary", b"2.0\n")
    blob += ar_member("control.tar.gz", cbuf.getvalue())
    blob += ar_member("data.tar.gz", dbuf.getvalue())

    os.makedirs(OUT, exist_ok=True)
    name = "%s_%s_%s.deb" % (PKGID, version, arch)
    path = os.path.join(OUT, name)
    open(path, "wb").write(blob)
    print("%-9s %s  (%d 字节, 词条 %d)" % (env, path, len(blob), len(table)))
    return path


def main():
    version = sys.argv[1] if len(sys.argv) > 1 else "0.0.1"
    env = sys.argv[2] if len(sys.argv) > 2 else "both"
    targets = ["rootless", "roothide"] if env == "both" else [env]
    for e in targets:
        if e not in ARCH:
            print("未知环境:", e)
            return 2
        build(version, e)
    return 0


if __name__ == "__main__":
    sys.exit(main())