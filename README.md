# cupsprint · CUPS 网络打印服务（fnOS · Debian 12 · x86_64 + arm64 通用）

把插在 NAS 上的 USB 打印机变成手机能直接打印的网络打印机：iPhone / iPad 在系统打印面板里直接勾到，Android 通过默认打印服务发现，Windows / macOS 可用 `ipp://` / `ipps://` 手动添加。

打印机本身不需要有网口，也不需要支持 AirPrint —— 广播与协议转换都在 NAS 上完成。安装后在 fnOS 桌面点「网络打印」图标，可以在应用内页面里看到当前队列、状态和打印地址，不额外监听任何端口。
> **1.3.2**：页面首屏直接出骨架，状态快照由 root 侧后台异步补；动态区每 8 秒局部同步，不再整页重载。1.3.1 的 631 监听收敛与「停止」回收保持不变。
> **1.3.0 起改名**：应用标识、命令、安装路径、systemd 单元、Bonjour 服务名统一为 `cupsprint`（旧名 `s2print` 不再保留软链）。1.2.3 及更早的产物与代码仍以 `s2print-*` 名归档在 `Previous_Versions/`，仅作历史回溯。从旧版升级请先在应用中心卸载 `s2print`，再装 `cupsprint`，避免两套单元与广播文件并存。

## 目录

```
CUPS网络打印/
├── 网络打印机设计文档.html              完整设计文档（架构、协议、驱动矩阵、故障矩阵、校验记录）
├── 打印机兼容性清单.html                机型查询入口、随包驱动覆盖范围、splix/brlaser 完整机型表
├── README.md                            本文件
├── src/                                 源码（打包的唯一来源）
│   ├── bin/cupsprint                      主程序（bash，1778 行，含安装器与全部子命令）
│   ├── etc/{cupsprint.conf,cupsd.conf,cups-files.conf}
│   ├── systemd/                         cupsprint / rescan / health(.service+.timer)
│   ├── udev/99-cupsprint.rules            插拔即重扫
│   ├── ui/                              应用内页面（config 入口声明 / index.cgi / index.html / images）
│   └── README.md                        包内说明（会装进 /usr/local/cupsprint）
├── build/
│   ├── build.ps1                        打 .run（参数 -Version）
│   ├── build-fpk.ps1                    打 .fpk（参数 -Version / -Platform）
│   ├── fpk-template/                    manifest、config/{privilege,resource}、wizard/install、cmd/×9、双套图标
│   └── tools/fnpack.exe                 fnOS 官方打包器 1.3.3（Windows x64）
└── dist/
    ├── cupsprint-1.3.2-all.fpk          应用中心签名包：全平台（59,878 B）
    ├── cupsprint-1.3.2-all.fpk.sha256
    ├── cupsprint-1.3.2-all.fpk.contents.txt
    ├── cupsprint-1.3.2-x86.fpk          签名包，仅平台声明为 x86（59,873 B）
    ├── cupsprint-1.3.2-arm.fpk          签名包，仅平台声明为 arm（59,882 B）
    ├── cupsprint-1.3.2.run              自解压安装包，与架构无关（86,247 B）
    └── cupsprint-1.3.2.run.sha256
```

`dist/` 是本地构建输出，对外下载以 Releases 资产为准（见「下载」）。1.3.2 三平台包与自解压包用同一张开发者证书签名（`RSA-SHA256`，证书 DER `e80b8ebd…`，有效期不变）；完整指纹见下方「产物校验值」，1.3.1 / 1.3.0 的指纹留作追溯。
```

## 下载

安装包只通过 **[Releases](https://github.com/hapsunnie/fnos-CUPS-printer/releases)** 发布。每个版本附以下资产，全部可用旁边的 `.sha256` 复核：

| 资产 | 内容 |
| --- | --- |
| `cupsprint-<版本>-all.fpk` | 应用中心签名包，平台声明 `all`，x86_64 / arm64 通用（**推荐**） |
| `cupsprint-<版本>-x86.fpk` / `-arm.fpk` | 同一份载荷，仅平台声明收紧为 x86 / arm，供应用中心做架构校验的机型使用 |
| `cupsprint-<版本>.run` | 自解压安装包，与架构无关；不依赖应用中心，可在 SSH 里直接装 |
| `*.sha256` / `*.fpk.contents.txt` | 下载校验与包内逐文件指纹 |

仓库里的 `dist/` 只是本地构建输出，不作为下载入口；旧版本的包在 Releases 页对应 tag 的 Assets 里，`Previous_Versions/` 仅保留源码级历史。

## 安装

### 形态一：fnOS 应用中心（推荐）

1. 从 Releases 下载 `cupsprint-<当前版本>-all.fpk`（x86_64、arm64 都用这一个；若应用中心对平台声明有额外校验，改用同名 `-x86` / `-arm` 包），先按 `.sha256` 校验一次；
2. fnOS → 应用中心 → 右上「手动安装」→ 选择该 fpk；
3. 装完即生效，插上打印机会自动建队列，桌面出现「网络打印」图标。

`install_type=root`（装到系统分区），`ctl_stop=true`：应用中心显示运行状态与启停按钮。点「停止」只回收应用自有的东西——摘掉 `/var/lib/cupsprint/enabled`、`disable --now` 自带的 `cupsprint-health.timer` 与 `cupsprint-action.path`、停掉四个自有单元；系统 `cups.service` 是共享服务，不在这条链上被启停，该机其它打印队列照常可用。停止态下重启或 USB 热插拔都不会把自有单元拉起来（`ConditionPathExists` 门控），重新「启动」仍走应用中心。卸载时按提示决定是否保留队列与备份。

命令行安装：已装过本应用时 `appcenter-cli install-fpk` 只回一句 `is installed`、不会升级；把 fpk 解开成开发目录后用 `appcenter-cli install-local -d <目录>`（目录里需有 `manifest`、`cmd/`、`config/`、`wizard/`、`app/`，其中 `app.tgz` 要展开成 `app/`），它会走完整的卸载→安装流程。

### 平台说明（为什么一个包能跑两种架构）

载荷全部是 bash 脚本、CUPS 配置、systemd/udev 单元与 HTML/CGI 页面，**没有任何编译产物或架构相关二进制**；驱动靠运行时 `apt` 从发行版仓库装，装哪套由设备自身架构决定。所以同一份 `app.tgz` 在 x86_64 与 arm64 上完全一致（逐文件 SHA256 三个包零差异），差别只在 `manifest` 的 `platform` 一行：

| 包 | `manifest` 平台 | 适用 |
|---|---|---|
| `-all.fpk` | `all` | 任意架构都可装（Docker 类应用同样用这个值），**推荐** |
| `-x86.fpk` | `x86` | 只允许 x86_64 设备安装 |
| `-arm.fpk` | `arm` | 只允许 arm64 设备安装 |

安装器预检对 x86_64 / arm64 都视为受支持，其它架构只告警不阻断。

### 631 监听面（IPv4 默认 / IPv6 按需）

`cupsd.conf` 的监听段由本应用托管，出厂只有 IPv4：

```cupsd.conf
# >>> cupsprint-listen
Listen 0.0.0.0:631
# <<< cupsprint-listen
```

- 不再使用 CUPS 的 `Port 631`：该指令等价于同时监听 `0.0.0.0` 与 `[::]`，会让公网 IPv6 直连 631。
- IPv6 由 `CP_LISTEN_IPV6` 决定，默认 `no`；安装向导以二选一呈现监听范围（默认选中「仅 IPv4（推荐）」），选「IPv4 + IPv6」时才追加 `Listen [::]:631`。装完还能在「应用设置」里改同一项（保存即生效），或执行 `cupsprint ipv6 on|off`。
- 存量机器随时切：`cupsprint ipv6 on|off|status`。切换后自动重渲染配置并跑 `cupsd -t` 自检，自检不过自动回退仅 IPv4，不会把 CUPS 弄成起不来。
- 渲染幂等：重复执行不会叠加 `Listen` 行，老配置里残留的 `Port 631` 会被就地注释。
- `cupsprint doctor` / `status` 直接打印 `631 地址` 与 IPv6 开关状态，可用 `ss -lnt` 对照取证。

### 形态二：自解压包（Release 资产 `cupsprint-<版本>.run`）

```bash
sha256sum -c cupsprint-1.3.2.run.sha256
sudo ./cupsprint-1.3.2.run --self-test     # 逐文件比对包内清单
sudo ./cupsprint-1.3.2.run                 # 交互确认后安装
sudo ./cupsprint-1.3.2.run --dry-run --yes # 只看不动
sudo ./cupsprint-1.3.2.run --offline-dir /path/to/debs  # 无外网时装依赖
sudo ./cupsprint-1.3.2.run --ipv6 on       # 需要 IPv6 客户端时打开 [::]:631
```

两种形态的安装落点一致：程序 `/usr/local/cupsprint`、CLI `/usr/local/bin/cupsprint`、配置 `/etc/cupsprint/cupsprint.conf`、CUPS 备份 `/var/lib/cupsprint/backup/<时间戳>`。可以互相覆盖。差别只有一处：`.run` 载荷是 12 个运行文件，**不含 `ui/` 页面四文件**（自检报 `12 个文件`）；应用内页面由 `.fpk` 携带并在 fnOS 桌面挂载。两种形态都会写状态快照 `/var/lib/cupsprint/ui.tsv`，`.run` 形态只是没有桌面入口。

## 应用内页面

入口：fnOS 桌面 →「网络打印」图标，以应用内窗口（iframe）打开，**不新开浏览器标签、不监听独立端口**。

实现方式：页面走 fnOS 自带的同源 CGI 路径 `/cgi/ThirdParty/cupsprint/index.cgi/`，由 `app/ui/index.cgi` 现场读取状态快照 `/var/lib/cupsprint/ui.tsv` 渲染 HTML。快照由 root 侧在这些时机刷新：

| 时机 | 触发者 |
|---|---|
| 安装完成 | `install_callback` → `cupsprint __install` |
| 插拔打印机 / 重扫 | `udev` → `cupsprint-rescan.service` |
| 每 5 分钟巡检 | `cupsprint-health.timer` |
| 手动 | `sudo cupsprint ui-snapshot`，或页面右上「刷新」 |

页面内容：三格状态（CUPS 服务 / 631 监听 / Bonjour 广播数量）、每台打印机一张卡片（机型名、队列名、USB 接口、驱动、状态、排队作业数、广播与彩色/双面能力、`ipp://` 与 `ipps://` 打印地址）、以及「已插上、等待入列」的设备。动态区每 8 秒拉一次 `./?fmt=frag` 局部片段同步（窗口隐藏时暂停、正在输入的控件不会被覆盖），首屏只出骨架，不等任何 CUPS 查询。

页面写操作：四个动词走「请求文件 + 白名单 drain」——页面进程从不执行命令，点按钮只把 `动词 + 枚举参数` 写进 `/var/lib/cupsprint/action/q/*.req`，由 root 侧 `cupsprint-action.path` 触发 `cupsprint action-drain` 执行，结果写 `result.tsv` 回显。档位由 `/etc/cupsprint/cupsprint.conf` 的 `CP_WEB_ACTIONS` 控制：

| 值 | 页面可用 |
|---|---|
| `off` | 纯只读，一个按钮都不渲染 |
| `safe` | 重新扫描、打印测试页 |
| `full`（默认） | 再加 删除队列、换驱动 |

动作全部可逆（删队列后插拔 USB 或点「立即扫描」即同名重建），且动词白名单、队列名双校验、驱动只能取自 `lpinfo -m` 实测枚举、请求 120 秒 TTL、drain 侧 `flock` 互斥。真实执行痕迹在 `/var/log/cupsprint/action.log`，含 `from=<IP> ua=<UA>`——fnOS 页面由入口 `allUsers` 决定可见范围，CGI 拿不到登录账号，IP 是唯一可用的审计维度。

结果回显：POST 后 CGI 原地轮询 `result.tsv` 最多 4 秒（通常 0.5～2 秒就有结果，一次重载直接带结果回来）；drain 执行期间落 `$ADIR/busy`；页面按 8 秒节拍拉 `?fmt=frag`，写请求那次仍在 CGI 里原地等结果（最多 4 秒）后 303 回跳。

入口声明的四条硬要求（照 fnOS 官方 `fnpack create` 模板）：`manifest` 里 `ctl_stop=true` 才会显示运行状态与「打开」，`ctl_stop=false` 会被当成无进程应用、点了没反应；`ui/config` 走同源反代时**不声明 `port`**（写空串会拼出坏 URL）；图标必须叫 `images/icon-{0}.png` 且落盘为 `icon-64.png` / `icon-256.png`；`cmd/main` 提供 `start` / `stop` / `status` 三个动词（`status` 0=运行、3=未运行），本应用里它只探 `cups` 是否在跑，不额外起进程。

依赖安装是「先查后装」：先用 `dpkg-query` 判断 18 个依赖，全已装就整段跳过 apt（真机升级实测 0 秒）；缺的包合并成一次 `apt-get install` 调用，失败才刷新索引重试一次——避免逐包调用、每次都重建一遍依赖树而让进度条长时间停在半路。

## 日常使用

```bash
cupsprint status          # 队列 / URI / 驱动 / 广播 / 日志尾部，一屏
cupsprint doctor          # 逐项体检
cupsprint explain 型号     # 打印驱动选型决策
cupsprint rescan          # 重扫设备补齐队列
cupsprint ui-snapshot     # 只刷新应用内页面的状态快照
cupsprint test            # 打内置测试页
cupsprint set-driver 队列 auto|raw|model 关键词   # 换驱动（页面「换驱动」的等价命令）
cupsprint action-drain    # 手动消费页面动作请求（正常由 cupsprint-action.path 触发）
cupsprint mdns            # 重写并重载 Bonjour 广播
cupsprint tls on|off      # 开关 _ipps._tcp + 自签证书
cupsprint uninstall       # 卸载（--purge 连队列与备份一起清）
```

## 重新打包

```powershell
# .run（与架构无关，一份即可）
pwsh -File build\build.ps1 -Version 1.3.2

# .fpk（依赖 build\tools\fnpack.exe）；-Platform 取 all / x86 / arm
pwsh -File build\build-fpk.ps1 -Version 1.3.2 -Platform all

# 带开发者证书签名（本机 fnpack.exe 直接签，证书只需 fnpack cert import 一次）
pwsh -File build\build-fpk.ps1 -Version 1.3.2 -Platform all -Sign

# 旧通道：送签名机由 root 证书签（应急保留）
$env:NAS_PASS = "<NAS 口令>"
pwsh -File build\build-fpk.ps1 -Version 1.3.2 -Platform all -RemoteSign
```

`build.ps1` 统一把载荷转 LF、生成逐文件 SHA256 与整体 SHA256，并断言产物内无 CR。`.run` 是逐字节可重现的：同样的源码 + 同样的版本号，打出来 SHA256 一定相同。
`build-fpk.ps1` 会展开模板 → 填入版本与平台 → 调用 fnpack → 回读包内 `checksum` 与 `app.tgz` 实际 MD5 比对 → 断言载荷条目齐全（含 `ui/` 四个入口文件）→ 断言 cmd 脚本与 `ui/index.cgi` 无 CR → 生成 `dist/<产物>.contents.txt`（包内每个文件的 SHA256 + 大小）。fnpack 会把打包时刻写进条目头，所以 `.fpk` 的 SHA256 每次打包都会变 —— 追溯以 `contents.txt` 为准，不以包级哈希为准。

## 开发者证书签名

`-Sign` 是本地出签名包：fnpack 对工程目录打包时会自动用已导入的开发者证书签名，Windows 上的证书库是 `%APPDATA%\fnpack\certificates\`（不是 `~/.config/fnpack/`）。一次性导入即可：

```powershell
fnpack cert import -key .\developer.key -crt .\developer.crt
fnpack cert status       # 显示 Developer certificate is ready. 才算就绪
```

链路：

```
展开模板 → fnpack build -d fpk\cupsprint（不加 --nosign）
→ 断言 META-INF/{signature.json,checksums.json,developer.crt} 齐全
→ 证书 DER 指纹与 signature.json 的 certificate_sha256 自洽
→ 覆盖 dist 产物
```

私钥只存在本机证书目录，不入库、不随包分发（Windows 上已用 `icacls` 收紧为仅当前用户可读写）。`-RemoteSign` 保留旧的「工程目录送上签名机 → `sudo fnpack build` → 取回」链路（需 `$env:NAS_PASS`），仅在本机证书缺失时应急。

签名结果（三包一致）：

| 项 | 值 |
|---|---|
| 算法 | `RSA-SHA256` |
| 证书主体 | `CN=fnOS Development: dev_ca6c06ef5b, OU=P1, O=fnOS`，签发者 `fnOS App Center CA` |
| 证书 DER SHA256 | `e80b8ebd7883b2dd04d27a8e48b7fe5df3b80ae2b908965c68fedeaff4e12a53` |
| 包内 `developer.crt` | PEM，sha256 `4053c976d4795b1a615d95daea2a634e0f71dac128034d0939e9fade77a4e9a9`，与本机证书库 `%APPDATA%\fnpack\certificates\developer.crt` 完全一致 |
| 有效期 | 2026-12-22 → 2027-12-22 |

`signature.json` 里记的是**证书 DER** 指纹（`e80b8ebd…`），不是包内 PEM 文件的哈希，两者不等是正常的；打包器的断言按 DER 比对，不一致会直接失败。`checksums.json` 逐条覆盖包内 16 个文件（含 `app.tgz`），可逐条复核。

## 产物校验值

下表是 1.3.2 的最终指纹（1.3.0 紧随其后留作追溯），均可 `sha256sum -c` 复核。

| 文件 | 大小 | SHA256 |
|---|---|---|
| cupsprint-1.3.2-all.fpk | 59,878 B | `9e04cb192cf4fa5fe0276f0202745fc16017872e0a29b8266386bef112f5d71e` |
| cupsprint-1.3.2-x86.fpk | 59,873 B | `97eef2c1350fb809e495cec748feaf81dbac8b5d5a1e725167476e9d329c3854` |
| cupsprint-1.3.2-arm.fpk | 59,882 B | `a2b171810022a1038df5b333c6b1e03924456d71c629cd7d757d8faee8cdd3da` |
| cupsprint-1.3.2.run | 86,247 B | `ea7c091012201b8c7c892435ec1c95e7e46361c47ee39a531d79b567891096cc` |
| cupsprint-1.3.0-all.fpk | 53,688 B | `97fc59aa485ef3bcdd632a0770bb2f8d31033b45b9415c29da0ea60c0dc6498f` |
| cupsprint-1.3.0-x86.fpk | 53,698 B | `eb9da6d5e00841f4f85ceeb892e74a824fecc8e9d7d318cf72a5b9e3c9070844` |
| cupsprint-1.3.0-arm.fpk | 53,689 B | `893c2b7ee10283e1b7156f661b5bff8c4ddb05e9dccf9d788ce700ec5e10c033` |
| cupsprint-1.3.0.run | 76,015 B | `8c1ff69904ade73848a9497bcf8aef34f62e7cbf7ccf512f444ecb0e41b66d3f` |

fpk 包内 `app.tgz` 的 MD5 由每次打包写入（三个包各不相同，属预期），不做固定值披露；逐文件指纹见各自的 `dist/cupsprint-1.3.2-*.fpk.contents.txt`（19 个文件，三个包内容完全一致），`app.tgz` 共 26 条目。

## 客户端支持矩阵（真机实测）

| 客户端 | 入口 | 结果 |
|---|---|---|
| iPhone / iPad | 系统打印面板 | 直接出现，可打 |
| 荣耀（Android） | 系统默认打印服务 | 直接出现，可打 |
| 小米 / 红米（HyperOS） | 系统自带打印面板、米家 | **不可见**：这两个入口只扫 Wi-Fi 直连打印机，不实现 mDNS/IPP 发现 |
| 小米 / 红米（HyperOS） | Mopria Print Service | 可见并可打（需关闭手机“Wi-Fi Direct”开关，否则条目是灰的、点不进去） |
| Windows / macOS | 手动添加 `ipp://<NAS-IP>:631/printers/<队列>` | 系统自动下载 PPD |

## 机型兼容性

打印机能不能打，取决于驱动；全量清单不在本项目里，而在 OpenPrinting 维护的两个数据库：

- **Driverless 机型**（支持 AirPrint / IPP Everywhere，客户端免驱动）10,284 台：<https://openprinting.github.io/printers/>
- **需要驱动的老机型**（Foomatic 库，可按厂商/驱动/支持等级筛）：<https://openprinting.github.io/foomatic/printers/>
- **按驱动反查支持哪些机型**：<https://openprinting.github.io/foomatic/drivers>

本机最权威的清单永远是 `lpinfo -m`（装完后 8,188 条）与 `sudo cupsprint explain "型号"`。随包携带的 foo2zjs / brlaser / splix / gutenprint 各覆盖哪些机型、splix 与 brlaser 的完整机型表、四步判断流程、已知做不通的机型，见 `打印机兼容性清单.html`。

## 已验证 / 未验证

已验证（真机）：fnOS arm64 应用中心侧载安装成功（安装日志 `msg=success`），自动识别 USB 上的 HP Color LaserJet CP1215 并建队列；iPhone、荣耀手机在系统打印面板直接看到；小米装 Mopria 后可见并通过测试页**实际出纸**。应用内页面在 fnOS 桌面以 iframe 打开正常：`appcenter-cli status` 为 `running`，页面渲染出 CP1215 的卡片与 `ipp://` / `ipps://` 地址；`install-local` 重装后依赖步骤打印「依赖已全部就绪 (18/18), 跳过 apt」，队列与 Bonjour 广播原地保留。

已验证（Debian 12 / Ubuntu 22.04 侧真实执行）：`cupsd -t` 两文件零告警；8188 条真实驱动清单下 `explain` 对 HP 1020、HP P1102w、Brother HL-2270DW、Samsung ML-1660、Epson LQ-630K 全部命中正确 PPD，Canon LBP2900 与 Zebra ZD230 正确判为无驱动；经域套接字 `lpadmin` 建队列成功且 PPD 落到 `/etc/cups/ppd/`；生成的 avahi `.service` XML 合法、22 条 TXT 记录齐全、UUID 恒定；`--dry-run` 零落盘；fpk 结构 / checksum / 载荷 / `bash -n` 全项通过。

已验证（应用内页面，Linux 桩环境）：`cupsprint ui-snapshot` 从桩 `lpstat`/`lpinfo`/`systemctl`/`ss` 生成 `ui.tsv`，CGI 渲染出 2 台队列 + 1 台待入列设备，`ipp://`/`ipps://` 地址、状态标签、排队数、页脚时间全部正确；无快照、CUPS 停机两种边界分别落到提示条与空态，无未替换占位符。

已验证（页面写操作，fnOS 真机）：页面点「打印测试页」→ CGI 写请求 → `cupsprint-action.path` 触发 `action-drain` → 结果条 **0.5～2 秒自动回显，无需手动刷新** → CUPS 作业 `CP-HP-Color_LaserJet_CP1215-2` 实际出纸，打印页上的 `Created at` 与页面结果条时间戳同源。删除队列 / 换驱动的按钮渲染、二次确认、候选驱动回填均正常，二者走同一条 drain，未单独实点。

已验证（签名链）：工程目录送 NAS → `sudo fnpack build`（root 开发者证书）→ 取回；三个包均含 `META-INF/{signature.json,checksums.json,developer.crt}`，算法 `RSA-SHA256`，`signature.json` 的 `certificate_sha256` 与包内 `developer.crt` 的 DER 指纹一致（`e80b8ebd…`），`checksums.json` 16 条逐条复核全对，包内证书与 NAS 上 root 证书逐字节相同。

已验证（1.3.0 改名后重打包，构建机实测）：三包 `manifest` 依次为 `appname=cupsprint` / `version=1.3.0` / `platform=all|x86|arm`；`app.tgz` 内 19 个文件逐条 SHA256 三包零差异；包内 `checksums.json` 16 条与实际文件逐条复核 0 不符；`META-INF` 三件套齐全且证书 DER 指纹仍为 `e80b8ebd…`；`.run` 在 Debian 12 上 `--self-test` 报「12 个文件全部匹配」、`--version` 输出 `cupsprint 1.3.0`，`bin/cupsprint` / `ui/index.cgi` / 9 个 `cmd/*` 共 11 个脚本 `bash -n` 全过，产物纯 LF 无 CR。
已验证（1.3.1 监听与回收整改，构建机实测）：`render_listen` 四种输入（出厂文件默认关 / 打开 IPv6 / 关回 IPv4 / 原生带 `Port 631` 的无标记配置）渲染结果均正确且幂等——打开时出现 `Listen [::]:631`、关回后消失、残留 `Port 631` 被注释、`Listen 0.0.0.0:631` 恒为一行；`listen_v6` 对 `yes/on/true/1` 归一为开、其余一律为关。
已验证（签名包实际安装，x86_64 fnOS 真机）：`appcenter-cli install-fpk` 校验签名通过并装成，`appcenter-cli status` 为 `running`、应用中心列表显示 `网络打印 / 1.2.3 / running`（该次装的是改名前的 `s2print` 包）；18 个依赖按 `amd64` 装齐（`cups` / `cups-daemon` / `cups-filters` / `avahi-daemon` 均 `ii`），8 步安装流程全走完，`cupsd` 在 `631` 响应，systemd 三个单元与 timer 已 enable，自签证书按主机名生成，动作档位默认 `full`；该机当前未接 USB 打印机，`lpstat -p` 无队列、状态页显示「未发现 USB 打印机」，插上后由 udev 自动重扫。

未验证：签名包在 fnOS 应用中心的实际安装（载荷与未签名包逐文件一致，但签名校验由设备侧执行）；已知 fnOS 1.2.1202 的 `trim_app_center` 对 fnpack 1.3.x 签名包会判 `signatureStatus=invalid`、弹「安装文件校验失败」，换官方证书同样复现，属签名实现与校验规则不兼容——遇到时先按 `checksums.json` 自证包内一致，别改包。另：x86_64 真机上的实际出纸（该机当前无 USB 打印机，端到端出纸仍以 arm64 真机为准）；`--uninstall`、TLS 开关、health 定时器在 systemd 环境下的真实运行路径；多队列/多打印机并行场景；fnOS 大版本升级后 `desktop_uidir` 入口是否被重写。

## 说明

`.fpk` 由 fnpack 出包并带开发者证书签名（`META-INF/` 三件套），可直接经应用中心安装或提审；`.run` 是独立的自解压通道，不走平台签名。对外署名 hapsunnie。