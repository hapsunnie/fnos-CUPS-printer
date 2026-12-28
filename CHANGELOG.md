# 版本记录

产物一律放在 `dist/`（当前版本）与 `Previous_Versions/<版本>/`（历史版本），每个产物旁边都有 `.sha256`；`.fpk` 另附 `.contents.txt` 逐文件指纹。

## 1.3.2 — 2026-12-28

- **首屏骨架先行**：`index.cgi` 先把 `<head>`、样式与标题推给浏览器，再渲染卡片与状态条。真机上 `lpinfo -v` 单次 5.6 秒、巡检整轮 4〜6 秒，改造前这段耗时全压在首个字节之前；现在首屏只有 CGI 自身的渲染开销（本机实测约 0.2 秒）。
- **快照刷新移出请求路径**：页面不再同步跑 `ui-snapshot`（那一步还会因 `/var/lib/cupsprint` 属 root 而必然写失败），改为投一个 `verb=ui` 请求到动作队列，由 root 侧 `cupsprint action-drain` 执行；`.ui.lock` 做去重，超过 120 秒的残留锁自动作废。快照新鲜阈值 90 秒，`verb=ui` 不写结果条、不入审计日志，`CP_WEB_ACTIONS=off` 时整链不触发。
- **动态区局部同步**：新增 `GET ./?fmt=frag`，只回 `<div id="live">` 里的片段；页面每 8 秒拉一次替换 `innerHTML`（`visibilitychange` 回到前台立即补刷、窗口隐藏时暂停、焦点在输入框/下拉框时跳过），取代原来 45 秒一次的整页 `location.reload()`——不再每 45 秒白屏一次，也不会在填「型号关键词」时被刷掉。
- **查询全部带超时**：`lpstat_t`（默认 3 秒）与 `lpinfo_t`（默认 6 秒）覆盖所有 CUPS 查询，`CP_LP_S` / `CP_LPI_S` 可调；cupsd 卡在大作业或某台网络打印机不可达时，巡检与快照不再无限期阻塞。
- **设备枚举缓存**：`ui_devices()` 把 `lpinfo -v` 结果缓存 90 秒（`CP_UI_DEV_TTL`），空结果也缓存、超时失败不缓存；`cupsprint rescan` 先清缓存，热插拔仍即时可见。快照内队列列表只枚举一次，`health` 与 `rescan` 的 USB 在位判定复用同一缓存。
- **载荷与校验**：`app.tgz` 仍 19 个文件 / 26 条目；`index.cgi` 纯 LF、`cmd` 脚本无 CR。

## 1.3.1 — 2026-12-25

- **631 监听面收敛为可控项**：`cupsd.conf` 不再用 `Port 631`（该指令等价于同时监听 `0.0.0.0` 与 `[::]`），改为 `cupsprint-listen` 标记段，出厂只写 `Listen 0.0.0.0:631`；IPv6 改由 `CP_LISTEN_IPV6` 控制，默认 `no`。安装向导新增监听范围二选一（`radio` / 字段 `wizard_ipv6_listen` / 默认「仅 IPv4（推荐）」），只有选「IPv4 + IPv6」才追加 `Listen [::]:631`；装完既可在「应用设置」里改这一项，也可用 `cupsprint ipv6 on|off|status` 切换，改完自动渲染配置并跑 `cupsd -t` 自检，自检不过自动回退仅 IPv4。
- 标记段渲染是幂等的：重复渲染不会叠加 `Listen` 行，也不会残留未注释的 `Port 631`（遇到老配置会就地注释掉）；`restore-conf` 仍按首次安装前的备份整体还原。
- **应用中心「停止」改为真实回收**：`cmd/main` 的 `stop` 不再是空转，而是调 `cupsprint shutdown` ——先把运行标记 `/var/lib/cupsprint/enabled` 摘掉、`disable --now` 自身的 `cupsprint-health.timer` 与 `cupsprint-action.path`、停掉 `cupsprint-health.service` / `cupsprint-action.service` / `cupsprint-rescan.service` / `cupsprint.service`；`start` 则先 `systemctl start cups`（共享的系统 CUPS 归属不变）再拉起自有单元。系统 `cups.service` 本身不在这条链上被启停。
- 六个自有单元统一加 `ConditionPathExists=/var/lib/cupsprint/enabled`：停止态下即使设备重启或 USB 热插拔触发 udev，也不会被重新拉起；`status` 以「标记存在且 `cupsprint.service` active」为运行判据，未运行时返回 3，应用中心据此显示停止态，所有拉起动作仍走应用中心。
- 自检输出补监听面：`cupsprint doctor` 与 `status` 增 `631 地址`、`IPv6 开关` 两行，`ui-snapshot` 的 `meta` 段增 `ipv6` 字段，便于按 `ss -lnt` 直接取证。
- 载荷文件数不变（`app.tgz` 仍 19 个文件 / 26 条目）。
- 打包链路改为本机出签名包：`build-fpk.ps1 -Sign` 直接用本机 `fnpack.exe` 与已导入的开发者证书签名（`fnpack cert import` 一次即可，Windows 证书库在 `%APPDATA%\fnpack\certificates\`），不再需要把工程目录送上签名机；旧链路降级为 `-RemoteSign` 应急保留。签名断言抽成统一函数，本机与远端两条链路共用同一套 `META-INF` 与证书 DER 校验。

## 1.3.0 — 2026-12-23

- **改名 `cupsprint`**：应用标识、命令、安装路径、systemd 单元、Bonjour 服务名、udev 规则、CGI 入口、环境变量前缀统一换代——`s2print` → `cupsprint`、`S2P_*` → `CP_*`、队列前缀 `S2-` → `CP-`、页面状态变量 `S2PRINT_UI_STATE` → `CUPSPRINT_UI_STATE`。落点：`/usr/local/cupsprint`、`/etc/cupsprint/cupsprint.conf`、`/var/lib/cupsprint`、`/var/log/cupsprint`、`cupsprint.service` / `cupsprint-rescan.service` / `cupsprint-health.{service,timer}` / `cupsprint-action.{service,path}`、`/etc/udev/rules.d/99-cupsprint.rules`、`/etc/avahi/services/cupsprint-*.service`。不再保留旧名软链。
- 三个平台包与自解压包全部按新名重打并重新签名（`RSA-SHA256`，证书 DER `e80b8ebd…`，有效期不变）；`app.tgz` 仍 19 个文件 / 26 条目，三包逐文件 SHA256 零差异。
- 打包器口令变量改名 `S2_NAS_PASS` → `NAS_PASS`；`fnpack` 版本口径按签名机实际 1.3.3 记录。
- 升级须知：旧 `s2print` 与本版是两套独立单元与广播文件，升级需先在应用中心卸载旧版再装本版。
## 1.2.3 — 2026-12-23

- 全平台交付：`manifest` 的 `platform` 支持 `all` / `x86` / `arm` 三种声明，`build-fpk.ps1 -Platform` 出对应包。同一份载荷在三种声明下逐文件 SHA256 零差异，`-all.fpk` 一份即可覆盖 x86_64 与 arm64。
- 架构预检放宽：安装器与 `cmd/install_init` 均把 `x86_64` / `aarch64` 视为受支持，其它架构只告警不阻断。
- 闭源驱动的说明改为「官方只有 Windows/macOS 驱动」，同时覆盖两种架构（Canon LBP/MF 的 CAPT/UFR）。
- 开发者证书签名：`build-fpk.ps1 -Sign` 把工程目录送上签名机，`sudo fnpack build` 出带 `META-INF/{signature.json,checksums.json,developer.crt}` 的包（`RSA-SHA256`，证书 DER `e80b8ebd…`，2026-12-22 → 2027-12-22）；私钥只在签名机 root 家目录，临时构建目录落 `/tmp` 并即时清理。
- `.fpk` 仍为 19 个文件 / 26 条目；`.run` 与架构无关，两种架构通用。

## 1.2.2 — 2026-12-20

- 页面动作结果**即时回显**：提交后 CGI 原地等结果（约 0.5～2 秒），不再依赖 45 秒周期重载；drain 执行期间落 `busy` 标记，页面据此把刷新节拍降到 3 秒，覆盖「请求已读走、结果未写出」的空窗。
- 真机实测：点「打印测试页」→ 结果条秒出 → 同名 CUPS 作业出纸，页面时间戳与打印页 `Created at` 同源。

## 1.2.1 — 2026-12-20

- `S2P_WEB_ACTIONS` 默认 `full`：装完即可在页面删队列、换驱动，日常管理不必再进 SSH。三档 `off|safe|full` 仍可切。
- 一次性迁移：安装时若配置仍是 `safe` 且无 `1.2.1` 标记，改为 `full` 并落标记；已手改过的配置不动。
- 审计补维度：请求带上 `REMOTE_ADDR` / `User-Agent`，`/var/log/s2print/action.log` 记 `from=` 与 `ua=`。

## 1.2.0 — 2026-12-20

- 页面写操作上线：`rescan` / `test` / `del` / `set-driver` 四个动作。页面进程不执行任何命令，只把动词与枚举参数写成请求文件，由 root 侧 `s2print-action.path` 触发 `s2print action-drain` 执行，结果回写 `result.tsv`。
- 通道护栏：动词白名单（三档开关控制）、队列名双校验且限 `S2-` 前缀、驱动只能取自 `lpinfo -m` 实测枚举、请求 120 秒 TTL、drain 侧 `flock` 互斥、只读状态快照不受影响。
- 新增 `s2print set-driver <队列> [auto|raw|model <关键词>]`：为已建队列重新选型。此前已存在的队列只做健康对齐，一旦建成 `raw` 队列便没有升级路径。
- 新增 `s2print action-drain` 与两个单元 `s2print-action.service` / `s2print-action.path`；`install_units` 统一遍历 `*.service|*.timer|*.path`。
- 状态快照新增 `meta actions` 与 `qdrv` 段，页面据此渲染按钮行与当前驱动。
- `.fpk` 载荷 19 个文件 / 26 条目。

## 1.1.1 — 2026-12-19

- 应用内页面入口按 fnOS 官方模板对齐：`manifest` 改 `ctl_stop=true`（应用中心显示运行状态与「打开」）、`ui/config` 不再声明 `port`、图标改名 `images/icon-{0}.png` → `icon-64.png` / `icon-256.png`、补齐 `cmd/main` 的 `start` / `stop` / `status`。
- 依赖安装改为「先查后装」：`dpkg-query` 预判 18 个包，全已装则整段跳过 apt；缺包合并为一次 `apt-get install`，失败才刷新索引重试一次。升级场景依赖步骤耗时由数分钟降到 0 秒。
- `.fpk` 载荷含 `ui/` 四个入口文件，共 17 个文件 / 24 条目。

## 1.1.0 — 2026-12-19

- 新增应用内页面：fnOS 桌面图标以内嵌 iframe 打开同源 CGI 页面，展示队列、状态、作业数与 `ipp://` / `ipps://` 地址，只读、不监听独立端口。
- 主程序新增 `ui-snapshot` 子命令，安装 / 重扫 / 巡检 / 增删队列后自动刷新 `/var/lib/s2print/ui.tsv`。
- 设计文档增设「应用内页面」一章。

## 1.0.1 — 2026-12-19

- 首个可用版本：USB 打印机自动发现、驱动选型、队列创建、Bonjour 广播（`_ipp._tcp` + `_ipps._tcp`）、健康巡检与 udev 热插拔重扫。
- 两种交付形态：fnOS 应用中心侧载 `.fpk` 与自解压 `.run`（含 `--dry-run` / `--self-test` / `--offline-dir`）。
