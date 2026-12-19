# s2print 1.1.1

把一台没有网口、也不会 AirPrint 的 USB 打印机，变成同一网段里 iPhone / Android
可以直接点"打印"的网络打印机。

技术路线：CUPS 提供 IPP 服务端 → cups-filters 负责 URF/PWG/PDF 转换 → avahi 广播
Bonjour 记录（`_ipp._tcp` + `_universal._sub` 子类型给 iOS，`_ipps._tcp` 给 Android）。

## 安装

```bash
sudo chmod +x s2print-1.1.1.run
sudo ./s2print-1.1.1.run
```

安装完成后：

```bash
s2print status     # 看队列与设备
s2print doctor     # 出问题时全量诊断
s2print test       # 打一张测试页
```

## 手机端

- **iPhone / iPad**：打开任意文档 → 分享 → 打印 → 选由主机名命名的打印机，无需装 App、无需输地址。
- **Android**：系统"默认打印服务"或 Mopria Print Service 里会出现同名打印机；
  若列表里看不到，用 Mopria 手动输入 `ipp://<本机IP>:631/printers/<队列名>`。

## 常用命令

| 命令 | 作用 |
| --- | --- |
| `s2print status` | 队列、驱动、作业数、设备 URI |
| `s2print doctor` | 系统/端口/驱动选型/广播/cupsd 日志 一次看全 |
| `s2print rescan` | 重新发现打印机并补建队列（插拔后一般自动触发） |
| `s2print explain` | 只做选型推演，不建队列 |
| `s2print add --uri <URI> --model <驱动>` | 手动建队列 / 指定驱动 |
| `s2print del <队列>` | 删除队列 |
| `s2print mdns` | 重发 Bonjour 广播 |
| `s2print tls on\|off` | 开关 ipps://（Android 新版需要） |
| `s2print restore-conf` | 恢复安装前的 CUPS 配置 |
| `s2print uninstall` | 卸载（保留其它非本系统的队列） |

## 应用内页面

装成 fnOS 应用后，桌面「网络打印」图标以应用内窗口打开同源页面 `/cgi/ThirdParty/s2print/index.cgi/`，
列出所有队列、状态、作业数与 `ipp://` / `ipps://` 地址。页面只读，不监听任何独立端口。

```bash
s2print ui-snapshot   # 手动刷新页面数据源 /var/lib/s2print/ui.tsv
```

页面文件在 `ui/`（`config` 入口声明、`index.cgi` 渲染、`index.html` 模板、`images/` 图标），
安装 / 重扫 / 巡检 / 增删队列后会自动刷新快照。

## 文件位置

| 路径 | 说明 |
| --- | --- |
| `/usr/local/s2print/bin/s2print` | 主程序（安装、诊断、运维全在这里） |
| `/etc/s2print/s2print.conf` | 运行配置 |
| `/etc/s2print/tls/` | ipps 自签证书 |
| `/etc/cups/cupsd.conf` | 由 s2print 接管，安装时自动备份原文件 |
| `/etc/avahi/services/s2print-*.service` | 每个队列的 Bonjour 广播记录 |
| `/var/lib/s2print/` | 队列元数据、配置备份、安装记录 |

## 边界

- 不碰数据盘（`/vol1` 等），全部写入系统分区与 `/var`。
- 只允许同网段（`@LOCAL`）访问 631，不向公网暴露。
- 卸载不会删除你自己创建的其它打印队列。
- 闭源主机渲染机型（Canon CAPT / UFR II 等）没有 arm64 驱动，会建 raw 队列并明确提示，
  需要换机型或用带驱动的客户端。
