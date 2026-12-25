# =============================================================================
#  cupsprint fpk 打包器  —  把 src/ 内容打进 fnOS 应用包 (.fpk)
#  用法:  pwsh -File build\build-fpk.ps1 -Version 1.3.1 -Platform all|x86|arm [-Sign] [-RemoteSign]
#  产物:  dist\cupsprint-<ver>-<platform>.fpk  +  .sha256  +  .contents.txt
#  -Sign:       用本机 fnpack.exe 与已导入的开发者证书签名（默认签名通道，不依赖 NAS）
#  -RemoteSign: 旧通道，工程目录送上 NAS 由 root 证书签名（需 $env:NAS_PASS），仅应急保留
# =============================================================================
[CmdletBinding()]
param(
    [string]$Version  = "1.3.1",
    [string]$Platform = "arm",
    [switch]$Sign,
    [switch]$RemoteSign,
    [string]$Nas      = "admin@192.168.1.251",
    [string]$NasTmp   = "/tmp/cupsprint-sign"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$SrcDir = Join-Path $Root "src"
$TplDir = Join-Path $Root "build\fpk-template"
$FpkDir = Join-Path $Root "fpk\cupsprint"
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

# --- 签名痕迹硬断言：没有 META-INF 或证书指纹对不上，就当没签上 -------------
function Assert-Signed([string]$fpk) {
    $chk = Join-Path $env:TEMP ("cupsprint-sig-" + [guid]::NewGuid().ToString("N").Substring(0, 6))
    New-Item -ItemType Directory -Force -Path $chk | Out-Null
    try {
        & tar -xf $fpk -C $chk 2>&1 | Out-Null
        foreach ($f in @("META-INF\signature.json", "META-INF\checksums.json", "META-INF\developer.crt")) {
            if (-not (Test-Path -LiteralPath (Join-Path $chk $f))) { Fail "签名包缺少 $f，视为未签名" }
        }
        $sig = [IO.File]::ReadAllText((Join-Path $chk "META-INF\signature.json"))
        $algo = ([regex]::Match($sig, '"algorithm"\s*:\s*"([^"]+)"')).Groups[1].Value
        $sigCert = ([regex]::Match($sig, '"certificate_sha256"\s*:\s*"([0-9a-fA-F]+)"')).Groups[1].Value.ToLower()
        # 包内 developer.crt 是 PEM，signature.json 记的是证书 DER 指纹，必须按 DER 比
        $crtObj = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2((Join-Path $chk "META-INF\developer.crt"))
        $sha256 = [System.Security.Cryptography.SHA256]::Create()
        $derSha = -join ($sha256.ComputeHash($crtObj.RawData) | ForEach-Object { $_.ToString("x2") })
        if ($derSha -ne $sigCert) { Fail "证书指纹与 signature.json 不一致: 包内=$derSha 声明=$sigCert" }
        Say ("  [ok] 已签名: 算法={0} 证书(DER) sha256={1} {2}→{3}" -f $algo, $derSha.Substring(0, 16), $crtObj.NotBefore.ToString("yyyy-MM-dd"), $crtObj.NotAfter.ToString("yyyy-MM-dd")) Green
    } finally {
        Remove-Item -Recurse -Force -LiteralPath $chk -ErrorAction SilentlyContinue
    }
}

# --- 本机证书签名：fnpack.exe 直接读 %APPDATA%\fnpack\certificates -----------------
function Invoke-LocalSign([string]$StageDir) {
    $status = (& $Fnpack cert status 2>&1 | Out-String)
    if ($status -notmatch "certificate is ready") {
        Say $status.Trim() DarkGray
        Fail "本机没有可用的开发者证书，先执行: fnpack cert import -key .\developer.key -crt .\developer.crt"
    }
    Push-Location $Root
    try {
        $out = & $Fnpack build -d $StageDir 2>&1
    } finally { Pop-Location }
    $out | ForEach-Object { Say "    $_" DarkGray }
    if ($LASTEXITCODE -ne 0) { Fail "本机 fnpack build（签名）失败" }
    $produced = Join-Path $Root "cupsprint.fpk"
    if (-not (Test-Path -LiteralPath $produced)) { Fail "未生成 cupsprint.fpk" }
    Assert-Signed $produced
    return $produced
}

# --- 旧通道：工程目录送上 NAS，用 root 证书 fnpack build -------------------------
#  证书用 `sudo fnpack cert import` 导在 root 名下（~/.config/fnpack/certificates），
#  只有 root 可见，所以远端必须 sudo；私钥不落到数据盘，临时目录用 /tmp。
function Invoke-RemoteSign([string]$StageDir) {
    $pw = $env:NAS_PASS
    if (-not $pw) { Fail "签名需要环境变量 NAS_PASS（NAS 登录口令，同时用于 sudo）" }
    foreach ($exe in @("ssh", "scp", "tar")) {
        if (-not (Get-Command "$exe.exe" -ErrorAction SilentlyContinue)) { Fail "缺少 $exe.exe（Windows OpenSSH 客户端）" }
    }

    $askDir = Join-Path $env:TEMP ("s2ask-" + [guid]::NewGuid().ToString("N").Substring(0, 6))
    New-Item -ItemType Directory -Force -Path $askDir | Out-Null
    $ask = Join-Path $askDir "askpass.cmd"
    [IO.File]::WriteAllText($ask, "@echo off`r`necho $pw`r`n", [Text.Encoding]::ASCII)
    $env:SSH_ASKPASS = $ask
    $env:SSH_ASKPASS_REQUIRE = "force"
    $env:DISPLAY = "localhost:0"

    $sshOpt = @("-o", "StrictHostKeyChecking=no", "-o", "ConnectTimeout=10",
                "-o", "PreferredAuthentications=password", "-o", "PubkeyAuthentication=no",
                "-o", "NumberOfPasswordPrompts=1")
    $remote = "$NasTmp-$PID"
    $tarLocal = Join-Path $env:TEMP ("cupsprint-stage-" + [guid]::NewGuid().ToString("N").Substring(0, 6) + ".tar")

    try {
        Say "  签名: 打包工程目录 → $tarLocal" DarkGray
        & tar -cf $tarLocal -C $StageDir . 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail "本地 tar 打包工程目录失败" }

        Say "  签名: 上传 → ${Nas}:$remote" DarkGray
        & ssh @sshOpt $Nas "mkdir -p $remote" 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail "无法在 NAS 建临时目录 $remote" }
        & scp @sshOpt -q $tarLocal "${Nas}:$remote/payload.tar" 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail "scp 上传失败" }

        Say "  签名: 远端解包 + sudo fnpack build（root 开发者证书）" DarkGray
        & ssh @sshOpt $Nas "cd $remote && mkdir -p p && tar xf payload.tar -C p && ls p/manifest" 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail "远端解包失败" }

        $pw | & ssh @sshOpt $Nas "cd $remote && sudo -S -p '' fnpack build -d p" 2>&1 |
            ForEach-Object { Say "    $_" DarkGray }
        if ($LASTEXITCODE -ne 0) { Fail "远端 fnpack build（签名）失败" }

        $signed = Join-Path $Root "cupsprint.signed.fpk"
        & scp @sshOpt -q "${Nas}:$remote/cupsprint.fpk" $signed 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $signed)) { Fail "取回签名包失败" }

        # 签名痕迹硬断言: 没有 META-INF 就当没签上
        Assert-Signed $signed

        return $signed
    } finally {
        & ssh @sshOpt $Nas "rm -rf $remote" 2>&1 | Out-Null
        if (Test-Path -LiteralPath $tarLocal) { Remove-Item -LiteralPath $tarLocal -Force }
        Remove-Item -Recurse -Force -LiteralPath $askDir -ErrorAction SilentlyContinue
        Remove-Item Env:SSH_ASKPASS -ErrorAction SilentlyContinue
        Remove-Item Env:SSH_ASKPASS_REQUIRE -ErrorAction SilentlyContinue
    }
}

if (-not (Test-Path -LiteralPath $Fnpack)) { Fail "缺少 build\tools\fnpack.exe" }

Say ""
Say "  cupsprint fpk 打包  $Version / $Platform" Cyan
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
Copy-Lf (Join-Path $TplDir "wizard\config")    (Join-Path $FpkDir "wizard\config")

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

# --- 4. app/ 载荷：与 /usr/local/cupsprint 完全同构 ---------------------------
$appMap = @(
    @{ Src = "bin\cupsprint";          Dst = "bin\cupsprint" },
    @{ Src = "etc\cupsprint.conf";     Dst = "etc\cupsprint.conf" },
    @{ Src = "etc\cupsd.conf";       Dst = "etc\cupsd.conf" },
    @{ Src = "etc\cups-files.conf";  Dst = "etc\cups-files.conf" },
    @{ Src = "systemd\cupsprint.service";            Dst = "systemd\cupsprint.service" },
    @{ Src = "systemd\cupsprint-rescan.service";     Dst = "systemd\cupsprint-rescan.service" },
    @{ Src = "systemd\cupsprint-health.service";     Dst = "systemd\cupsprint-health.service" },
    @{ Src = "systemd\cupsprint-health.timer";       Dst = "systemd\cupsprint-health.timer" },
    @{ Src = "systemd\cupsprint-action.service";     Dst = "systemd/cupsprint-action.service" },
    @{ Src = "systemd\cupsprint-action.path";        Dst = "systemd/cupsprint-action.path" },
    @{ Src = "udev\99-cupsprint.rules";             Dst = "udev\99-cupsprint.rules" },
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

# --- 5. 打包（-Sign 本机签名 / -RemoteSign 旧 NAS 通道 / 都不带则侧载包）-----
if ($Sign -and $RemoteSign) { Fail "-Sign 与 -RemoteSign 只能选一个" }
$signMode = "否 (fnpack --nosign 侧载包)"
if ($Sign) {
    $signMode = "是 (本机开发者证书, 包内含 META-INF)"
    $produced = Invoke-LocalSign $FpkDir
} elseif ($RemoteSign) {
    $signMode = "是 (NAS root 开发者证书, 包内含 META-INF)"
    $produced = Invoke-RemoteSign $FpkDir
} else {
    Push-Location $Root
    try {
        $out = & $Fnpack build --nosign -d $FpkDir 2>&1
    } finally { Pop-Location }
    $out | ForEach-Object { Say "    $_" DarkGray }
    if ($LASTEXITCODE -ne 0) { Fail "fnpack build 失败" }
    $produced = Join-Path $Root "cupsprint.fpk"
    if (-not (Test-Path -LiteralPath $produced)) { Fail "未生成 cupsprint.fpk" }
}

# --- 6. 产物落 dist + 逐项校验 --------------------------------------------
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$final = Join-Path $DistDir ("cupsprint-{0}-{1}.fpk" -f $Version, $Platform)
Copy-Item -LiteralPath $produced -Destination $final -Force
Remove-Item -LiteralPath $produced -Force

$work = Join-Path $env:TEMP ("cupsprint-fpk-check-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
& tar -xzf $final -C $work
if ($LASTEXITCODE -ne 0) { Fail "fpk 无法解包" }

$pkgManifest = [IO.File]::ReadAllText((Join-Path $work "manifest"), [Text.Encoding]::UTF8)
$declared = ($pkgManifest -split "`n" | Where-Object { $_ -match "^\s*checksum\s*=" } | Select-Object -First 1) -replace ".*=\s*", ""
$actual = (Get-FileHash -LiteralPath (Join-Path $work "app.tgz") -Algorithm MD5).Hash.ToLower()
if ($declared.Trim() -ne $actual) { Fail "checksum 不符: 包内=$declared 实际=$actual" }
Say "  [ok] checksum 匹配 app.tgz ($actual)" Green

$entries = & tar -tzf (Join-Path $work "app.tgz")
foreach ($need in @("bin/cupsprint", "etc/cupsd.conf", "etc/cups-files.conf", "systemd/cupsprint.service", "systemd/cupsprint-action.service", "systemd/cupsprint-action.path", "udev/99-cupsprint.rules",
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
$lines.Add("# cupsprint $Version / $Platform  fpk 内容指纹")
$lines.Add("# manifest.checksum (app.tgz md5) = $actual")
$lines.Add("# 生成时间 = $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
$lines.Add("# 注意: .fpk 的 SHA256 每次打包都会变 (fnpack 写入打包时刻), 追溯请比对本表")
$lines.Add("# 签名 = " + $signMode)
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
[IO.File]::WriteAllText($sumFile, ("{0}  cupsprint-{1}-{2}.fpk`n" -f $sha, $Version, $Platform), $Utf8NoBom)

Remove-Item -Recurse -Force -LiteralPath $work

$sizeKB = [math]::Round((Get-Item -LiteralPath $final).Length / 1KB, 1)
Say ""
Say "  产物: $final"
Say "  大小: $sizeKB KB"
Say "  SHA256: $sha"
Say "  校验: $sumFile"
Say ""
