# TailscaleZH

Tailscale iOS 简体中文界面汉化插件（越狱）。适用于 **roothide / rootless** 越狱，iOS 15+，Tailscale 1.102.x 实测。

## 原理

Tailscale iOS（1.102 起）界面文案不走 `NSBundle` 本地化 API，而是启动时自行读取
`Tailscale.app/Base.lproj/Localizable.strings`（`key -> 文案` 表）。

本插件不修改 App 包体、不破坏签名，而是在运行时拦截读取该文件的入口，返回内嵌的中文词表：

- `+[NSData dataWithContentsOfFile:]` / `...URL:` 系列
- `+[NSDictionary dictionaryWithContentsOfFile:]` / `...URL:` 系列
- `+[NSString stringWithContentsOfFile:encoding:error:]`
- `-[NSBundle pathForResource:ofType:]` / `URLForResource:withExtension:`（改指向内嵌词表落盘副本）
- `-[NSBundle localizedStringForKey:value:table:]`（兜底）

App 升级后新增词条自动回落英文，不会崩溃。

## 安装

```bash
# roothide（本机）
sudo /var/jb/usr/bin/dpkg -i com.knight914.tailscalezh_*.deb
# 或直接把 dylib 放进注入目录
sudo cp TailscaleZH.dylib "/var/containers/Bundle/Application/.jbroot-<HASH>/Library/MobileSubstrate/DynamicLibraries/"
sudo cp TailscaleZH.plist  "/var/containers/Bundle/Application/.jbroot-<HASH>/Library/MobileSubstrate/DynamicLibraries/"
killall -9 Tailscale
```

## 卸载

```bash
sudo /var/jb/usr/bin/dpkg -r com.knight914.tailscalezh
killall -9 Tailscale
```

## 词表维护

- `zh.json`：英文原文 → 中文译文
- `tools/build_strings.py`：把 `ts_loc.strings`（App 原始词表，`key -> 英文`）与 `zh.json`
  合成 `key -> 中文` 的二进制 plist，再 base64 写进 `TableData.h`
- 修改词表后重新 `make package` 即可

## 构建

GitHub Actions（`.github/workflows/build.yml`）：macos-14 + theos，产出
`tailscalezh-roothide` / `tailscalezh-rootless` 两个 deb 与 dylib。