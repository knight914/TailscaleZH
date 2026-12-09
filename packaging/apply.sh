#!/bin/sh
# TailscaleZH —— 安装后把中文资源写入 Tailscale.app
# 适配 rootless（/var/jb）与 roothide（jbroot 映射）两种布局，不写死单一前缀
set -e

DATA=""
for d in "/var/jb/Library/Application Support/TailscaleZH" \
         "/Library/Application Support/TailscaleZH"; do
    [ -f "$d/Localizable.strings" ] && DATA="$d" && break
done

if [ -z "$DATA" ]; then
    echo "[TailscaleZH] 找不到资源目录，跳过替换"
    exit 0
fi

APP=""
for p in /var/containers/Bundle/Application/*/Tailscale.app; do
    [ -d "$p" ] || continue
    if [ -x "$p/Tailscale" ]; then APP="$p"; break; fi
done

if [ -z "$APP" ]; then
    echo "[TailscaleZH] 未安装 Tailscale，跳过资源替换"
    exit 0
fi

BACKUP=1
install_one() {
    # $1=目标文件  $2=中文资源
    [ -f "$2" ] || return 0
    if [ -f "$1" ] && [ ! -f "$1.orig-tszh" ]; then cp -p "$1" "$1.orig-tszh"; fi
    cp "$2" "$1"
    chmod 644 "$1"
    echo "[TailscaleZH] 替换 $(basename "$1")"
}

install_one "$APP/Base.lproj/Localizable.strings"       "$DATA/Localizable.strings"
install_one "$APP/Localizable.stringsdict"              "$DATA/Localizable.stringsdict.zh.plist"
install_one "$APP/Settings.bundle/Root.plist"           "$DATA/Root.plist.zh.plist"

killall -9 Tailscale 2>/dev/null || true
echo "[TailscaleZH] 完成：$APP"
exit 0