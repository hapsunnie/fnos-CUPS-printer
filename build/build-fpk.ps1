# =============================================================================
#  s2print fpk 打包器  —  把 src/ 内容打进 fnOS 应用包 (.fpk)
#  用法:  pwsh -File build\build-fpk.ps1 -Version 1.2.3 [-Platform all|x86|arm]
#  产物:  dist\s2print-<ver>-<platform>.fpk  +  .sha256
# =============================================================================
[CmdletBinding()]
param(
    [string]$Version  = "1.2.3",
    [string]$Platform = "arm"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$SrcDir = Join-Path $Root "src"
$TplDir = Join-Path $Root "build\fpk-template"
$FpkDir = Join-Path $Root "fpk\s2print"
$DistDir = Join-Path $Root "dist"
$Fnpack = Join-Path $Root "build\tools\fnpack.exe"

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Say([string]$m, [string]$c = "Gray") { Write-Host $m -ForegroundColor $c }
function Fail([string]$m) { Write-Host "[x] $m" -ForegroundColor Red; exit 1 }

function Write-Lf([string]$path, [string]$text) {
    $t = $text -replace "`r`n", "`n" -replace "`r", "`n"
    $t = $t.TrimStart([char]0xFEFF)
    [IO.File]::WriteAllText($path, $t, $Utf8NoBom)
}

function Copy-Lf([string]$from, [string]$to) {
    $dir = Split-Path -Parent $to
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $t = [IO.File]::ReadAllText($from, [Text.Encoding]::UTF8)
    Write-Lf $to $t
}

if (-not (Test-Path -LiteralPath $Fnpack)) { Fail "缺少 build\tools\fnpack.exe" }

Say ""
Say "  s2print fpk 打包  $Version / $Platform" Cyan
Say "  ------------------------------------------"

# --- 1. 清空工作目录 -------------------------------------------------------
if (Test-Path -LiteralPath $FpkDir) { Remove-Item -Recurse -Force -LiteralPath $FpkDir }
New-Item -ItemType Directory -Force -Path $FpkDir | Out-Null
foreach ($d in @("app", "cmd", "config", "wizard")) {
    New-Item -ItemType Directory -Force -Path (Join-Path $FpkDir $d) | Out-Null
}

# --- 2. manifest / config / wizard / 图标 ---------------------------------
$mf = [IO.File]::ReadAllText((Join-Path $TplDir "manifest"), [Text.Encoding]::UTF8)
$mf = $mf.Replace("__VER__", $Version).Replace("__PLATFORM__", $Platform)
Write-Lf (Join-Path $FpkDir "manifest") $mf

Copy-Lf (Join-Path $TplDir "config\privilege") (Join-Path $FpkDir "config\privilege")
Copy-Lf (Join-Path $TplDir "config\resource")  (Join-Path $FpkDir "config\resource")
Copy-Lf (Join-Path $TplDir "wizard\install")   (Join-Path $FpkDir "wizard\install")

foreach ($ico in @("ICON.PNG", "ICON_256.PNG")) {
    Copy-Item -LiteralPath (Join-Path $TplDir $ico) -Destination (Join-Path $FpkDir $ico) -Force
}

# --- 3. cmd 生命周期脚本（LF, 无可执行位依赖） ------------------------------
$cmds = @("main", "install_init", "install_callback", "uninstall_init",
          "uninstall_callback", "upgrade_init", "upgrade_callback",
          "config_init", "config_callback")
foreach ($c in $cmds) {
    $s = Join-Path $TplDir "cmd\$c"
    if (-not (Test-Path -LiteralPath $s)) { Fail "模板缺少 cmd/$c" }
    Copy-Lf $s (Join-Path $FpkDir "cmd\$c")
}

# --- 4. app/ 载荷：与 /usr/local/s2print 完全同构 ---------------------------
$appMap = @(
    @{ Src = "bin\s2print";          Dst = "bin\s2print" },
    @{ Src = "etc\s2print.conf";     Dst = "etc\s2print.conf" },
    @{ Src = "etc\cupsd.conf";       Dst = "etc\cupsd.conf" },
    @{ Src = "etc\cups-files.conf";  Dst = "etc\cups-files.conf" },
    @{ Src = "systemd\s2print.service";            Dst = "systemd\s2print.service" },
    @{ Src = "systemd\s2print-rescan.service";     Dst = "systemd\s2print-rescan.service" },
    @{ Src = "systemd\s2print-health.service";     Dst = "systemd\s2print-health.service" },
    @{ Src = "systemd\s2print-health.timer";       Dst = "systemd\s2print-health.timer" },
    @{ Src = "systemd\s2print-action.service";     Dst = "systemd/s2print-action.service" },
    @{ Src = "systemd\s2print-action.path";        Dst = "systemd/s2print-action.path" },
    @{ Src = "udev\99-s2print.rules";             Dst = "udev\99-s2print.rules" },
    @{ Src = "ui\config";                          Dst = "ui/config" },
    @{ Src = "ui\index.cgi";                       Dst = "ui/index.cgi" },
    @{ Src = "ui\index.html";                      Dst = "ui/index.html" },
    @{ Src = "README.md";                          Dst = "README.md" }
)
$appRoot = Join-Path $FpkDir "app"
foreach ($m in $appMap) {
    $from = Join-Path $SrcDir $m.Src
    if (-not (Test-Path -LiteralPath $from)) { Fail "缺少源文件 src\$($m.Src)" }
    Copy-Lf $from (Join-Path $appRoot $m.Dst)
}

# 桌面入口图标: 二进制文件不做 LF 归一, 直接拷贝模板里的 64/256 双尺寸
$uiImg = Join-Path $appRoot "ui\images"
New-Item -ItemType Directory -Force -Path $uiImg | Out-Null
Copy-Item -LiteralPath (Join-Path $TplDir "ICON.PNG")     -Destination (Join-Path $uiImg "icon-64.png")  -Force
Copy-Item -LiteralPath (Join-Path $TplDir "ICON_256.PNG") -Destination (Join-Path $uiImg "icon-256.png") -Force

# --- 4.5 说明：fnpack 会给包内条目写入打包时刻，因此 .fpk 的 SHA256 每次
#     重打包都会变（.run 才是逐字节可重现的）。追溯不依赖包级哈希，而依赖
#     下面生成的 <产物>.contents.txt —— 包内每个文件的 SHA256 与权限。

# --- 5. 打包 --------------------------------------------------------------
Push-Location $Root
try {
    $out = & $Fnpack build --nosign -d $FpkDir 2>&1
} finally { Pop-Location }
$out | ForEach-Object { Say "    $_" DarkGray }
if ($LASTEXITCODE -ne 0) { Fail "fnpack build 失败" }

$produced = Join-Path $Root "s2print.fpk"
if (-not (Test-Path -LiteralPath $produced)) { Fail "未生成 s2print.fpk" }

# --- 6. 产物落 dist + 逐项校验 --------------------------------------------
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$final = Join-Path $DistDir ("s2print-{0}-{1}.fpk" -f $Version, $Platform)
Copy-Item -LiteralPath $produced -Destination $final -Force
Remove-Item -LiteralPath $produced -Force

$work = Join-Path $env:TEMP ("s2print-fpk-check-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
& tar -xzf $final -C $work
if ($LASTEXITCODE -ne 0) { Fail "fpk 无法解包" }

$pkgManifest = [IO.File]::ReadAllText((Join-Path $work "manifest"), [Text.Encoding]::UTF8)
$declared = ($pkgManifest -split "`n" | Where-Object { $_ -match "^\s*checksum\s*=" } | Select-Object -First 1) -replace ".*=\s*", ""
$actual = (Get-FileHash -LiteralPath (Join-Path $work "app.tgz") -Algorithm MD5).Hash.ToLower()
if ($declared.Trim() -ne $actual) { Fail "checksum 不符: 包内=$declared 实际=$actual" }
Say "  [ok] checksum 匹配 app.tgz ($actual)" Green

$entries = & tar -tzf (Join-Path $work "app.tgz")
foreach ($need in @("bin/s2print", "etc/cupsd.conf", "etc/cups-files.conf", "systemd/s2print.service", "systemd/s2print-action.service", "systemd/s2print-action.path", "udev/99-s2print.rules",
                    "ui/config", "ui/index.cgi", "ui/index.html", "ui/images/icon-64.png", "ui/images/icon-256.png")) {
    if (-not ($entries -contains $need)) { Fail "app.tgz 缺少 $need" }
}
Say "  [ok] app.tgz 载荷齐全 ($($entries.Count) 个条目)" Green

foreach ($c in @("main", "install_callback", "uninstall_callback", "upgrade_callback")) {
    $p = Join-Path $work "cmd\$c"
    $b = [IO.File]::ReadAllBytes($p)
    if ($b -contains 13) { Fail "cmd/$c 含 CR, 会在设备上执行失败" }
}
Say "  [ok] cmd 脚本全部 LF, 无 CR" Green

# CGI 由 Web 服务直接 exec, 含 CR 会 500, 必须单独断言
$cgiBytes = [IO.File]::ReadAllBytes((Join-Path $appRoot "ui\index.cgi"))
if ($cgiBytes -contains 13) { Fail "ui/index.cgi 含 CR, fnOS CGI 会执行失败" }
Say "  [ok] ui/index.cgi 纯 LF, 可被 CGI 直接执行" Green

# --- 7. 包内逐文件指纹（版本追溯的真凭据） --------------------------------
$appX = Join-Path $work "app"
New-Item -ItemType Directory -Force -Path $appX | Out-Null
& tar -xzf (Join-Path $work "app.tgz") -C $appX
if ($LASTEXITCODE -ne 0) { Fail "app.tgz 无法解包" }
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("# s2print $Version / $Platform  fpk 内容指纹")
$lines.Add("# manifest.checksum (app.tgz md5) = $actual")
$lines.Add("# 生成时间 = $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
$lines.Add("# 注意: .fpk 的 SHA256 每次打包都会变 (fnpack 写入打包时刻), 追溯请比对本表")
$lines.Add("")
Get-ChildItem -LiteralPath $appX -Recurse -File | Sort-Object FullName | ForEach-Object {
    $rel = $_.FullName.Substring($appX.Length + 1).Replace("\", "/")
    $h = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLower()
    $lines.Add(("{0}  {1}  {2}" -f $h, $rel, $_.Length))
}
$contents = "$final.contents.txt"
[IO.File]::WriteAllLines($contents, $lines, $Utf8NoBom)

$sha = (Get-FileHash -LiteralPath $final -Algorithm SHA256).Hash.ToLower()
$sumFile = "$final.sha256"
[IO.File]::WriteAllText($sumFile, ("{0}  s2print-{1}-{2}.fpk`n" -f $sha, $Version, $Platform), $Utf8NoBom)

Remove-Item -Recurse -Force -LiteralPath $work

$sizeKB = [math]::Round((Get-Item -LiteralPath $final).Length / 1KB, 1)
Say ""
Say "  产物: $final"
Say "  大小: $sizeKB KB"
Say "  SHA256: $sha"
Say "  校验: $sumFile"
Say ""
