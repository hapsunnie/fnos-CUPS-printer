#!/bin/bash
# =============================================================================
#  s2print 内嵌页面 (fnOS CGI)
#  访问路径: /cgi/ThirdParty/s2print/index.cgi/
#  数据来源: s2print ui-snapshot 落下的 /var/lib/s2print/ui.tsv (只读)
#  本 CGI 不监听任何端口, 由 fnOS 自带 Web 服务以同源 CGI 方式执行
# =============================================================================
set -u
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
umask 022

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
TPL="$SELF_DIR/index.html"
STATE="${S2PRINT_UI_STATE:-/var/lib/s2print/ui.tsv}"
BIN=/usr/local/s2print/bin/s2print
[ -x "$BIN" ] || BIN="$SELF_DIR/../bin/s2print"

h() { # html 转义
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

# --- 快照过期则尝试刷新(需要 root, 失败就沿用过期的) --------------------------
if [ -x "$BIN" ]; then
  stale=1
  if [ -f "$STATE" ]; then
    mtime=$(stat -c %Y "$STATE" 2>/dev/null || echo 0)
    [ $(( $(date +%s) - mtime )) -lt 45 ] && stale=0
  fi
  [ "$stale" = "1" ] && "$BIN" ui-snapshot >/dev/null 2>&1
fi

tmp=$(mktemp -d /tmp/s2print-ui.XXXXXX) || {
  printf 'Content-Type: text/html; charset=utf-8\r\n\r\n<html><body>临时目录创建失败</body></html>'
  exit 0
}
trap 'rm -rf "$tmp"' EXIT

# --- 读取快照 ---------------------------------------------------------------
ver=""; host=""; ip=""; stamp=""; tls="off"
q_cups="unknown"; q_avahi="unknown"; q_port=""; q_mdns=""
: > "$tmp/cards"; : > "$tmp/pending"; : > "$tmp/notice"

if [ -r "$STATE" ]; then
  while IFS=$'\t' read -r sec v1 v2 v3 v4 v5 v6 v7 v8 v9 || [ -n "${v1:-}" ]; do
    case "$sec" in
      meta)
        case "$v1" in
          version) ver="$v2";; host) host="$v2";; ip) ip="$v2";;
          time) stamp="$v2";; tls) tls="$v2";;
        esac ;;
      svc)
        case "$v1" in
          cups) q_cups="$v2";; avahi) q_avahi="$v2";;
          port631) q_port="$v2";; mdns) q_mdns="$v2";;
        esac ;;
      queue)
        # v1=队列 v2=机型 v3=设备 v4=状态 v5=作业数 v6=驱动 v7=广播 v8=彩色 v9=双面
        qname="$v1"; qmodel="$v2"; quri="$v3"; qstate="$v4"; qjobs="$v5"; qdrv="$v6"; qadv="$v7"; qcol="$v8"; qdup="$v9"
        case "$qstate" in
          打印中) pill="ok";;
          空闲)   pill="ok";;
          已停用) pill="bad";;
          离线)   pill="warn";;
          *)      pill="warn";;
        esac
        {
          printf '<article class="card">\n'
          printf '  <div class="row"><h3>%s</h3><span class="pill %s">%s</span>' "$(h "$qmodel")" "$pill" "$(h "$qstate")"
          [ "${qjobs:-0}" -gt 0 ] 2>/dev/null && printf '<span class="pill warn">排队 %s</span>' "$(h "$qjobs")"
          printf '</div>\n'
          printf '  <div class="kv"><span class="k">队列</span><code>%s</code></div>\n' "$(h "$qname")"
          printf '  <div class="kv"><span class="k">接口</span><code>%s</code></div>\n' "$(h "$quri")"
          printf '  <div class="kv"><span class="k">驱动</span><code>%s</code></div>\n' "$(h "${qdrv:--}")"
          printf '  <div class="badges">'
          if [ "$qadv" = "1" ]; then
            printf '<span class="badge">Bonjour 已广播</span>'
          else
            printf '<span class="badge off">未广播</span>'
          fi
          printf '<span class="badge">AirPrint / Mopria</span>'
          [ "$qcol" = "T" ] && printf '<span class="badge">彩色</span>'
          [ "$qdup" = "T" ] && printf '<span class="badge">双面</span>'
          printf '</div>\n'
          printf '  <div class="addr"><span class="k">打印地址</span><code>ipp://%s:631/printers/%s</code>' \
                 "$(h "${ip:-$host}")" "$(h "$qname")"
          [ "$tls" = "on" ] && printf '<code style="display:block;margin-top:3px">ipps://%s:631/printers/%s</code>' \
                 "$(h "${ip:-$host}")" "$(h "$qname")"
          printf '</div>\n</article>\n'
        } >> "$tmp/cards" ;;
      pending)
        # v1=uri v2=厂商 v3=型号
        {
          printf '<article class="card">\n'
          printf '  <div class="row"><h3>%s</h3><span class="pill warn">尚未建队列</span></div>\n' "$(h "$v3")"
          printf '  <div class="kv"><span class="k">厂商</span><code>%s</code></div>\n' "$(h "$v2")"
          printf '  <div class="kv"><span class="k">接口</span><code>%s</code></div>\n' "$(h "$v1")"
          printf '  <div class="badges"><span class="badge off">执行 s2print rescan 或重新插拔即可自动建立</span></div>\n'
          printf '</article>\n'
        } >> "$tmp/pending" ;;
    esac
  done < "$STATE"
fi

# --- 状态条 -----------------------------------------------------------------
stat_item() { # stat_item <标签> <值> <级别>
  printf '<div class="stat"><div class="k">%s</div><div class="v"><span class="dot %s"></span>%s</div></div>' \
    "$1" "$3" "$2"
}
lv() { # systemd 状态 -> 级别
  case "$1" in active) echo ok;; inactive|failed) echo bad;; *) echo warn;; esac
}
svc_text() { # systemd 状态 -> 中文
  case "$1" in
    active)   echo "运行中";;
    inactive) echo "已停止";;
    failed)   echo "异常";;
    unknown|"") echo "未知";;
    *) echo "$1";;
  esac
}
{
  stat_item "CUPS 打印服务" "$(svc_text "$q_cups")" "$(lv "$q_cups")"
  if [ "${q_port:-0}" -gt 0 ] 2>/dev/null; then
    stat_item "IPP 端口 631" "已监听" "ok"
  else
    stat_item "IPP 端口 631" "未监听" "bad"
  fi
  if [ "${q_mdns:-0}" -gt 0 ] 2>/dev/null; then
    stat_item "Bonjour 广播" "${q_mdns} 个队列" "ok"
  else
    stat_item "Bonjour 广播" "无广播" "warn"
  fi
} > "$tmp/status"

# --- 提示条 -----------------------------------------------------------------
if [ ! -r "$STATE" ]; then
  printf '<div class="warnbar">还没有读到打印机状态。如果刚安装完，稍等几秒后点右上角“刷新”。</div>' > "$tmp/notice"
elif [ "$q_cups" != "active" ]; then
  printf '<div class="warnbar">CUPS 服务当前不是运行状态，手机此时看不到打印机。可在终端执行 sudo s2print doctor 查看原因。</div>' > "$tmp/notice"
elif [ "$q_avahi" != "active" ]; then
  printf '<div class="warnbar">Bonjour 广播服务未运行，iOS / Android 的自动发现会失效；ipp:// 地址仍然可用。</div>' > "$tmp/notice"
fi

[ -s "$tmp/cards" ] || printf '<div class="empty">暂无打印机队列。把 USB 打印机插到 NAS 上会自动建立队列；也可以在终端执行 <code>sudo s2print rescan</code>。</div>\n' > "$tmp/cards"

if [ -s "$tmp/pending" ]; then
  {
    printf '<h2 class="sec">已插上、等待入列</h2>\n'
    cat "$tmp/pending"
  } > "$tmp/pending_block"
else
  : > "$tmp/pending_block"
fi

# --- 页脚 -------------------------------------------------------------------
{
  printf '数据更新于 %s' "$(h "${stamp:-未知}")"
  [ -n "$host" ] && printf ' · %s' "$(h "$host")"
  printf '，页面每 45 秒自动刷新；后台巡检每 5 分钟刷新一次状态。'
} > "$tmp/foot"

{
  printf '<script>setTimeout(function(){ location.reload(); }, 45000);</script>'
} > "$tmp/head"

# --- 模板拼装 ---------------------------------------------------------------
printf 'Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store, no-cache\r\nX-Content-Type-Options: nosniff\r\n\r\n'

if [ ! -r "$TPL" ]; then
  printf '<html><body>缺少页面模板 index.html</body></html>'
  exit 0
fi

awk -v fix_v="$(h "${ver:-}")" \
    -v f_status="$tmp/status" -v f_cards="$tmp/cards" -v f_pending="$tmp/pending_block" \
    -v f_notice="$tmp/notice" -v f_foot="$tmp/foot" -v f_head="$tmp/head" '
  function emit(f,   l) { while ((getline l < f) > 0) print l; close(f) }
  /^[ \t]*@@STATUS@@[ \t]*$/  { emit(f_status);  next }
  /^[ \t]*@@CARDS@@[ \t]*$/   { emit(f_cards);   next }
  /^[ \t]*@@PENDING@@[ \t]*$/ { emit(f_pending); next }
  /^[ \t]*@@NOTICE@@[ \t]*$/  { emit(f_notice);  next }
  /^[ \t]*@@FOOT@@[ \t]*$/    { emit(f_foot);    next }
  /^[ \t]*@@HEAD@@[ \t]*$/    { emit(f_head);    next }
  { gsub(/@@VER@@/, fix_v); print }
' "$TPL"
exit 0
