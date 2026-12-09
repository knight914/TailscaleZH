#!/usr/bin/env python3
"""把本机文件推进 Tailscale 的沙盒临时目录（Frida File API，绕开 stdin 限制）。"""
import base64
import json
import sys
import time

import frida

src = sys.argv[1]
dst = sys.argv[2]
b64 = base64.b64encode(open(src, "rb").read()).decode()

js = r"""
var B64 = "__B64__", DST = "__DST__";
function b64d(s){var C="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";var L={};for(var i=0;i<C.length;i++)L[C[i]]=i;var o=[],b=0,n=0;
for(var i=0;i<s.length;i++){var c=s[i];if(c==='=')break;var v=L[c];if(v===undefined)continue;b=(b<<6)|v;n+=6;if(n>=8){n-=8;o.push((b>>n)&0xff);}}return o;}
var bytes=b64d(B64);
var f=new File(DST,"wb"); f.write(bytes); f.flush(); f.close();
send({ok:true, len:bytes.length, path:DST, exists:new File(DST).exists()});
""".replace("__B64__", b64).replace("__DST__", dst)

dev = frida.get_device_manager().add_remote_device("127.0.0.1:27042")
procs = [p for p in dev.enumerate_processes() if p.name == "Tailscale"]
if not procs:
    print("Tailscale 未运行", file=sys.stderr)
    sys.exit(1)
sess = dev.attach(procs[0].pid)
sc = sess.create_script(js)
sc.on("message", lambda m, d: print(json.dumps(m.get("payload"), ensure_ascii=False), flush=True))
sc.load()
time.sleep(3)