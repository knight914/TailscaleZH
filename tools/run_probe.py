#!/usr/bin/env python3
"""attach 到 Tailscale，加载 probe_loc.js，把消息写成 JSONL。"""
import json
import sys
import time

import frida

TARGET = sys.argv[1] if len(sys.argv) > 1 else "Tailscale"
DURATION = int(sys.argv[2]) if len(sys.argv) > 2 else 120
OUT = sys.argv[3] if len(sys.argv) > 3 else "/tmp/probe.jsonl"

dev = frida.get_device_manager().add_remote_device("127.0.0.1:27042")
sec = None
for p in dev.enumerate_processes():
    if p.name == TARGET:
        sec = dev.attach(p.pid)
        break
if sec is None:
    print("process not found", file=sys.stderr)
    sys.exit(1)

f = open(OUT, "a", buffering=1)


def on_message(msg, data):
    if msg.get("type") == "send":
        f.write(json.dumps(msg["payload"], ensure_ascii=False) + "\n")
    else:
        f.write(json.dumps({"error": str(msg)}, ensure_ascii=False) + "\n")


script = sec.create_script(open("/root/tszh/tools/probe_loc.js", encoding="utf-8").read())
script.on("message", on_message)
script.load()
print("hooked", TARGET, "for", DURATION, "s ->", OUT, flush=True)
time.sleep(DURATION)
f.flush()
print("done", flush=True)