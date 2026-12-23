# =============================================================================
#  build.ps1 — 把 src/ 打包成单文件自解压安装包 cupsprint-<ver>.run
#  产物: dist\cupsprint-<ver>.run  dist\cupsprint-<ver>.run.sha256
#  设计: 不打包 tar, 用 __FILE__ 段直接内嵌文本, 装机时逐文件 sha256 校验
# =============================================================================
param(
  [string]$Version = "1.3.0",
  [string]$OutDir  = ""
)

$ErrorActionPreference = "Stop"
$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not $OutDir) { $OutDir = Join-Path $Root "dist" }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# 源文件 -> 安装落点(相对 /usr/local/cupsprint) + 权限
$Files = @(
  @{ Src = "src/bin/cupsprint";              Rel = "bin/cupsprint";              Mode = "0755" },
  @{ Src = "src/etc/cupsprint.conf";         Rel = "etc/cupsprint.conf";         Mode = "0644" },
  @{ Src = "src/etc/cupsd.conf";           Rel = "etc/cupsd.conf";           Mode = "0644" },
  @{ Src = "src/etc/cups-files.conf";      Rel = "etc/cups-files.conf";      Mode = "0640" },
  @{ Src = "src/systemd/cupsprint.service";         Rel = "systemd/cupsprint.service";         Mode = "0644" },
  @{ Src = "src/systemd/cupsprint-rescan.service";  Rel = "systemd/cupsprint-rescan.service";  Mode = "0644" },
  @{ Src = "src/systemd/cupsprint-health.service";  Rel = "systemd/cupsprint-health.service";  Mode = "0644" },
  @{ Src = "src/systemd/cupsprint-health.timer";    Rel = "systemd/cupsprint-health.timer";    Mode = "0644" },
  @{ Src = "src/systemd/cupsprint-action.service";  Rel = "systemd/cupsprint-action.service";  Mode = "0644" },
  @{ Src = "src/systemd/cupsprint-action.path";     Rel = "systemd/cupsprint-action.path";     Mode = "0644" },
  @{ Src = "src/udev/99-cupsprint.rules";    Rel = "udev/99-cupsprint.rules";    Mode = "0644" },
  @{ Src = "src/README.md";                Rel = "README.md";                Mode = "0644" }
)

function Normalize([string]$text) {
  $t = $text -replace "`r`n", "`n" -replace "`r", "`n"
  $lines = $t.Split("`n")
  $i = $lines.Count - 1
  while ($i -ge 0 -and $lines[$i] -eq "") { $i-- }
  if ($i -lt 0) { return "`n" }
  $body = ($lines[0..$i] -join "`n")
  return $body + "`n"
}

function Sha256Hex([byte[]]$bytes) {
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try { ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString("x2") }) -join "" }
  finally { $sha.Dispose() }
}

$enc = New-Object System.Text.UTF8Encoding($false)
$sb = New-Object System.Text.StringBuilder

# ---------------------------------------------------------------- 头部驱动
$header = @'
#!/bin/bash
# =============================================================================
#  cupsprint __VER__  自解压安装包
#  用法: sudo ./cupsprint-__VER__.run [--dry-run] [--offline-dir DIR]
#        ./cupsprint-__VER__.run --self-test     只校验包完整性, 不装
#        sudo ./cupsprint-__VER__.run --uninstall
# =============================================================================
set -u
CP_VER="__VER__"
TARGET="/usr/local/cupsprint"
BODY_START="__PAYLOAD_BEGIN__"
SELF="$0"

say()  { printf '%s\n' "$*"; }
fail() { printf '[x] %s\n' "$*" >&2; exit 1; }

need_root() { [ "$(id -u)" = "0" ] || fail "需要 root: sudo $SELF $*"; }

payload_stream() { sed "1,/^${BODY_START}\$/d" "$SELF"; }

unpack() {
  local dest="$1"
  payload_stream | awk -v dest="$dest" '
    function mkdirs(p,   a,n,i,q) {
      n=split(p,a,"/"); q=""
      for(i=1;i<n;i++){ q=q"/"a[i]; system("mkdir -p \"" q "\"") }
    }
    /^__FILE__ / { rel=$2; mode=$3; out=dest"/"rel; mkdirs(out); printf "" > out; next }
    /^__CP_EOF__$/ { close(out); out=""; next }
    out!="" { print >> out }
  '
}

verify() {
  local dest="$1" bad=0 cnt=0 tag rel mode sha f got
  while read -r tag rel mode sha; do
    [ "$tag" = "__FILE__" ] || continue
    cnt=$((cnt+1))
    f="$dest/$rel"
    if [ ! -f "$f" ]; then say "[x] 缺失 $rel"; bad=1; continue; fi
    got=$(sha256sum "$f" | awk "{print \$1}")
    if [ "$got" != "$sha" ]; then say "[x] 校验失败 $rel"; bad=1; fi
  done < <(payload_stream)
  [ "$cnt" -gt 0 ] || { say "[x] 载荷为空, 包已损坏"; return 1; }
  [ "$bad" = "0" ] || return 1
  while read -r tag rel mode sha; do
    [ "$tag" = "__FILE__" ] || continue
    chmod "$mode" "$dest/$rel"
  done < <(payload_stream)
  return 0
}

list_files() { payload_stream | awk '/^__FILE__ /{print "  "$2" ("$3")"}'; }

case "${1:-}" in
  --self-test)
    tmp=$(mktemp -d /tmp/cupsprint-selftest.XXXXXX) || fail "mktemp 失败"
    trap 'rm -rf "$tmp"' EXIT
    unpack "$tmp" || fail "解包失败"
    verify "$tmp" || fail "包完整性校验失败"
    say "[ok] 自检通过: cupsprint $CP_VER, $(payload_stream | awk '/^__FILE__ /{c++} END{print c+0}') 个文件全部匹配"
    exit 0 ;;
  --list)
    list_files; exit 0 ;;
  --version|-V)
    say "cupsprint $CP_VER"; exit 0 ;;
  --help|-h)
    sed -n '3,12p' "$SELF"; exit 0 ;;
  --uninstall)
    need_root "$@"
    [ -x "$TARGET/bin/cupsprint" ] || fail "未检测到已安装的 cupsprint"
    shift
    exec "$TARGET/bin/cupsprint" uninstall "$@" ;;
esac

need_root "$@"

say ""
say "  cupsprint $CP_VER  安装包"
say "  ------------------------------------------"
say "  目标目录: $TARGET"
say ""

# --dry-run: 解包到临时目录演练, 不触碰 $TARGET
DRYSTAGE=""
for a in "$@"; do [ "$a" = "--dry-run" ] && DRYSTAGE=1; done
if [ -n "$DRYSTAGE" ]; then
  STAGE=$(mktemp -d /tmp/cupsprint-dryrun.XXXXXX) || fail "mktemp 失败"
  trap 'rm -rf "$STAGE"' EXIT
  unpack "$STAGE" || fail "解包失败"
  verify "$STAGE" || fail "包完整性校验失败"
  say "  [ok] 解包完成, 文件校验全部通过 (演练目录 $STAGE, 不写入 $TARGET)"
  say ""
  "$STAGE/bin/cupsprint" __install "$@"; rc=$?
  rm -rf "$STAGE"
  exit $rc
fi

# 旧版本保留一份可回退的副本
if [ -f "$TARGET/bin/cupsprint" ]; then
  mkdir -p "$TARGET/.prev"
  cp -a "$TARGET/bin/cupsprint" "$TARGET/.prev/cupsprint.prev" 2>/dev/null || true
  say "  [i] 检测到旧版本, 已备份到 $TARGET/.prev/cupsprint.prev"
fi

mkdir -p "$TARGET" || fail "无法创建 $TARGET"
unpack "$TARGET" || fail "解包失败"
if ! verify "$TARGET"; then
  if [ -f "$TARGET/.prev/cupsprint.prev" ]; then
    cp -a "$TARGET/.prev/cupsprint.prev" "$TARGET/bin/cupsprint"
    say "[!] 已回退到上一版"
  fi
  fail "文件校验失败, 安装中止"
fi
say "  [ok] 解包完成, 文件校验全部通过"
say ""

exec "$TARGET/bin/cupsprint" __install "$@"
'@

$header = Normalize $header
$header = $header.Replace("__VER__", $Version)
if (-not $header.EndsWith("`n")) { throw "头部缺少结尾换行" }
[void]$sb.Append($header)
[void]$sb.Append("__PAYLOAD_BEGIN__`n")

# ---------------------------------------------------------------- 载荷
foreach ($f in $Files) {
  $path = Join-Path $Root $f.Src
  if (-not (Test-Path -LiteralPath $path)) { throw "缺少源文件: $($f.Src)" }
  $text = [System.IO.File]::ReadAllText($path, $enc)
  $norm = Normalize $text
  $bytes = $enc.GetBytes($norm)
  $sha = Sha256Hex $bytes
  [void]$sb.Append("__FILE__ $($f.Rel) $($f.Mode) $sha`n")
  [void]$sb.Append($norm)
  [void]$sb.Append("__CP_EOF__`n")
  Write-Host ("  + {0,-40} {1} {2}" -f $f.Rel, $f.Mode, $sha.Substring(0,12))
}

$outText = $sb.ToString()
$outFile = Join-Path $OutDir ("cupsprint-{0}.run" -f $Version)
[System.IO.File]::WriteAllText($outFile, $outText, $enc)

# LF 校验: 不允许出现 CR
$raw = [System.IO.File]::ReadAllBytes($outFile)
if ($raw -contains 13) { throw "产物含 CR 字符, 行尾不是纯 LF" }

$fileSha = Sha256Hex $raw
$sumFile = "$outFile.sha256"
[System.IO.File]::WriteAllText($sumFile, ("{0}  cupsprint-{1}.run`n" -f $fileSha, $Version), $enc)

$lines = ($outText -split "`n").Count
Write-Host ""
Write-Host ("产物: {0}" -f $outFile)
Write-Host ("大小: {0:N1} KB / {1} 行" -f ($raw.Length / 1KB), $lines)
Write-Host ("SHA256: {0}" -f $fileSha)
Write-Host ("校验: {0}" -f $sumFile)
