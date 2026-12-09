#!/usr/bin/env python3
"""Frida 验证：启动瞬间注入，把 Tailscale 读取的 Localizable.strings 换成中文表。"""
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
function log(o) { send(o); }
function b64decode(s) {
    var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    var lut = {};
    for (var i = 0; i < chars.length; i++) lut[chars[i]] = i;
    var out = [];
    var buf = 0, bits = 0;
    for (var i = 0; i < s.length; i++) {
        var c = s[i];
        if (c === '=') break;
        var v = lut[c];
        if (v === undefined) continue;
        buf = (buf << 6) | v;
        bits += 6;
        if (bits >= 8) { bits -= 8; out.push((buf >> bits) & 0xff); }
    }
    return out;
}
var DATA = null, DICT = null;
try {
    var bytes = b64decode(B64);
    var mem = Memory.alloc(bytes.length);
    mem.writeByteArray(bytes);
    DATA = ObjC.classes.NSData.dataWithBytes_length_(mem, bytes.length);
    var errPtr = Memory.alloc(Process.pointerSize);
    var plist = ObjC.classes.NSPropertyListSerialization.propertyListWithData_options_format_error_(DATA, 0, NULL, errPtr);
    DICT = plist;
    log({ev: "prepared", dataLen: DATA.length(), dictCount: DICT.count()});
} catch (e) {
    log({ev: "prepare-failed", err: String(e) + "\n" + e.stack});
}
function isTarget(p) {
    try { return p && String(p).indexOf("/Base.lproj/Localizable.strings") >= 0; } catch (e) { return false; }
}
function hook(cls, sel, kind, ret) {
    try {
        var m = ObjC.classes[cls][kind + " " + sel];
        if (!m) { log({ev: "missing", api: cls + " " + kind + sel}); return; }
        Interceptor.attach(m.implementation, {
            onEnter: function (a) {
                this.hit = isTarget(new ObjC.Object(a[2]));
                if (this.hit) log({ev: "hit", api: cls + " " + kind + sel, p: String(new ObjC.Object(a[2]))});
            },
            onLeave: function (r) {
                if (this.hit && ret === 'data' && DATA) r.replace(DATA);
                if (this.hit && ret === 'dict' && DICT) r.replace(DICT);
            }
        });
        log({ev: "hooked", api: cls + " " + kind + sel});
    } catch (e) { log({ev: "hookerr", api: cls + " " + kind + sel, err: String(e)}); }
}
if (ObjC.available) {
    hook("NSData", "dataWithContentsOfFile:", "+", "data");
    hook("NSData", "dataWithContentsOfFile:options:error:", "+", "data");
    hook("NSData", "dataWithContentsOfURL:", "+", "data");
    hook("NSData", "dataWithContentsOfURL:options:error:", "+", "data");
    hook("NSDictionary", "dictionaryWithContentsOfFile:", "+", "dict");
    hook("NSDictionary", "dictionaryWithContentsOfURL:", "+", "dict");
    hook("NSString", "stringWithContentsOfFile:encoding:error:", "+", "data");
}
""".replace("__B64__", b64)

dev = frida.get_device_manager().add_remote_device("127.0.0.1:27042")
pid = dev.spawn("io.tailscale.ipn.ios")
print("spawn", pid, flush=True)
sess = dev.attach(pid)
script = sess.create_script(JS)
script.on("message", lambda m, d: print("MSG", json.dumps(m, ensure_ascii=False)[:500], flush=True))
script.load()
dev.resume(pid)
print("resumed", flush=True)
time.sleep(int(sys.argv[1]) if len(sys.argv) > 1 else 40)