#!/usr/bin/env python3
"""Frida 验证 v2：写中文词表到 App 沙盒临时目录，并 hook open/openat/fopen 重定向读取。"""
import base64
import json
import plistlib
import sys
import time

import frida

orig = plistlib.load(open("/root/tszh/ts_loc.strings", "rb"))
zh = json.load(open("/root/tszh/zh.json", encoding="utf-8"))
table = {k: zh.get(v, v) for k, v in orig.items()}
b64 = base64.b64encode(plistlib.dumps(table, fmt=plistlib.FMT_BINARY, sort_keys=True)).decode()
print("词表 %d 条, base64 %d" % (len(table), len(b64)), flush=True)

JS = r"""
var B64 = "__B64__";
var TMP = "/private/var/mobile/Containers/Data/Application/5CE2EDEA-9A0E-4BA2-A94D-DC13B79F9695/tmp/tszh.strings";
function log(o) { send(o); }
function b64decode(s) {
    var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    var lut = {}; for (var i = 0; i < chars.length; i++) lut[chars[i]] = i;
    var out = [], buf = 0, bits = 0;
    for (var i = 0; i < s.length; i++) {
        var c = s[i]; if (c === '=') break;
        var v = lut[c]; if (v === undefined) continue;
        buf = (buf << 6) | v; bits += 6;
        if (bits >= 8) { bits -= 8; out.push((buf >> bits) & 0xff); }
    }
    return out;
}
var BYTES = null, WROTE = false;
function ensureFile() {
    if (WROTE) return;
    try {
        if (!BYTES) BYTES = b64decode(B64);
        var f = new File(TMP, "wb");
        f.write(BYTES); f.flush(); f.close();
        WROTE = true;
        log({ev: "wrote", path: TMP, len: BYTES.length});
    } catch (e) { log({ev: "write-failed", err: String(e)}); }
}

var SUFFIX = "/Base.lproj/Localizable.strings";
function isT(p) {
    try { return p && p.indexOf(SUFFIX) >= 0; } catch (e) { return false; }
}
function hookFN(name, argIdx, retFd) {
    var addr = Module.findExportByName(null, name);
    if (!addr) { log({ev: "no-export", name: name}); return; }
    Interceptor.attach(addr, {
        onEnter: function (a) {
            try {
                var p = a[argIdx].readUtf8String();
                if (isT(p)) {
                    ensureFile();
                    this.flags = (name === "openat") ? a[2].toInt32() : a[1].toInt32();
                    log({ev: "hit", fn: name, p: p, flags: this.flags});
                    a[argIdx] = Memory.allocUtf8String(TMP);
                    this.hit = true;
                }
            } catch (e) {}
        },
        onLeave: function (r) {
            if (this.hit) {
                var e = 0;
                try { e = new NativeFunction(Module.findExportByName(null, "__error"), "pointer", [])(); e = e.readS32(); } catch (x) {}
                log({ev: "ret", fn: name, fd: r.toInt32(), errno: e});
            }
        }
    });
    log({ev: "hooked", fn: name});
}
if (ObjC.available) {
    hookFN("open", 0);
    hookFN("openat", 1);
    hookFN("fopen", 0);
    hookFN("access", 0);
    hookFN("stat", 0);
}
""".replace("__B64__", b64)

dev = frida.get_device_manager().add_remote_device("127.0.0.1:27042")
pid = dev.spawn("io.tailscale.ipn.ios")
print("spawn", pid, flush=True)
sess = dev.attach(pid)
script = sess.create_script(JS)
script.on("message", lambda m, d: print("MSG", json.dumps(m, ensure_ascii=False)[:400], flush=True))
script.load()
dev.resume(pid)
print("resumed", flush=True)
time.sleep(int(sys.argv[1]) if len(sys.argv) > 1 else 40)