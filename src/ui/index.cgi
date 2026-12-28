#!/bin/bash
# =============================================================================
#  cupsprint 内嵌页面 (fnOS CGI)
#  访问路径: /cgi/ThirdParty/cupsprint/index.cgi/
#  数据来源: cupsprint ui-snapshot 落下的 /var/lib/cupsprint/ui.tsv (只读)
#  写操作:   只把"动词 + 枚举参数"写成请求文件, 由 root 侧 cupsprint-action.path
#            触发 cupsprint action-drain 执行; 本 CGI 不执行任何命令
# =============================================================================
#  首屏:     先出骨架(head/样式/标题)再渲染; 快照过期时只投 verb=ui 请求异步补,
#            绝不在这里同步跑 ui-snapshot(它会等 lpinfo/lpstat, 曾导致白屏数秒)
set -u
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
umask 022

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
TPL="$SELF_DIR/index.html"
STATE="${CUPSPRINT_UI_STATE:-/var/lib/cupsprint/ui.tsv}"
BIN=/usr/local/cupsprint/bin/cupsprint
[ -x "$BIN" ] || BIN="$SELF_DIR/../bin/cupsprint"

# --- 配置(只读主程序的默认值, 不执行任何动作) --------------------------------
MODE="full"
ADIR="/var/lib/cupsprint/action"
if [ -r /etc/cupsprint/cupsprint.conf ]; then
  # shellcheck disable=SC1091
  . /etc/cupsprint/cupsprint.conf 2>/dev/null
fi
MODE="${CP_WEB_ACTIONS:-full}"
ADIR="${CP_ACTION_DIR:-/var/lib/cupsprint/action}"

# 局部刷新: ./?fmt=frag 只回 <div id="live"> 里的内容
FRAG=0
case "${QUERY_STRING:-}" in *fmt=frag*) FRAG=1;; esac

h() { # html 转义
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

udec() { local s="$1"; s=${s//+/ }; printf '%b' "${s//%/\\x}"; }

token_make() {
  local seed
  seed="$(cat /etc/machine-id 2>/dev/null)$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)$(date +%Y%m%d%H)"
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s' "$seed" | sha256sum | cut -c1-16
  else
    printf '%s' "$seed" | md5sum | cut -c1-16
  fi
}
TOKEN=$(token_make)

hidden() { printf '<input type="hidden" name="%s" value="%s">' "$1" "$(h "$2")"; }

# --- 写操作目录是否可写 ------------------------------------------------------
ACT_OK=0
if [ "$MODE" != "off" ]; then
  if mkdir -p "$ADIR/q" 2>/dev/null && [ -w "$ADIR/q" ]; then ACT_OK=1; fi
fi

# --- POST: 校验后只写请求文件 ------------------------------------------------
post_err=""
r_verb=""; r_queue=""; r_mode=""; r_kw=""; r_tok=""
if [ "$FRAG" != "1" ] && [ "${REQUEST_METHOD:-GET}" = "POST" ]; then
  len="${CONTENT_LENGTH:-0}"
  case "$len" in ''|*[!0-9]*) len=0;; esac
  if [ "$len" -gt 4096 ]; then
    post_err="请求过大"
  else
    body=""
    [ "$len" -gt 0 ] && body=$(head -c "$len" 2>/dev/null)
    if [ -n "$body" ]; then
      _oifs=$IFS; IFS='&'; set -f
      for kv in $body; do
        k="${kv%%=*}"; v="${kv#*=}"; v=$(udec "$v")
        case "$k" in
          verb)  r_verb=$(printf '%s' "$v" | tr -cd 'A-Za-z-' | cut -c1-12);;
          queue) r_queue=$(printf '%s' "$v" | cut -c1-64);;
          mode)  r_mode=$(printf '%s' "$v" | tr -cd 'A-Za-z' | cut -c1-8);;
          kw)    r_kw=$(printf '%s' "$v" | tr -cd 'A-Za-z0-9._:/%+,- ' | cut -c1-96);;
          token) r_tok=$(printf '%s' "$v" | tr -cd 'A-Za-z0-9' | cut -c1-32);;
        esac
      done
      set +f; IFS=$_oifs
    fi

    case "$r_verb" in
      rescan|test|del|set-driver) ;;
      *) post_err="未知操作";;
    esac
    [ -z "$post_err" ] && [ "$r_tok" != "$TOKEN" ] && post_err="页面已过期，请刷新后重试"
    case "$r_queue" in
      *[!A-Za-z0-9._-]*) post_err="队列名非法";;
    esac
    [ ${#r_queue} -gt 48 ] && post_err="队列名过长"
    case "$r_mode" in auto|raw|model) ;; *) r_mode="auto";; esac

    if [ -z "$post_err" ]; then
      case "$r_verb" in
        rescan|test) [ "$MODE" = "off" ] && post_err="页面写操作已关闭";;
        *)           [ "$MODE" = "full" ] || post_err="该操作需要 CP_WEB_ACTIONS=full";;
      esac
    fi
    if [ -z "$post_err" ] && [ "$ACT_OK" != "1" ]; then
      post_err="写操作目录不可写（$ADIR），请在终端执行对应命令"
    fi
    if [ -z "$post_err" ]; then
      reqf="$ADIR/q/$(date +%s)-$$-$RANDOM.req"
      # ip / ua 只用于审计日志(页面侧拿不到登录账号), 全部做过滤
      r_ip=$(printf '%s' "${REMOTE_ADDR:-}" | tr -cd 'A-Za-z0-9.:' | cut -c1-45)
      r_ua=$(printf '%s' "${HTTP_USER_AGENT:-}" | tr -d '\r\n\t' | cut -c1-48)
      if printf 'verb=%s\nqueue=%s\nmode=%s\nkw=%s\nts=%s\nip=%s\nua=%s\n' \
           "$r_verb" "$r_queue" "$r_mode" "$r_kw" "$(date +%s)" "$r_ip" "$r_ua" > "$reqf" 2>/dev/null; then
        # 原地等 root 侧跑完(最多 4 秒): 正常 0.5~2 秒, 等到了这次重载就直接有结果条,
        # 不依赖页面的自动补刷。drain 侧另有 busy 标记兜底。
        _prev=$(cksum "$ADIR/result.tsv" 2>/dev/null)
        _w=0; _max=20; _sl=0.2
        sleep 0.2 2>/dev/null || { _max=4; _sl=1; }
        while [ "$_w" -lt "$_max" ]; do
          _cur=$(cksum "$ADIR/result.tsv" 2>/dev/null)
          [ "$_cur" != "$_prev" ] && break
          sleep "$_sl" 2>/dev/null || sleep 1
          _w=$((_w + 1))
        done
        printf 'Status: 303 See Other\r\nLocation: ./\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store, no-cache\r\n\r\n'
        printf '<html><head><meta http-equiv="refresh" content="0;url=./"></head><body>已提交，正在刷新…</body></html>'
        exit 0
      else
        post_err="写入请求失败"
      fi
    fi
  fi
fi

# --- 快照新鲜度: 过期也不在这里刷, 只给 root 侧投一个 verb=ui 请求 --------------
# 锁目录 .ui.lock 由 root 的 action-drain(处理完)删除; 超过 120 秒的残留锁自动作废
stale=1
if [ -f "$STATE" ]; then
  mtime=$(stat -c %Y "$STATE" 2>/dev/null || echo 0)
  [ $(( $(date +%s) - mtime )) -lt 90 ] && stale=0
fi
if [ "$stale" = "1" ] && [ "$ACT_OK" = "1" ]; then
  ui_lock="$ADIR/.ui.lock"
  if [ -d "$ui_lock" ]; then
    ui_lm=$(stat -c %Y "$ui_lock" 2>/dev/null || echo 0)
    [ $(( $(date +%s) - ui_lm )) -gt 120 ] && rmdir "$ui_lock" 2>/dev/null
  fi
  if mkdir "$ui_lock" 2>/dev/null; then
    if ! printf 'verb=ui\nts=%s\n' "$(date +%s)" > "$ADIR/q/$(date +%s)-$$-$RANDOM.req" 2>/dev/null; then
      rmdir "$ui_lock" 2>/dev/null
    fi
  fi
fi

tmp=$(mktemp -d /tmp/cupsprint-ui.XXXXXX) || {
  printf 'Content-Type: text/html; charset=utf-8\r\n\r\n<html><body>临时目录创建失败</body></html>'
  exit 0
}
trap 'rm -rf "$tmp"' EXIT
# --- 先出骨架: 立刻把 <head>/样式/标题推给浏览器, 再慢慢渲染内容 --------------
# 快照过期时并不在这里跑 ui-snapshot(那是 root 侧异步做的), 所以首屏是毫秒级
if [ "$FRAG" != "1" ]; then
  if [ ! -r "$TPL" ]; then
    printf 'Content-Type: text/html; charset=utf-8\r\n\r\n'
    printf '<html><body>缺少页面模板 index.html</body></html>'
    exit 0
  fi
  ever=$(awk -F'\t' '$1=="meta" && $2=="version"{print $3; exit}' "$STATE" 2>/dev/null)
  cat > "$tmp/head" <<'JSEOF'
<script>
(function(){
  var L = document.getElementById('live');
  if (!L) return;
  var busy = false;
  function upd(){
    if (document.hidden || busy) return;
    var a = document.activeElement;
    if (a && L.contains(a) && /^(INPUT|SELECT|TEXTAREA)$/.test(a.tagName)) return;
    busy = true;
    fetch('./?fmt=frag', { cache:'no-store' })
      .then(function(r){ return r.text(); })
      .then(function(h){ if (h) L.innerHTML = h; })
      .catch(function(){})
      .then(function(){ busy = false; });
  }
  setInterval(upd, 8000);
  document.addEventListener('visibilitychange', function(){ if (!document.hidden) upd(); });
})();
</script>
JSEOF
  printf 'Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store, no-cache\r\nX-Content-Type-Options: nosniff\r\n\r\n'
  awk -v fix_v="$(h "${ever:-}")" -v f_head="$tmp/head" '
    function emit(f,   l) { while ((getline l < f) > 0) print l; close(f) }
    /^[ \t]*@@EARLY@@[ \t]*$/ { exit }
    /^[ \t]*@@HEAD@@[ \t]*$/  { emit(f_head); next }
    { gsub(/@@VER@@/, fix_v); print }
  ' "$TPL"
fi

# --- 读取快照 ---------------------------------------------------------------
ver=""; host=""; ip=""; stamp=""; tls="off"; acts="$MODE"
q_cups="unknown"; q_avahi="unknown"; q_port=""; q_mdns=""
qmodel=""
: > "$tmp/cards"; : > "$tmp/pending"; : > "$tmp/notice"; : > "$tmp/result"

if [ -r "$STATE" ]; then
  while IFS=$'\t' read -r sec v1 v2 v3 v4 v5 v6 v7 v8 v9 || [ -n "${v1:-}" ]; do
    case "$sec" in
      meta)
        case "$v1" in
          version) ver="$v2";; host) host="$v2";; ip) ip="$v2";;
          time) stamp="$v2";; tls) tls="$v2";; actions) acts="$v2";;
        esac ;;
      svc)
        case "$v1" in
          cups) q_cups="$v2";; avahi) q_avahi="$v2";;
          port631) q_port="$v2";; mdns) q_mdns="$v2";;
        esac ;;
      qdrv)
        qmodel="$v2" ;;
      queue)
        # v1=队列 v2=机型 v3=设备 v4=状态 v5=作业数 v6=驱动 v7=广播 v8=彩色 v9=双面
        qname="$v1"; qmodel_name="$v2"; quri="$v3"; qstate="$v4"; qjobs="$v5"; qdrv="$v6"; qadv="$v7"; qcol="$v8"; qdup="$v9"
        case "$qstate" in
          打印中) pill="ok";;
          空闲)   pill="ok";;
          已停用) pill="bad";;
          离线)   pill="warn";;
          *)      pill="warn";;
        esac
        {
          printf '<article class="card">\n'
          printf '  <div class="row"><h3>%s</h3><span class="pill %s">%s</span>' "$(h "$qmodel_name")" "$pill" "$(h "$qstate")"
          [ "${qjobs:-0}" -gt 0 ] 2>/dev/null && printf '<span class="pill warn">排队 %s</span>' "$(h "$qjobs")"
          printf '</div>\n'
          printf '  <div class="kv"><span class="k">队列</span><code>%s</code></div>\n' "$(h "$qname")"
          printf '  <div class="kv"><span class="k">接口</span><code>%s</code></div>\n' "$(h "$quri")"
          printf '  <div class="kv"><span class="k">驱动</span><code>%s</code>' "$(h "${qdrv:--}")"
          if [ -n "${qmodel:-}" ] && [ "$qmodel" != "-" ] && [ "$qmodel" != "$qdrv" ]; then
            printf '<span class="k2">%s</span>' "$(h "$qmodel")"
          fi
          printf '</div>\n'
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
          printf '</div>\n'

          # --- 写操作按钮(仅在触发词允许时出现) ---
          if [ "$MODE" != "off" ]; then
            printf '  <div class="acts">'
            printf '<form method="post" action="./">%s%s%s<button class="btn" type="submit">打印测试页</button></form>' \
              "$(hidden token "$TOKEN")" "$(hidden verb "test")" "$(hidden queue "$qname")"
            if [ "$MODE" = "full" ]; then
              printf '<form method="post" action="./" onsubmit="return confirm(%s)">%s%s%s<button class="btn danger" type="submit">删除队列</button></form>' \
                "'删除后手机端立刻看不到这台打印机，确定吗？'" \
                "$(hidden token "$TOKEN")" "$(hidden verb "del")" "$(hidden queue "$qname")"
              printf '<form class="drv" method="post" action="./">%s%s%s<select name="mode"><option value="auto">自动重选驱动</option><option value="raw">raw（交给客户端驱动）</option><option value="model">指定型号</option></select><input name="kw" placeholder="型号关键词" maxlength="64" size="14"><button class="btn" type="submit">换驱动</button></form>' \
                "$(hidden token "$TOKEN")" "$(hidden verb "set-driver")" "$(hidden queue "$qname")"
            fi
            printf '</div>\n'
          fi
          printf '</article>\n'
        } >> "$tmp/cards" ;;
      pending)
        # v1=uri v2=厂商 v3=型号
        {
          printf '<article class="card">\n'
          printf '  <div class="row"><h3>%s</h3><span class="pill warn">尚未建队列</span></div>\n' "$(h "$v3")"
          printf '  <div class="kv"><span class="k">厂商</span><code>%s</code></div>\n' "$(h "$v2")"
          printf '  <div class="kv"><span class="k">接口</span><code>%s</code></div>\n' "$(h "$v1")"
          if [ "$MODE" != "off" ]; then
            printf '  <div class="acts"><form method="post" action="./">%s%s<button class="btn" type="submit">重新扫描并建队列</button></form></div>\n' \
              "$(hidden token "$TOKEN")" "$(hidden verb "rescan")"
          else
            printf '  <div class="badges"><span class="badge off">执行 cupsprint rescan 或重新插拔即可自动建立</span></div>\n'
          fi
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

# --- 动作结果回显 -----------------------------------------------------------
{
  if [ -n "$post_err" ]; then
    printf '<div class="rbar err"><b>未执行</b> %s</div>\n' "$(h "$post_err")"
  fi
  if [ "$MODE" != "off" ] && [ "$ACT_OK" != "1" ]; then
    printf '<div class="rbar err">页面写操作暂不可用（动作目录不可写）。请在终端执行：<code>sudo cupsprint rescan</code> / <code>sudo cupsprint test &lt;队列&gt;</code></div>\n'
  fi
  if [ -r "$ADIR/result.tsv" ]; then
    IFS=$'\t' read -r a_epoch a_verb a_status a_queue a_msg a_cands < "$ADIR/result.tsv" || true
    if [ -n "${a_epoch:-}" ] && [ $(( $(date +%s) - a_epoch )) -lt 900 ]; then
      cls="ok"; [ "${a_status:-ok}" = "err" ] && cls="err"
      printf '<div class="rbar %s"><b>%s</b> %s<span class="rt">%s · %s</span>' \
        "$cls" "$(h "${a_verb:-}")" "$(h "${a_msg:-}")" "$(h "${a_queue:--}")" \
        "$(date -d "@$a_epoch" '+%H:%M:%S' 2>/dev/null)"
      if [ -n "${a_cands:-}" ]; then
        printf '<div class="cands">'
        for c in $(printf '%s' "$a_cands" | tr ',' ' '); do
          printf '<form method="post" action="./">%s%s%s%s<button class="btn sm" type="submit">%s</button></form>' \
            "$(hidden token "$TOKEN")" "$(hidden verb "set-driver")" "$(hidden queue "$a_queue")" \
            "$(hidden mode "model")$(hidden kw "$c")" "$(h "$c")"
        done
        printf '</div>'
      fi
      printf '</div>\n'
    fi
  fi
} > "$tmp/result"

# --- 提示条 -----------------------------------------------------------------
if [ ! -r "$STATE" ]; then
  printf '<div class="warnbar">还没有读到打印机状态，后台正在读取，几秒后自动出现（也可以点右上角“刷新”）。</div>' > "$tmp/notice"
elif [ "$q_cups" != "active" ]; then
  printf '<div class="warnbar">CUPS 服务当前不是运行状态，手机此时看不到打印机。可在终端执行 sudo cupsprint doctor 查看原因。</div>' > "$tmp/notice"
elif [ "$q_avahi" != "active" ]; then
  printf '<div class="warnbar">Bonjour 广播服务未运行，iOS / Android 的自动发现会失效；ipp:// 地址仍然可用。</div>' > "$tmp/notice"
fi

[ -s "$tmp/cards" ] || {
  printf '<div class="empty">暂无打印机队列。把 USB 打印机插到 NAS 上会自动建立队列'
  if [ "$MODE" != "off" ]; then
    printf '，也可以 <form method="post" action="./" style="display:inline">%s%s<button class="btn sm" type="submit">立即扫描</button></form>' \
      "$(hidden token "$TOKEN")" "$(hidden verb "rescan")"
  else
    printf '；也可以在终端执行 <code>sudo cupsprint rescan</code>'
  fi
  printf '。</div>\n'
} > "$tmp/cards"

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
  printf '，页面每 8 秒自动同步状态；后台巡检每 5 分钟刷新一次。'
} > "$tmp/foot"


# --- 输出 -------------------------------------------------------------------
if [ "$FRAG" = "1" ]; then
  # 局部刷新: 只回 <div id="live"> 里的片段, 页面直接套进 #live
  printf 'Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store, no-cache\r\n\r\n'
  awk -v f_status="$tmp/status" -v f_cards="$tmp/cards" -v f_pending="$tmp/pending_block" \
      -v f_notice="$tmp/notice" -v f_foot="$tmp/foot" -v f_result="$tmp/result" '
    function emit(f,   l) { while ((getline l < f) > 0) print l; close(f) }
    /^[ \t]*<div id="live">/          { inl = 1; next }
    /^[ \t]*<\/div><!-- \/live -->/   { exit }
    inl != 1                          { next }
    /^[ \t]*@@STATUS@@[ \t]*$/  { emit(f_status);  next }
    /^[ \t]*@@CARDS@@[ \t]*$/   { emit(f_cards);   next }
    /^[ \t]*@@PENDING@@[ \t]*$/ { emit(f_pending); next }
    /^[ \t]*@@NOTICE@@[ \t]*$/  { emit(f_notice);  next }
    /^[ \t]*@@RESULT@@[ \t]*$/  { emit(f_result);  next }
    /^[ \t]*@@FOOT@@[ \t]*$/    { emit(f_foot);    next }
    { print }
  ' "$TPL"
  exit 0
fi

# 整页: @@EARLY@@ 之前的骨架已在前面流式发出, 这里只补剩下的部分
awk -v fix_v="$(h "${ver:-}")" \
    -v f_status="$tmp/status" -v f_cards="$tmp/cards" -v f_pending="$tmp/pending_block" \
    -v f_notice="$tmp/notice" -v f_foot="$tmp/foot" -v f_result="$tmp/result" '
  function emit(f,   l) { while ((getline l < f) > 0) print l; close(f) }
  /^[ \t]*@@EARLY@@[ \t]*$/  { started = 1; next }
  started != 1               { next }
  /^[ \t]*@@STATUS@@[ \t]*$/  { emit(f_status);  next }
  /^[ \t]*@@CARDS@@[ \t]*$/   { emit(f_cards);   next }
  /^[ \t]*@@PENDING@@[ \t]*$/ { emit(f_pending); next }
  /^[ \t]*@@NOTICE@@[ \t]*$/  { emit(f_notice);  next }
  /^[ \t]*@@RESULT@@[ \t]*$/  { emit(f_result);  next }
  /^[ \t]*@@FOOT@@[ \t]*$/    { emit(f_foot);    next }
  { gsub(/@@VER@@/, fix_v); print }
' "$TPL"
exit 0