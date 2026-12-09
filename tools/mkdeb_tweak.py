#!/usr/bin/env python3
"""注入版打包：dylib + filter plist 装入 DynamicLibraries（Sileo 安装）"""
import io, os, sys, tarfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PKG = os.path.join(ROOT, "packaging-tweak")
OUT = os.path.join(ROOT, "packages")
PKGID = "com.knight914.tailscalezh"
ARCH = {"rootless": "iphoneos-arm64", "roothide": "iphoneos-arm64e"}

def add_file(t, name, data, mode=0o644, mtime=None):
    ti = tarfile.TarInfo(name); ti.size = len(data); ti.mode = mode
    ti.mtime = mtime or int(time.time()); ti.uid = ti.gid = 0
    ti.uname, ti.gname = "root", "wheel"
    t.addfile(ti, io.BytesIO(data))

def add_dir(t, name):
    ti = tarfile.TarInfo(name); ti.type = tarfile.DIRTYPE; ti.mode = 0o755
    ti.mtime = int(time.time()); ti.uid = ti.gid = 0
    ti.uname, ti.gname = "root", "wheel"
    t.addfile(ti)

def ar_member(name, data):
    hdr = b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (
        name.encode(), int(time.time()), 0, 0, b"100644", len(data))
    return hdr + data + (b"\n" if len(data) % 2 else b"")

def build(version, env):
    arch = ARCH[env]
    dylib = open(os.path.join(ROOT, "build", "TailscaleZH.dylib"), "rb").read()
    plist = open(os.path.join(ROOT, "TailscaleZH.plist"), "rb").read()
    post = open(os.path.join(PKG, "postinst"), "rb").read()
    pre = open(os.path.join(PKG, "prerm"), "rb").read()
    control = ("Package: %s\nName: Tailscale 汉化（注入版）\nVersion: %s\nArchitecture: %s\n"
               "Description: Tailscale iOS 中文界面（运行时注入，Android 无需改包）\n"
               "Maintainer: knight914\nAuthor: knight914\nSection: Tweaks\nPriority: optional\n"
               % (PKGID + ".inject", version, arch))
    cbuf = io.BytesIO()
    with tarfile.open(fileobj=cbuf, mode="w:gz", format=tarfile.GNU_FORMAT) as t:
        add_file(t, "./control", control.encode())
        add_file(t, "./postinst", post, 0o755)
        add_file(t, "./prerm", pre, 0o755)
    dbuf = io.BytesIO()
    with tarfile.open(fileobj=dbuf, mode="w:gz", format=tarfile.GNU_FORMAT) as t:
        for d in ("./Library", "./Library/MobileSubstrate", "./Library/MobileSubstrate/DynamicLibraries"):
            add_dir(t, d)
        add_file(t, "./Library/MobileSubstrate/DynamicLibraries/TailscaleZH.dylib", dylib, 0o755)
        add_file(t, "./Library/MobileSubstrate/DynamicLibraries/TailscaleZH.plist", plist)
    blob = b"!<arch>\n" + ar_member("debian-binary", b"2.0\n") + \
           ar_member("control.tar.gz", cbuf.getvalue()) + ar_member("data.tar.gz", dbuf.getvalue())
    os.makedirs(OUT, exist_ok=True)
    p = os.path.join(OUT, "%s-%s_%s_%s.deb" % (PKGID, "inject", version, arch))
    open(p, "wb").write(blob)
    print(env, p, len(blob))

if __name__ == "__main__":
    v = sys.argv[1] if len(sys.argv) > 1 else "0.0.2"
    e = sys.argv[2] if len(sys.argv) > 2 else "both"
    for x in (["rootless", "roothide"] if e == "both" else [e]):
        build(v, x)
