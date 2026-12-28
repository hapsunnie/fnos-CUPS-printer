# cupsprint 1.3.2

把一台没有网口、也不会 AirPrint 的 USB 打印机，变成同一网段里 iPhone / Android
可以直接点"打印"的网络打印机。

技术路线：CUPS 提供 IPP 服务端 → cups-filters 负责 URF/PWG/PDF 转换 → avahi 广播
Bonjour 记录（`_ipp._tcp` + `_universal._sub` 子类型给 iOS，`_ipps._tcp` 给 Android）。

## 安装

```bash
sudo chmod +x cupsprint-1.3.2.run
sudo ./cupsprint-1.3.2.run
# 需要 IPv6 客户端时: sudo ./cupsprint-1.3.2.run --ipv6 on
```

安装完成后：

```bash
cupsprint status     # 看队列与设备
cupsprint doctor     # 出问题时全量诊断
cupsprint test       # 打一张测试页
```

## 手机端

- **iPhone / iPad**：打开任意文档 → 分享 → 打印 → 选由主机名命名的打印机，无需装 App、无需输地址。
- **Android**：系统"默认打印服务"或 Mopria Print Service 里会出现同名打印机；
  若列表里看不到，用 Mopria 手动输入 `ipp://<本机IP>:631/printers/<队列名>`。

## 常用命令

| 命令 | 作用 |
| --- | --- |
| `cupsprint status` | 队列、驱动、作业数、设备 URI |
| `cupsprint doctor` | 系统/端口/驱动选型/广播/cupsd 日志 一次看全 |
| `cupsprint rescan` | 重新发现打印机并补建队列（插拔后一般自动触发） |
| `cupsprint explain` | 只做选型推演，不建队列 |
| `cupsprint add --uri <URI> --model <驱动>` | 手动建队列 / 指定驱动 |
| `cupsprint del <队列>` | 删除队列 |
| `cupsprint mdns` | 重发 Bonjour 广播 |
| `cupsprint tls on\|off` | 开关 ipps://（Android 新版需要） |
| `cupsprint ipv6 on\|off\|status` | 631 是否额外监听 `[::]:631`（默认只监听 IPv4） |
| `cupsprint startup` / `shutdown` | 应用中心启停时调用：拉起 / 回收自有单元，不动系统 `cups.service` |
| `cupsprint restore-conf` | 恢复安装前的 CUPS 配置 |
| `cupsprint uninstall` | 卸载（保留其它非本系统的队列） |

## 应用内页面

装成 fnOS 应用后，桌面「网络打印」图标以应用内窗口打开同源页面 `/cgi/ThirdParty/cupsprint/index.cgi/`，
列出所有队列、状态、作业数与 `ipp://` / `ipps://` 地址。页面不监听任何独立端口。
页面首屏只输出骨架（样式与标题先行），数据读的是 `/var/lib/cupsprint/ui.tsv` 快照；
快照过期时 CGI 不在请求里重算，只往动作队列投一个 `verb=ui` 请求，由 root 侧后台补，
页面每 8 秒拉一次 `./?fmt=frag` 局部片段替换动态区（窗口隐藏时暂停，正在输入的控件不被覆盖）。
所有 CUPS 查询都带超时（`lpstat` 3 秒、`lpinfo` 6 秒），设备枚举结果缓存 90 秒，
所以打开页面与刷新都不会被一次慢查询拖住。

### 页面上的写操作

页面本身从不执行命令。点按钮时 CGI 只把「动词 + 枚举参数」写成一个请求文件
（`/var/lib/cupsprint/action/q/*.req`），由 root 侧的 `cupsprint-action.path` 触发
`cupsprint action-drain` 执行，结果回写到 `result.tsv` 再显示在页面上。
队列名必须在 `CP-` 前缀与字符白名单内、且存在于当前快照；驱动只能取自 `lpinfo -m`
的实测枚举。请求超过 `CP_ACTION_TTL` 秒即作废。

`/etc/cupsprint/cupsprint.conf` 的 `CP_WEB_ACTIONS` 决定开多少：

| 值 | 页面可用 |
| --- | --- |
| `off` | 纯只读 |
| `safe` | 重新扫描、打印测试页 |
| `full`（默认） | 再加 删除队列、换驱动 |

`full` 的含义是「任何能打开这个 fnOS 页面的登录账号都能删队列/换驱动」——fnOS 的页面
由应用入口的 `allUsers` 决定可见范围，CGI 进程里拿不到登录账号，所以"限管理员"做不到。
之所以仍默认 `full`：这条通道上开放的三个动作全部可逆（删队列后插拔 USB 或点"立即扫描"
即可同名重建），真正的高风险动作是执行任意命令，而那从来不在这条通道上——它只认
`rescan / test / del / set-driver` 四个动词，参数逐项强校验。只想给家人开放"能打印"
不想让他们动队列时，把它改成 `safe`。

页面动作每次执行都会追加一行到 `/var/log/cupsprint/action.log`，含队列名、结果和发起方 IP
（拿不到账号，IP 是唯一可用的审计维度）。

### 换驱动

`换驱动` 修的是「队列已经建好但驱动选错」：自动选型在插上瞬间可能拿不到完整设备 ID、
或当时驱动包还没装好，队列就落在 `raw`，而 `rescan` 对已存在的队列只做健康对齐、
不会重选——于是 raw 队列永远没有升级路径。页面上三个入口等价于：

```bash
cupsprint set-driver <队列> auto              # 按当前设备信息重跑选型
cupsprint set-driver <队列> model HL-2270DW   # 指定型号关键词, 必须唯一命中 lpinfo -m
cupsprint set-driver <队列> raw               # 交回客户端驱动
```

换完会自动重发 Bonjour（彩色/双面等能力取自 PPD）；失败会回退到原驱动。

```bash
cupsprint ui-snapshot   # 手动刷新页面数据源 /var/lib/cupsprint/ui.tsv
```

页面文件在 `ui/`（`config` 入口声明、`index.cgi` 渲染、`index.html` 模板、`images/` 图标），
安装 / 重扫 / 巡检 / 增删队列后会自动刷新快照。

## 文件位置

| 路径 | 说明 |
| --- | --- |
| `/usr/local/cupsprint/bin/cupsprint` | 主程序（安装、诊断、运维全在这里） |
| `/etc/cupsprint/cupsprint.conf` | 运行配置 |
| `/etc/cupsprint/tls/` | ipps 自签证书 |
| `/etc/cups/cupsd.conf` | 由 cupsprint 接管，安装时自动备份原文件 |
| `/etc/avahi/services/cupsprint-*.service` | 每个队列的 Bonjour 广播记录 |
| `/var/lib/cupsprint/` | 队列元数据、配置备份、安装记录 |

## 边界

- 不碰数据盘（`/vol1` 等），全部写入系统分区与 `/var`。
- 只允许同网段（`@LOCAL`）访问 631，不向公网暴露；`cupsd` 出厂只监听 IPv4（`Listen 0.0.0.0:631`），IPv6 需显式打开（`cupsprint ipv6 on` 或安装向导开关）。
- 应用中心「停止」只回收应用自有的重扫 / 巡检 / 动作链与运行标记；系统 `cups.service` 是共享服务，不由应用启停。停止态下重启或热插拔都不会把自有单元拉起。
- 卸载不会删除你自己创建的其它打印队列。
- 闭源主机渲染机型（Canon CAPT / UFR II 等）只有 Windows/macOS 厂商驱动，包装库在
  arm64 与 x86_64 上都没有可用实现，会建 raw 队列并明确提示，需要换机型或用带驱动的客户端。
