# TailscaleZH

Tailscale iOS 简体中文界面汉化（越狱）。

- BundleID / 包名：`com.knight914.tailscalezh`
- 当前版本：`0.0.1`
- 目标：Tailscale 1.102.4（iOS 16.4.1 / roothide 实测）；rootless 与 roothide 双环境分别出包
- 作者 / 维护者：knight914

## 原理

Tailscale 1.102 起，界面文案**不走 `NSBundle` 本地化 API**，而是启动时自行读取
`Tailscale.app/Base.lproj/Localizable.strings`（`key -> 文案` 的二进制 plist）查表。

因此本插件不改代码、不做注入，只替换三份资源：

| App 内文件 | 说明 |
|---|---|
| `Base.lproj/Localizable.strings` | 主词表，1028 条 key 全译 |
| `Localizable.stringsdict` | 复数规则（`%lld devices/accounts`） |
| `Settings.bundle/Root.plist` | iOS「设置」中的 Tailscale 面板 |

原文件会备份为 `*.orig-tszh`，卸载时由 `prerm` 还原。

词条覆盖：961 条唯一英文全部翻译，仅 18 条品牌/协议名保留英文
（Tailscale、Tailnet、Taildrop、MagicDNS、DERP、IPv4/IPv6、Tailnet Lock、TestFlight…）。

## 目录结构

```
TailscaleZH/
├── Makefile / Tweak.xm / TailscaleZH.plist   # 备用路线：theos 动态注入版
├── control                                    # 版本唯一来源（0.0.1）
├── resources/
│   ├── ts_loc.strings                         # Tailscale 原始词表（key -> 英文）
│   ├── zh.json                                # 英文 -> 中文 翻译表
│   ├── Localizable.stringsdict.zh.plist       # 中文复数表
│   └── Root.plist.zh.plist                    # 中文设置面板
├── packaging/
│   ├── postinst   # 安装后替换资源 + 备份
│   ├── prerm      # 卸载/升级前还原
│   ├── apply.sh   # 与 postinst 同逻辑，App 升级后重放
│   └── tszh-apply # /usr/local/bin 命令入口
├── tools/
│   ├── mkdeb.py       # data-only deb 打包（ar + control.tar.gz + data.tar.gz）
│   ├── build_strings.py
│   └── push_file.py   # Frida 推文件进 App 沙盒（仅临时调试用）
├── .github/workflows/build.yml
└── packages/          # 产物，git 忽略
```

## 构建

```bash
cd /var/minis/shared/github/TailscaleZH
python3 tools/mkdeb.py 0.0.1 both     # 或 rootless / roothide
ls packages/
# com.knight914.tailscalezh_0.0.1_iphoneos-arm64.deb    (rootless)
# com.knight914.tailscalezh_0.0.1_iphoneos-arm64e.deb   (roothide)
```

`control` 是版本唯一来源，`mkdeb.py` 的第一个参数必须与之一致；每次新构建递增末位，
失败的构建同样占用版本号，不复用。

## 安装

```bash
# roothide
sudo /var/jb/usr/bin/dpkg -i com.knight914.tailscalezh_0.0.1_iphoneos-arm64e.deb
# rootless
sudo /var/jb/usr/bin/dpkg -i com.knight914.tailscalezh_0.0.1_iphoneos-arm64.deb
```

安装后会自动 `killall Tailscale`，重开 App 即中文。

## 卸载与还原

```bash
sudo /var/jb/usr/bin/dpkg -r com.knight914.tailscalezh
```

`prerm` 会把 `*.orig-tszh` 备份还原回 App，并清理备份文件。

## App 升级后

App Store 更新会覆盖词表，重新应用：

```bash
sudo tszh-apply
```

（等价于执行 `/Library/Application Support/TailscaleZH/apply.sh`，
roothide 下为 `/var/jb/Library/Application Support/TailscaleZH/apply.sh`。）

## 已知限制

- 修改 App 包内资源会使 App Store 签名失效；越狱环境（amfid 已 patch）下实测可正常启动，
  rootless 环境未做真机验收，标注为「仅编译验证」。
- iOS「设置 → VPN」中的配置名、系统通知文案由系统持有，未处理。
- 出口节点、Tailnet Lock 等页面文案随词表生效，但 Go 内核返回的动态状态串不做处理。

## 注入版（0.0.4，推荐）

不修改 App 包，纯运行时注入；Sileo 安装即生效，卸载即恢复英文。

```bash
sudo /var/jb/usr/bin/dpkg -i packages/com.knight914.tailscalezh-inject_0.0.4_iphoneos-arm64e.deb
# 卸载
sudo /var/jb/usr/bin/dpkg -r com.knight914.tailscalezh.inject
```

**机制**：hook `-[NSBundle localizedStringForKey:value:table:]`（及 4 参数重载）。
Tailscale 的 SwiftUI 界面在启动时用 `NSLocalizedString` 查表，返回英文原文后由本插件
用内嵌的 961 条对照表替换成中文；未收录词条原样返回。

**实测**（iOS 16.4.1 / roothide / Tailscale 1.102.4 / ElleKit 注入）：

- App 包内 `Localizable.strings` 保持原版英文（86141 字节），未做任何替换
- 注入后界面为中文：`已连接 / 未连接 / 出口节点 / 搜索… / 连接`

**注意**：需要在该 App 的「启用插件注入」开关打开（Choicy / RootHide 注入管理器），
否则 dylib 不会被加载。可用 Frida 验证：进程模块表里应出现 `TailscaleZH.dylib`。

**已知限制**：`NSData/NSDictionary` 文件读取 hook 与 `open/read/mmap` interpose 在
`dlopen` 注入路径下不生效（dyld 不应用 interpose、`RTLD_NEXT` 为 NULL），保留仅为
TrollFools（`LC_LOAD_DYLIB`）路径备用；实际起作用的是 NSBundle 层。

## 0.0.19（当前稳定版，纯注入）

三层钩子，均可在 ElleKit（`dlopen`）注入下生效：

| 层 | API | 启动期命中 |
|---|---|---|
| Objective-C | `-[NSBundle localizedStringForKey:value:table:]`（含子类） | ~238 次 |
| CoreFoundation | `CFBundleCopyLocalizedString`（经 `MSHookFunction`） | ~238 次 |
| 属性列表 | `CFPropertyListCreateWithData`（先 `CFGetTypeID` 判字典） | 1 次 |

词表：1028→1108 条 key（Tailscale 1.106.4），961→1051 条英文对照，仅品牌/协议名保留英文。

**已知限制**：主界面「Exit Node」这一行标题在 1.106.4 中不走上述任何 API（用 `open/read/mmap`
强行喂表会让它回落到裸 key `exitNode`，更糟），因此保持英文。要覆盖它只能用资源替换
（`com.knight914.tailscalezh` 0.0.1 系列）。
