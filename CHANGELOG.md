# 版本记录

产物一律放在 `dist/`（当前版本）与 `Previous_Versions/<版本>/`（历史版本），每个产物旁边都有 `.sha256`；`.fpk` 另附 `.contents.txt` 逐文件指纹。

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
