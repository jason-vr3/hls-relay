#!/bin/bash
# HLS 中继管理菜单 —— 就这一个文件，三种部署都用它（menu.sh）。
#   VPS + Docker：在仓库根目录 bash menu.sh（或在 docker/ 里 bash ../menu.sh）。
#   OpenWrt + Docker：在路由器上 bash menu.sh，和 VPS 版同一个文件。
#   VPS + 裸机：装完 bash /root/hls-relay/menu.sh（install.sh 会拷过去）。
# 后端自动检测（MENU_BACKEND 可强制指定 docker / baremetal），不用分版本。
# 频道从 streams.conf 读，改频道表不用改菜单。
# 功能：状态、实时带宽/码流、频道管理、Token 管理、服务管理。
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# --- 后端检测 ---
# MENU_BACKEND 可强制指定 docker / baremetal。自动检测：
#   脚本旁边有 docker/relay/streams.conf（从仓库根目录跑），或旁边就是
#   relay/streams.conf（从 docker/ 里跑）→ docker；
#   /root/hls-relay/streams.conf 存在 → baremetal；
#   都没有 → 默认 docker（等容器起来再说）。
BACKEND="${MENU_BACKEND:-}"
if [ -z "$BACKEND" ]; then
  if [ -f "$SCRIPT_DIR/docker/relay/streams.conf" ]; then
    BACKEND=docker; DOCKER_DIR="$SCRIPT_DIR/docker"
  elif [ -f "$SCRIPT_DIR/relay/streams.conf" ]; then
    BACKEND=docker; DOCKER_DIR="$SCRIPT_DIR"
  elif [ -f /root/hls-relay/streams.conf ]; then
    BACKEND=baremetal
  else
    BACKEND=docker; DOCKER_DIR="$SCRIPT_DIR/docker"
  fi
fi
if [ "$BACKEND" = docker ]; then
  DOCKER_DIR="${DOCKER_DIR:-$SCRIPT_DIR}"
  # .env 里的 RELAY_HOST / RELAY_PORT 只用来显示链接，服务本身由 compose 管。
  [ -f "$DOCKER_DIR/.env" ] && set -a && . "$DOCKER_DIR/.env" && set +a
  RELAY_HOST="${RELAY_HOST:-127.0.0.1}"
  RELAY_PORT="${RELAY_PORT:-8080}"
  CONTAINER="hls-relay"
  RELAY_DIR="$DOCKER_DIR/relay"
  NGINX_SITE="/etc/nginx/conf.d/relay.conf"
  TOKEN_DIR="$RELAY_DIR/tokens"
  WWW="$DOCKER_DIR/html"
  LOG="$DOCKER_DIR/logs/access.log"
  STREAMS_CONF="$RELAY_DIR/streams.conf"
else
  RELAY_DIR="/root/hls-relay"
  [ -f "$RELAY_DIR/relay.env" ] && . "$RELAY_DIR/relay.env"
  RELAY_HOST="${RELAY_HOST:-127.0.0.1}"
  RELAY_PORT="${RELAY_PORT:-8080}"
  NGINX_SITE="/etc/nginx/sites-available/relay"
  TOKEN_DIR="$RELAY_DIR/tokens"
  WWW="/var/www/html"
  LOG="/var/log/nginx/access.log"
  STREAMS_CONF="$RELAY_DIR/streams.conf"
fi
# --- 能力检测（OpenWrt 的 BusyBox 工具是精简版，有什么用什么，不分版本）---
HAS_GAWK=0; command -v gawk >/dev/null 2>&1 && HAS_GAWK=1
HAS_TOP=0; top -bn1 </dev/null >/dev/null 2>&1 && HAS_TOP=1
HAS_FREE=0; free -m 2>/dev/null | grep -q "^Mem:" && HAS_FREE=1
# 频道表：relay/streams.conf，一行一个源（id|名字|主列表URL），一般出两路：
# <id> 是 720p，<id>-fhd 是 1080p；ViuTV 的主列表地址含 jdshipin，源站只有
# 1080p，只出 <id>-fhd 这一路。菜单里所有频道列表、名字、上下游测试
# 都从这里读，不要再写死频道。
base_id() { case "$1" in *-fhd) echo "${1%-fhd}";; *) echo "$1";; esac; }
stream_ids() { awk -F'|' '!/^#/ && NF>=3 && $1!="" {if ($3 !~ /jdshipin/) print $1; print $1"-fhd"}' "$STREAMS_CONF" 2>/dev/null; }
stream_name() { awk -F'|' -v id="$(base_id "$1")" '$1==id {print $2; exit}' "$STREAMS_CONF" 2>/dev/null; }
stream_quality() { case "$1" in *-fhd) echo "1080p";; *) echo "720p";; esac; }
stream_label() { local n q; n=$(stream_name "$1"); q=$(stream_quality "$1"); [ -n "$n" ] && echo "$n ($q)" || echo "$1"; }
STREAMS="$(stream_ids | tr '\n' ' ')"


# 颜色
C_RESET="\033[0m"
C_RED="\033[31m"
C_GREEN="\033[32m"
C_YELLOW="\033[33m"
C_BLUE="\033[34m"
C_CYAN="\033[36m"
C_BOLD="\033[1m"

ok() { echo -e "${C_GREEN}[OK]${C_RESET} $*";}
fail() { echo -e "${C_RED}[FAIL]${C_RESET} $*";}
info() { echo -e "${C_CYAN}$*${C_RESET}";}
warn() { echo -e "${C_YELLOW}$*${C_RESET}";}

pause() { echo ""; read -rp "按回车返回菜单..." _;}

# ---------- 通用 ----------
ffmpeg_running() {
# $1 = 频道id, 返回 0 表示在跑
# 用输出路径做唯一标识：/<频道id>/index.m3u8（末尾的 / 保证短 id 不会匹配到长 id）。
case "$BACKEND" in
  docker) docker exec "$CONTAINER" pgrep -f "/$1/index.m3u8" >/dev/null 2>&1;;
  *) pgrep -f "/$1/index.m3u8" >/dev/null 2>&1;;
esac
}

# ---------- 后端原语 ----------
# docker 后端：服务在容器里，用 docker exec + supervisorctl；
# baremetal 后端：服务在宿主机上，用 systemctl。菜单其他地方只调这些，
# 不直接写 docker exec 或 systemctl。
svc_running() { # $1 = nginx | ondemand，返回 0 表示在跑
  case "$BACKEND" in
    docker) docker exec "$CONTAINER" supervisorctl status "$1" 2>/dev/null | grep -q RUNNING;;
    *) case "$1" in
      nginx) systemctl is-active nginx >/dev/null 2>&1;;
      ondemand) systemctl is-active hls-relay-ondemand.service >/dev/null 2>&1;;
    esac;;
  esac
}
svc_restart() { # $1 = nginx | ondemand
  case "$BACKEND" in
    docker) docker exec "$CONTAINER" supervisorctl restart "$1";;
    *) case "$1" in
      nginx) systemctl restart nginx;;
      ondemand) systemctl restart hls-relay-ondemand.service;;
    esac;;
  esac
}
svc_status_show() { # $1 = nginx | ondemand，打印一行状态
  case "$BACKEND" in
    docker) docker exec "$CONTAINER" supervisorctl status "$1" 2>/dev/null;;
    *) case "$1" in
      nginx) systemctl is-active nginx >/dev/null 2>&1 && ok "nginx 运行中" || fail "nginx 未运行";;
      ondemand) systemctl is-active hls-relay-ondemand.service >/dev/null 2>&1 && ok "按需守护运行中" || fail "按需守护未运行";;
    esac;;
  esac
}
proc_kill() { # $1 = 频道id，$2 = 信号（默认 TERM，传 9 为 KILL）
  local sig="${2:-TERM}"
  case "$BACKEND" in
    docker) docker exec "$CONTAINER" pkill "-$sig" -f "/$1/index.m3u8" 2>/dev/null;;
    *) pkill "-$sig" -f "/$1/index.m3u8" 2>/dev/null;;
  esac
}
run_channel_bg() { # $1 = 频道id，后台拉流
  case "$BACKEND" in
    docker) docker exec -d "$CONTAINER" sh -c "/root/hls-relay/run-channel.sh $1 >> /root/hls-relay/$1.log 2>&1";;
    *) nohup "$RELAY_DIR/run-channel.sh" "$1" >> "$RELAY_DIR/$1.log" 2>&1 &;;
  esac
}
relay_script() { # $1 = relay/ 下的脚本名，其余参数原样传
  local script="$1"; shift
  case "$BACKEND" in
    docker) docker exec "$CONTAINER" "/root/hls-relay/$script" "$@";;
    *) "$RELAY_DIR/$script" "$@";;
  esac
}
nginx_test() { # 检查 nginx 配置并打印出来
  case "$BACKEND" in
    docker) docker exec "$CONTAINER" nginx -t; echo ""; docker exec "$CONTAINER" cat "$NGINX_SITE";;
    *) nginx -t; echo ""; cat "$NGINX_SITE";;
  esac
}

channel_status() {
# $1 = 频道id, 输出 运行中/已停止
if ffmpeg_running "$1"; then echo -e "${C_GREEN}运行中${C_RESET}"; else echo -e "${C_RED}已停止${C_RESET}"; fi
}

main_token() { cat "$TOKEN_DIR/main.txt" 2>/dev/null | tr -d ' \n\r';}

# ---------- 1. 状态总览 ----------
show_status() {
clear
echo -e "${C_BOLD}====== 状态总览 ======${C_RESET}"
echo ""
echo "--- 服务 ---"
printf "nginx: "; svc_running nginx && ok "运行中" || fail "未运行"
printf "按需守护: "; svc_running ondemand && ok "运行中" || fail "未运行"
echo ""
echo "--- 频道 (ffmpeg) ---"
for ch in $STREAMS; do
printf "%s: " "$(stream_label "$ch")"
channel_status "$ch"
if ffmpeg_running "$ch"; then
ls -lh "$WWW/$ch/index.m3u8" 2>/dev/null | awk '{print " 播放列表: "$9" ("$5", "$6" "$7" "$8")"}'
fi
done
echo ""
echo "--- 系统 ---"
uptime
if [ "$HAS_FREE" = 1 ]; then free -m | head -2; else awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if(t) printf "内存: %d/%dMB (可用 %dMB)\n", (t-a)/1024, t/1024, a/1024}' /proc/meminfo 2>/dev/null || echo "内存: 未知"; fi
df -h / | tail -1
echo ""
echo "--- Token 用户数 ---"
ls "$TOKEN_DIR"/*.txt 2>/dev/null | wc -l | awk '{print "用户数: "$1}'
ls "$TOKEN_DIR" 2>/dev/null | sed 's/.txt//'
echo ""
echo "--- 最近按需日志 ---"
tail -5 "$RELAY_DIR/ondemand.log" 2>/dev/null || echo "(无日志)"
pause
}

# ---------- 2. 实时监控 ----------
show_bandwidth() {
  clear
  echo -e "${C_BOLD}====== 实时带宽 ======${C_RESET}"
  echo "同一行刷新，不刷屏；按 Ctrl+C 返回菜单，不会退出整个程序"
  echo ""
  IFACE="$(ip route 2>/dev/null | awk '/default/{print $5; exit}')"
  [ -z "$IFACE" ] && IFACE="eth0"
  [ -f /proc/net/dev ] || { fail "找不到 /proc/net/dev"; pause; return; }
  grep -q "$IFACE" /proc/net/dev || IFACE=$(awk -F: '/:/ && $1 !~ /lo/ {print $1}' /proc/net/dev | head -1 | tr -d ' ')
  echo "网卡: $IFACE"
  echo ""
  printf "%-10s %-14s %-14s %-12s\n" "时间" "接收" "发送" "合计"
  # Ctrl+C 只跳出本函数，回到菜单，不退出整个菜单程序
  trap 'echo ""; echo "已停止，返回菜单..."; trap - INT; return 0' INT
  while true; do
    read -r rx1 tx1 < <(awk -v i="$IFACE" '$1 ~ i":" {print $2, $10}' /proc/net/dev)
    sleep 1
    read -r rx2 tx2 < <(awk -v i="$IFACE" '$1 ~ i":" {print $2, $10}' /proc/net/dev)
    rx_bps=$((rx2 - rx1)); tx_bps=$((tx2 - tx1))
    rx_mbps=$(awk -v b="$rx_bps" 'BEGIN{printf "%.2f", b*8/1000000}')
    tx_mbps=$(awk -v b="$tx_bps" 'BEGIN{printf "%.2f", b*8/1000000}')
    tot_mbps=$(awk -v a="$rx_mbps" -v b="$tx_mbps" 'BEGIN{printf "%.2f", a+b}')
    printf "\r%-10s %-14s %-14s %-12s" "$(date +%H:%M:%S)" "${rx_mbps} Mbps" "${tx_mbps} Mbps" "${tot_mbps} Mbps"
  done
  trap - INT
  echo ""
  pause
}

show_bitrate() {
clear
echo -e "${C_BOLD}====== 各频道码流 ======${C_RESET}"
echo "码流 = 最新.ts 分片大小 / 4秒，含视频+音频"
echo ""
printf "%-14s %-12s %-14s %-14s %-20s\n" "频道" "状态" "最新分片" "码流" "播放列表"
for ch in $STREAMS; do
if ffmpeg_running "$ch"; then st="运行中"; else st="已停止"; fi
seg=""
if ffmpeg_running "$ch"; then seg=$(ls -t "$WWW/$ch"/seg_*.ts 2>/dev/null | head -1); fi
if [ -n "$seg" ]; then
sz=$(stat -c%s "$seg" 2>/dev/null)
br=$(awk -v s="$sz" 'BEGIN{printf "%.2f Mbps", s*8/4/1000000}')
segname=$(basename "$seg")
else
br="-"; segname="-"
fi
plist="无"
if ffmpeg_running "$ch"; then [ -f "$WWW/$ch/index.m3u8" ] && plist=$(head -1 "$WWW/$ch/index.m3u8" 2>/dev/null); fi
printf "%-14s %-12s %-14s %-14s %-20s\n" "$(stream_label "$ch")" "$st" "$segname" "$br" "$plist"
done
echo ""
echo "参考：码流看源站给多少，一般 720p 约 1 Mbps/路、1080p 约 2-4 Mbps/路；没人看时按需停台，不耗流量。"

pause
}

show_viewers() {
clear
echo -e "${C_BOLD}====== 当前在线观众 ======${C_RESET}"
echo ""
LOG="$LOG"
[ -f "$LOG" ] || { fail "找不到 $LOG（服务还没跑起来，或日志没挂出来）"; pause; return; }
if [ "$HAS_GAWK" = 1 ]; then
  # 装了 gawk：按 5 分钟、200/206 回码、“频道 + 去重 IP”准确算。
  echo "（gawk 已装：按近 5 分钟算）"
  gawk -v now=$(date +%s) '
    match($0, /\[([0-9]{2})\/([A-Za-z]{3})\/([0-9]{4}):([0-9]{2}):([0-9]{2}):([0-9]{2}) [^\]]*\]/, m) {
      mon = (index("JanFebMarAprMayJunJulAugSepOctNovDec", m[2]) + 2) / 3
      t = mktime(m[3] " " mon " " m[1] " " m[4] " " m[5] " " m[6])
      if (now - t > 300 || now - t < 0) next
      if ($9 != 200 && $9 != 206) next
      n = split($7, p, "/")
    if (n >= 3) {
      key = p[3] " " $1
      if (!seen[key]++) cnt[p[3]]++
    }
    }
    END {
      n = 0
      for (ch in cnt) { printf "%s: %d 位观众\n", ch, cnt[ch]; n += cnt[ch] }
      if (n == 0) print "近 5 分钟无人观看"
    }
  ' "$LOG"
else
  # 没装 gawk：BusyBox awk 没有 mktime，也没有 match(,,数组)，
  # VPS 版那段直接搬过来会报错。改成只看最近 200 条 200/206 请求，
  # 按“频道 + 去重 IP”数，不按时间过滤；想准确算就先装 gawk：
  #   opkg install gawk
  echo "（没装 gawk：按最近 200 条请求算，不按时间过滤；要准确算请 opkg install gawk）"
  tail -200 "$LOG" | grep -E '" 20[06] ' | awk '{split($7,a,"/"); print $1, a[3]}' | sort -u | awk '{print $2}' | sort | uniq -c | awk '{printf "%s: %d 位观众\n", $2, $1}'
fi
echo ""
echo "--- 详细 (最近 20 条 200 请求) ---"
grep -E '" 200 ' "$LOG" | tail -20 | awk '{print $1, $7, $9, $12}' | sed 's/"//g'
pause
}

show_access_log() {
clear
echo -e "${C_BOLD}====== nginx 访问日志 (最近 30 条) ======${C_RESET}"
tail -30 "$LOG" 2>/dev/null || fail "无日志"
pause
}


# 等某个频道 ffmpeg 真正退出（pkill 发 SIGTERM 后 ffmpeg 会优雅收尾，
# 可能 1-4 秒后才写完最后的分片；不等它走完就删文件，文件会被它重建）。
# 最多等 10 秒，超时则 SIGKILL。
wait_channel_stopped() {
  local ch="$1" i=0
  for i in 1 2 3 4 5 6 7 8 9 10; do
    ffmpeg_running "$ch" || return 0
    sleep 1
  done
  proc_kill "$ch" 9
  sleep 1
  ffmpeg_running "$ch" || return 0
  return 1
}

# ---------- 3. 频道管理 ----------
choose_channel() {
  # 输出选择的频道 id，或空
  # 注意: 菜单要打到 stderr (>&2)，不然会被 $(choose_channel) 吞掉，用户看不到
  local ids=($STREAMS) i=0 ch
  echo "" >&2
  echo "选频道：" >&2
  for ch in "${ids[@]}"; do
    i=$((i+1))
    if ffmpeg_running "$ch"; then st="运行中"; else st="已停止"; fi
    echo "  $i) $(stream_label "$ch") ($st)" >&2
  done
  echo "  0) 返回" >&2
  read -rp "请输入 [0-$i]: " c
  case "$c" in
    ''|*[!0-9]*) echo "";;
    *) [ "$c" -ge 1 ] && [ "$c" -le "$i" ] && echo "${ids[$((c-1))]}" || echo "";;
  esac
}

start_channel() {
ch=$(choose_channel); [ -z "$ch" ] && return
if ffmpeg_running "$ch"; then warn "$(stream_label "$ch")" 已在运行"; pause; return; fi
info "启动 $(stream_label "$ch")..."
run_channel_bg "$ch"
sleep 3
ffmpeg_running "$ch" && ok "$(stream_label "$ch") 已启动" || fail "启动失败，看日志: tail -20 $RELAY_DIR/$ch.log"
pause
}

stop_channel() {
ch=$(choose_channel); [ -z "$ch" ] && return
if ! ffmpeg_running "$ch"; then warn "$(stream_label "$ch")" 本来就停着"; pause; return; fi
info "停止 $(stream_label "$ch")..."
proc_kill "$ch"
wait_channel_stopped "$ch"
rm -f "$WWW/$ch/index.m3u8" "$WWW/$ch"/seg_*.ts
ffmpeg_running "$ch" && fail "还停不掉" || ok "$(stream_label "$ch") 已停止，播放列表已清除"
pause
}

restart_channel() {
ch=$(choose_channel); [ -z "$ch" ] && return
info "重启 $(stream_label "$ch")..."
proc_kill "$ch"
wait_channel_stopped "$ch"
rm -f "$WWW/$ch/index.m3u8" "$WWW/$ch"/seg_*.ts
run_channel_bg "$ch"
sleep 5
ffmpeg_running "$ch" && ok "$(stream_label "$ch") 已重启" || fail "重启失败"
pause
}

test_upstream() {
clear
echo -e "${C_BOLD}====== 测试上游源站 ======${C_RESET}"
echo "逐个测 streams.conf 里每个源的主列表，再按主列表地址的模板拼出各档地址，都该回 200。"
echo ""
while IFS='|' read -r id name master; do
  case "$id" in ''|'#'*) continue;; esac
  # 主列表要跟跳转（ViuTV 的 jdshipin 入口回 301 跳到真主列表，不加 -L 会误报不通）。
  code_m=$(curl -sL -o /dev/null -w "%{http_code}" --max-time 8 "$master")
  printf "%s: 主列表 %s " "$(stream_name "$id")" "$code_m"
  [ "$code_m" = "200" ] && ok "主列表通" || fail "主列表不通"
  base="${master%/*}"
  # 和 run-channel.sh 同一套模板，只认主列表地址的文本，不解析内容。
  case "$master" in
    *jdshipin.com*)
      echo "  只有 1080p 一档（不转码），主列表即输入，不另测分流"
      ;;
    *akamaized.net*master.m3u8)
      code_720=$(curl -s -o /dev/null -w "%{http_code}" --max-time 8 "$base/stream04/streamPlaylist.m3u8")
      code_1080=$(curl -s -o /dev/null -w "%{http_code}" --max-time 8 "$base/stream05/streamPlaylist.m3u8")
      printf "  720p: %s " "$code_720"
      [ "$code_720" = "200" ] && ok "上游通" || fail "上游不通"
      printf "  1080p: %s " "$code_1080"
      [ "$code_1080" = "200" ] && ok "上游通" || fail "上游不通"
      ;;
    *amagi.tv*playlist.m3u8)
      code_720=$(curl -s -o /dev/null -w "%{http_code}" --max-time 8 "$base/playlist720p.m3u8")
      code_1080=$(curl -s -o /dev/null -w "%{http_code}" --max-time 8 "$base/playlist1080p.m3u8")
      printf "  720p: %s " "$code_720"
      [ "$code_720" = "200" ] && ok "上游通" || fail "上游不通"
      printf "  1080p: %s " "$code_1080"
      [ "$code_1080" = "200" ] && ok "上游通" || fail "上游不通"
      ;;
    *index-fhd.m3u8)
      case "$id" in
        ch76|ch78) s=5 ;;
        ch77) s=4 ;;
        *) fail "  不知道 $id 的后缀"; continue ;;
      esac
      code_sd=$(curl -s -o /dev/null -w "%{http_code}" --max-time 8 "$base/index-fhd-$s-v-sd.m3u8")
      code_fhd=$(curl -s -o /dev/null -w "%{http_code}" --max-time 8 "$base/index-fhd-$s-v-fhd.m3u8")
      code_a=$(curl -s -o /dev/null -w "%{http_code}" --max-time 8 "$base/index-fhd-$s-a1.m3u8")
      printf "  720p: 视频 %s 音频 %s " "$code_sd" "$code_a"
      { [ "$code_sd" = "200" ] && [ "$code_a" = "200" ]; } && ok "上游通" || fail "上游不通"
      printf "  1080p: 视频 %s 音频 %s " "$code_fhd" "$code_a"
      { [ "$code_fhd" = "200" ] && [ "$code_a" = "200" ]; } && ok "上游通" || fail "上游不通"
      ;;
    *) fail "  不支持的主列表地址" ;;
  esac
done < "$STREAMS_CONF"
echo ""
echo "本机出口 IP: $(curl -s --max-time 5 https://ifconfig.me 2>/dev/null || echo 未知)"
pause
}

test_downstream() {
clear
echo -e "${C_BOLD}====== 测试下游播放链接 (带 main token, 端口 $RELAY_PORT) ======${C_RESET}"
echo "注意: 没人看的频道第一次会回 404，按需守护会在 10 秒内拉起，"
echo " 等 10 秒再测一次就会回 200。"
echo ""
T=$(main_token)
[ -z "$T" ] && { fail "找不到 main token"; pause; return;}
for ch in $STREAMS; do
code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://127.0.0.1:$RELAY_PORT/$T/$ch/index.m3u8")
printf "%s: %s " "$(stream_label "$ch")" "$code"
case "$code" in
200) ok "能播";;
404) warn "未启动 (按需会拉起)";;
*) fail "异常";;
esac
done
pause
}

show_channel_log() {
ch=$(choose_channel); [ -z "$ch" ] && return
clear
echo -e "${C_BOLD}====== $(stream_label "$ch") ffmpeg 日志 (最近 30 行) ======${C_RESET}"
tail -30 "$RELAY_DIR/$ch.log" 2>/dev/null || fail "无日志"
pause
}

# ---------- 4. Token 管理 ----------
list_tokens_menu() {
clear
echo -e "${C_BOLD}====== 所有用户和链接 ======${C_RESET}"
relay_script list-tokens.sh 2>/dev/null || fail "list-tokens.sh 不存在"
pause
}

add_token_menu() {
clear
echo -e "${C_BOLD}====== 新增用户 ======${C_RESET}"
echo "名字用英文或拼音，不要带空格，例如: 手机、朋友A、客厅"
echo ""
read -rp "请输入新用户名: " name
[ -z "$name" ] && { warn "名字不能为空"; pause; return;}
relay_script add-token.sh "$name"
pause
}

remove_token_menu() {
clear
echo -e "${C_BOLD}====== 删除用户 (立刻失效) ======${C_RESET}"
echo "现有用户:"
ls "$TOKEN_DIR" 2>/dev/null | sed 's/.txt//'
echo ""
read -rp "请输入要删除的用户名 (删 main 会断你自己，慎用): " name
[ -z "$name" ] && return
if [ "$name" = "main" ];  then
read -rp "你确定要删 main 吗? 这会断你自己的链接 (y/N): " yn
[ "$yn" != "y" ] && [ "$yn" != "Y" ] && return
fi
relay_script remove-token.sh "$name"
pause
}

rotate_main_menu() {
clear
echo -e "${C_BOLD}====== 轮换主 token ======${C_RESET}"
echo "只换 main，你自己的旧链接立刻失效，其他用户的 token 不受影响。"
echo ""
read -rp "确定要换吗? (y/N): " yn
[ "$yn" != "y" ] && [ "$yn" != "Y" ] && return
relay_script rotate-token.sh
echo ""
warn "记得把新链接更新到 TiviMate / VLC 里"
pause
}

show_user_links() {
clear
echo -e "${C_BOLD}====== 查看某用户链接 ======${C_RESET}"
ls "$TOKEN_DIR" 2>/dev/null | sed 's/.txt//'
echo ""
read -rp "请输入用户名: " name
[ -z "$name" ] && return
T=$(cat "$TOKEN_DIR/$name.txt" 2>/dev/null | tr -d ' \n\r')
[ -z "$T" ] && { fail "没有这个用户"; pause; return;}
echo ""
echo "=== $name ==="
for ch in $STREAMS; do
  echo "$(stream_label "$ch"): http://$RELAY_HOST:$RELAY_PORT/$T/$ch/index.m3u8"
done
pause
}

gen_m3u_menu() {
clear
echo -e "${C_BOLD}====== 生成 m3u 频道清单 ======${C_RESET}"
echo "生成某用户的 .m3u 频道清单：屏幕上直接打印出来（鼠标复制到本地），"
echo "同时存一份到 $RELAY_DIR/channels-<用户名>.m3u，拷到手机/电脑导入 TiviMate 就能看。"
echo ""
ls "$TOKEN_DIR" 2>/dev/null | sed 's/.txt//'
echo ""
read -rp "请输入用户名 [回车默认 main]: " name
[ -z "$name" ] && name="main"
[ -f "$TOKEN_DIR/$name.txt" ] || { fail "没有这个用户"; pause; return; }
echo ""
# 菜单启动时已定好 RELAY_HOST / RELAY_PORT，显式传给 gen-m3u.sh，
# 生成的链接和菜单里印的链接是同一套（Docker 版容器里没有这两个变量，
# 不传就回落成 127.0.0.1:8080）。
# gen-m3u.sh 直接 exec 要 +x；经 Contents API 推上 GitHub 的新文件是 644，
# 全新 clone 会 permission denied，改走 sh 调用，不依赖文件权限位。
if [ "$BACKEND" = docker ]; then
  docker exec -e RELAY_HOST="$RELAY_HOST" -e RELAY_PORT="$RELAY_PORT" "$CONTAINER" sh /root/hls-relay/gen-m3u.sh "$name" | tee "$RELAY_DIR/channels-$name.m3u"
else
  RELAY_HOST="$RELAY_HOST" RELAY_PORT="$RELAY_PORT" sh "$RELAY_DIR/gen-m3u.sh" "$name" | tee "$RELAY_DIR/channels-$name.m3u"
fi
echo ""
ok "已保存到 $RELAY_DIR/channels-$name.m3u（导入播放器用这份文件）"
pause
}

# ---------- 5. 服务管理 ----------
restart_nginx_menu() {
clear; info "重启 nginx..."; svc_restart nginx; sleep 1
svc_status_show nginx
if [ "$BACKEND" = baremetal ]; then ss -tlnp 2>/dev/null | grep nginx; fi
pause
}

restart_ondemand_menu() {
clear; info "重启按需守护..."; svc_restart ondemand; sleep 2
svc_status_show ondemand
tail -3 "$RELAY_DIR/ondemand.log"
pause
}

# v1.7：改端口（裸机 + Docker）。
# 裸机：改 relay.env → 重建 nginx 站点 → 重启 nginx。
# Docker：改 docker/.env → docker compose up -d 重建容器（容器里恒为 8080）。
# 带占用检查：目标端口已被别的服务在听就拒绝，免得把直播那套 8080 顶掉。
change_port_menu() {
clear
echo -e "${C_BOLD}====== 改端口 ======${C_RESET}"
echo "当前端口: $RELAY_PORT"
if [ "$BACKEND" = baremetal ]; then
  echo "注意：重启 nginx 会短暂影响同机其他站点（hk3 上直播 8080 也会断一下）。"
else
  echo "注意：compose 会重建容器，Docker 这 6 路会断几秒。"
fi
echo ""
read -rp "新端口 [回车取消]: " np
[ -z "$np" ] && return
case "$np" in ''|*[!0-9]*) fail "端口只能是数字"; pause; return;; esac
if [ "$np" -lt 1 ] || [ "$np" -gt 65535 ]; then fail "端口范围 1-65535"; pause; return; fi
if [ "$np" = "$RELAY_PORT" ]; then warn "已经是 $np，不用改"; pause; return; fi
if command -v ss >/dev/null 2>&1 && ss -tln 2>/dev/null | grep -Eq ":${np}[[:space:]]"; then
  fail "端口 $np 已被占用（可能有别的服务在听），先停掉那个服务再改"
  pause; return
fi
if [ "$BACKEND" = baremetal ]; then
  cp "$RELAY_DIR/relay.env" "$RELAY_DIR/relay.env.bak" 2>/dev/null || true
  if [ -f "$RELAY_DIR/relay.env" ] && grep -q '^RELAY_PORT=' "$RELAY_DIR/relay.env"; then
    sed -i "s/^RELAY_PORT=.*/RELAY_PORT=$np/" "$RELAY_DIR/relay.env"
  else
    echo "RELAY_PORT=$np" >> "$RELAY_DIR/relay.env"
  fi
  info "已写 relay.env，正在重建 nginx 站点..."
  "$RELAY_DIR/rebuild-nginx.sh" || { fail "重建 nginx 配置失败，relay.env 已备份在 relay.env.bak"; pause; return; }
  svc_restart nginx; sleep 1
  svc_running nginx || { fail "nginx 没起来，看配置: nginx -t"; pause; return; }
else
  cp "$DOCKER_DIR/.env" "$DOCKER_DIR/.env.bak" 2>/dev/null || true
  if [ -f "$DOCKER_DIR/.env" ] && grep -q '^RELAY_PORT=' "$DOCKER_DIR/.env"; then
    sed -i "s/^RELAY_PORT=.*/RELAY_PORT=$np/" "$DOCKER_DIR/.env"
  else
    echo "RELAY_PORT=$np" >> "$DOCKER_DIR/.env"
  fi
  info "已写 .env，正在重建容器..."
  # 注意：菜单启动时 source 了 .env，RELAY_PORT 已 export 进本进程（旧值），
  # compose 优先用环境变量、会盖掉 .env 里的新值，导致 up -d 不重建、端口
  # 还停在旧口（2026-12-03 实测：.env 已是 81，容器仍绑 80）。所以这里
  # 显式把新端口传给 compose，强制按新值重建。
  if docker compose version >/dev/null 2>&1; then
    (cd "$DOCKER_DIR" && RELAY_PORT="$np" docker compose up -d) || { fail "compose 重建失败，.env 已备份在 .env.bak"; pause; return; }
  elif command -v docker-compose >/dev/null 2>&1; then
    (cd "$DOCKER_DIR" && RELAY_PORT="$np" docker-compose up -d) || { fail "compose 重建失败，.env 已备份在 .env.bak"; pause; return; }
  else
    fail "找不到 docker compose（也没 docker-compose），手动跑 docker compose up -d"; pause; return
  fi
  sleep 3
  [ -n "$(docker ps -q -f "name=^/${CONTAINER}$" 2>/dev/null)" ] || { fail "容器没起来，手动看 docker ps"; pause; return; }
fi
RELAY_PORT="$np"
T=$(main_token)
first=$(echo $STREAMS | awk '{print $1}')
code=""
[ -n "$T" ] && [ -n "$first" ] && code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://127.0.0.1:$np/$T/$first/index.m3u8")
# 刚重建完频道可能还没拉起（404 会触发按需守护；000 是容器还没开始
# 接受连接），等一轮再测一次。
if [ "$code" = "404" ] || [ "$code" = "000" ]; then sleep 6; code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://127.0.0.1:$np/$T/$first/index.m3u8"); fi
echo ""
case "$code" in
  200) ok "端口已改成 $np，$first 能播（200）";;
  404) warn "端口已改成 $np，$first 未启动（404，按需守护会在有人点时拉起）";;
  *) warn "端口已改成 $np，但 $first 测到 $code，手动测一下链接";;
esac
echo ""
echo "新链接（main 用户）："
for ch in $STREAMS; do
  echo "$(stream_label "$ch"): http://$RELAY_HOST:$np/$T/$ch/index.m3u8"
done
pause
}

# v1.12：改停台等待时间（裸机 + Docker）。
# 裸机：改 relay.env → systemctl restart ondemand（EnvironmentFile 在启动时读）。
# Docker：改 docker/.env → docker compose up -d 重建容器（容器环境变量只在创建时定，
# supervisorctl restart 拿不到新值；且菜单进程已 export 旧 IDLE_TIMEOUT，会盖掉 .env，
# 所以像改端口一样显式传新值）。
change_idle_timeout_menu() {
clear
echo -e "${C_BOLD}====== 改停台等待时间 ======${C_RESET}"
cur=""
if [ "$BACKEND" = baremetal ]; then
  [ -f "$RELAY_DIR/relay.env" ] && cur=$(grep '^IDLE_TIMEOUT=' "$RELAY_DIR/relay.env" 2>/dev/null | cut -d= -f2)
else
  [ -f "$DOCKER_DIR/.env" ] && cur=$(grep '^IDLE_TIMEOUT=' "$DOCKER_DIR/.env" 2>/dev/null | cut -d= -f2)
fi
[ -z "$cur" ] && cur=120
echo "当前：没人看 $cur 秒就停台（切到等待片）"
echo "太短会频繁停台、反复拉起；太长会多耗流量。建议 60-600 秒。"
echo ""
read -rp "新等待时间（秒）[回车取消]: " nt
[ -z "$nt" ] && return
case "$nt" in ''|*[!0-9]*) fail "只能是数字"; pause; return;; esac
if [ "$nt" -lt 30 ] || [ "$nt" -gt 3600 ]; then fail "范围 30-3600 秒"; pause; return; fi
if [ "$nt" = "$cur" ]; then warn "已经是 $nt 秒，不用改"; pause; return; fi
if [ "$BACKEND" = baremetal ]; then
  cp "$RELAY_DIR/relay.env" "$RELAY_DIR/relay.env.bak" 2>/dev/null || true
  if [ -f "$RELAY_DIR/relay.env" ] && grep -q '^IDLE_TIMEOUT=' "$RELAY_DIR/relay.env"; then
    sed -i "s/^IDLE_TIMEOUT=.*/IDLE_TIMEOUT=$nt/" "$RELAY_DIR/relay.env"
  else
    echo "IDLE_TIMEOUT=$nt" >> "$RELAY_DIR/relay.env"
  fi
  info "已写 relay.env，正在重启按需守护..."
  svc_restart ondemand; sleep 2
  svc_running ondemand || { fail "按需守护没起来，看日志: tail /root/hls-relay/ondemand.log"; pause; return; }
  if grep -q "idle_timeout=${nt}s" "$RELAY_DIR/ondemand.log" 2>/dev/null; then
    ok "停台等待时间已改成 $nt 秒（日志已确认），下次没人看满 $nt 秒就停台"
  else
    warn "已改成 $nt 秒，但日志里还没看到新值，手动看一下: tail /root/hls-relay/ondemand.log"
  fi
  echo "注意：只重启了按需守护，正在播的频道不受影响；已经停了的频道下次有人点照常拉起。"
else
  cp "$DOCKER_DIR/.env" "$DOCKER_DIR/.env.bak" 2>/dev/null || true
  if [ -f "$DOCKER_DIR/.env" ] && grep -q '^IDLE_TIMEOUT=' "$DOCKER_DIR/.env"; then
    sed -i "s/^IDLE_TIMEOUT=.*/IDLE_TIMEOUT=$nt/" "$DOCKER_DIR/.env"
  else
    echo "IDLE_TIMEOUT=$nt" >> "$DOCKER_DIR/.env"
  fi
  info "已写 .env，正在重建容器（正在看的频道会断几秒，刷新即可）..."
  if docker compose version >/dev/null 2>&1; then
    (cd "$DOCKER_DIR" && IDLE_TIMEOUT="$nt" docker compose up -d) || { fail "compose 重建失败，.env 已备份在 .env.bak"; pause; return; }
  elif command -v docker-compose >/dev/null 2>&1; then
    (cd "$DOCKER_DIR" && IDLE_TIMEOUT="$nt" docker-compose up -d) || { fail "compose 重建失败，.env 已备份在 .env.bak"; pause; return; }
  else
    fail "找不到 docker compose（也没 docker-compose），手动跑 docker compose up -d"; pause; return
  fi
  sleep 3
  [ -n "$(docker ps -q -f "name=^/${CONTAINER}$" 2>/dev/null)" ] || { fail "容器没起来，手动看 docker ps"; pause; return; }
  sleep 2
  if docker logs "$CONTAINER" 2>&1 | grep -q "idle_timeout=${nt}s"; then
    ok "停台等待时间已改成 $nt 秒（日志已确认），下次没人看满 $nt 秒就停台"
  else
    warn "已改成 $nt 秒，但日志里还没看到新值，手动看一下: docker logs $CONTAINER | grep idle_timeout"
  fi
  echo "注意：重建容器会断开正在看的频道几秒，刷新即可；已经停了的频道下次有人点照常拉起。"
fi
pause
}

restart_all_ffmpeg() {
clear; info "重启全部 ffmpeg..."
# 一律走后端原语：docker 里用 docker exec，裸机上直接 pkill/nohup，
# 别在宿主机上直接 pkill 容器进程（会透过 /proc 误伤）。
for ch in $STREAMS; do proc_kill "$ch"; done
for ch in $STREAMS; do wait_channel_stopped "$ch"; done
for ch in $STREAMS; do
rm -f "$WWW/$ch/index.m3u8" "$WWW/$ch"/seg_*.ts
run_channel_bg "$ch"
done
sleep 5
n=0; for ch in $STREAMS; do ffmpeg_running "$ch" && n=$((n+1)); done
echo "运行中的 ffmpeg: $n (应为 $(echo $STREAMS | wc -w))"
}

stop_all_ffmpeg() {
clear; info "停止全部 ffmpeg (按需守护会在有人点时再拉起)..."
for ch in $STREAMS; do proc_kill "$ch"; done
for ch in $STREAMS; do wait_channel_stopped "$ch"; done
for ch in $STREAMS; do rm -f "$WWW/$ch/index.m3u8" "$WWW/$ch"/seg_*.ts; done
ok "已全部停止"
pause
}

check_nginx_config() {
clear; nginx_test
pause
}

clean_logs() {
clear
echo "清理: 各频道.ts 分片已由 ffmpeg 自动删旧，只清日志"
echo "当前日志大小:"
du -h "$RELAY_DIR"/*.log 2>/dev/null
echo ""
read -rp "要把各频道日志和 ondemand.log 清空吗? (y/N): " yn
if [ "$yn" = "y" ] || [ "$yn" = "Y" ]; then
# ffmpeg 拿着旧文件句柄不放，直接截断会变成空洞文件（下次写接着旧偏移量走）。
# 所以先记下在跑的频道，截断后再重启它们重开新日志；ondemand.log 是按需打开的，不用重启。
running=""
for ch in $STREAMS; do ffmpeg_running "$ch" && running="$running $ch"; done
for ch in $STREAMS; do : > "$RELAY_DIR/$ch.log"; done; : > "$RELAY_DIR/ondemand.log"
for ch in $running; do
  proc_kill "$ch"
  wait_channel_stopped "$ch"
  run_channel_bg "$ch"
done
sleep 2
ok "已清空（在跑的频道已重启重开日志）"
fi
pause
}

# ---------- 主菜单 (二级菜单，一屏内) ----------
# 主菜单只放 4 个大类 + 退出，配一行状态摘要，一屏能看完
# 每个大类进子菜单，子菜单也一屏内，0 返回主菜单

menu_header() {
  # $1 = 标题
  clear
  echo -e "${C_BOLD}${C_CYAN}┌──────────────────────────────────────┐${C_RESET}"
  printf "${C_BOLD}${C_CYAN}│ %-36s │${C_RESET}\n" "$1"
  echo -e "${C_BOLD}${C_CYAN}└──────────────────────────────────────┘${C_RESET}"
  echo ""
}


submenu_status() {
  while true; do
    menu_header "状态与监控"
    echo "  1) 状态总览"
    echo "  2) 实时带宽"
    echo "  3) 各频道码流"
    echo "  4) 当前在线观众"
    echo "  5) nginx 访问日志"
    echo ""
    echo "  0) 返回主菜单"
    echo ""
    read -rp "请选择 [0-5]: " o || return
    case "$o" in
      1) show_status;;
      2) show_bandwidth;;
      3) show_bitrate;;
      4) show_viewers;;
      5) show_access_log;;
      0) return;;
      *) warn "没有这个选项"; sleep 1;;
    esac
  done
}

submenu_channel() {
  while true; do
    menu_header "频道管理"
    echo "  1) 启动单个频道"
    echo "  2) 停止单个频道"
    echo "  3) 重启单个频道"
    echo "  4) 测试上游源站"
    echo "  5) 测试下游播放链接"
    echo "  6) 查看频道日志"
    echo ""
    echo "  0) 返回主菜单"
    echo ""
    read -rp "请选择 [0-6]: " o || return
    case "$o" in
      1) start_channel;;
      2) stop_channel;;
      3) restart_channel;;
      4) test_upstream;;
      5) test_downstream;;
      6) show_channel_log;;
      0) return;;
      *) warn "没有这个选项"; sleep 1;;
    esac
  done
}

submenu_token() {
  while true; do
    menu_header "用户 / Token 管理"
    echo "  1) 列出所有用户和链接"
    echo "  2) 新增用户"
    echo "  3) 删除用户"
    echo "  4) 轮换主 token"
    echo "  5) 查看某用户链接"
    echo "  6) 生成 m3u 频道清单"
    echo ""
    echo "  0) 返回主菜单"
    echo ""
    read -rp "请选择 [0-6]: " o || return
    case "$o" in
      1) list_tokens_menu;;
      2) add_token_menu;;
      3) remove_token_menu;;
      4) rotate_main_menu;;
      5) show_user_links;;
      6) gen_m3u_menu;;
      0) return;;
      *) warn "没有这个选项"; sleep 1;;
    esac
  done
}

submenu_service() {
  while true; do
    menu_header "服务管理"
    echo "  1) 重启 nginx"
    echo "  2) 重启按需守护"
    echo "  3) 重启全部 ffmpeg"
    echo "  4) 停止全部 ffmpeg"
    echo "  5) 检查 nginx 配置"
    echo "  6) 清理日志"
    echo "  7) 改端口 (带占用检查)"
    echo "  8) 改停台等待时间"
    echo ""
    echo "  0) 返回主菜单"
    echo ""
    read -rp "请选择 [0-8]: " o || return
    case "$o" in
      1) restart_nginx_menu;;
      2) restart_ondemand_menu;;
      3) restart_all_ffmpeg;;
      4) stop_all_ffmpeg;;
      5) check_nginx_config;;
      6) clean_logs;;
      7) change_port_menu;;
      8) change_idle_timeout_menu;;
      0) return;;
      *) warn "没有这个选项"; sleep 1;;
    esac
  done
}

main_menu() {
  # 实时主菜单：每 2 秒自动刷新一次 (IP / CPU / 内存 / 带宽 + main 链接表)
  # 按 1-4 直接选，不用按回车；按 0 退出
  local IFACE="$(ip route 2>/dev/null | awk '/default/{print $5; exit}')"
  [ -z "$IFACE" ] && IFACE="eth0"
  local ip_addr="" rx_prev=0 tx_prev=0 rx_cur=0 tx_cur=0 rx_mbps="0.00" tx_mbps="0.00"
  ip_addr=$(ip -4 addr show "$IFACE" 2>/dev/null | awk '/inet /{print $2}' | cut -d/ -f1 | head -1)
  [ -z "$ip_addr" ] && ip_addr="$RELAY_HOST"
  read -r rx_prev tx_prev < <(awk -v i="$IFACE" '$1 ~ i":" {print $2, $10}' /proc/net/dev 2>/dev/null)
  [ -z "$rx_prev" ] && rx_prev=0; [ -z "$tx_prev" ] && tx_prev=0

  while true; do
    read -r rx_cur tx_cur < <(awk -v i="$IFACE" '$1 ~ i":" {print $2, $10}' /proc/net/dev 2>/dev/null)
    [ -z "$rx_cur" ] && rx_cur=$rx_prev; [ -z "$tx_cur" ] && tx_cur=$tx_prev
    rx_mbps=$(awk -v a="$rx_cur" -v b="$rx_prev" 'BEGIN{printf "%.2f", (a-b)*8/2/1000000}')
    tx_mbps=$(awk -v a="$tx_cur" -v b="$tx_prev" 'BEGIN{printf "%.2f", (a-b)*8/2/1000000}')
    rx_mbps=$(awk -v v="$rx_mbps" 'BEGIN{print (v<0?0:v)}')
    tx_mbps=$(awk -v v="$tx_mbps" 'BEGIN{print (v<0?0:v)}')
    rx_prev=$rx_cur; tx_prev=$tx_cur
    load1=$(awk '{print $1}' /proc/loadavg 2>/dev/null)
    if [ "$HAS_FREE" = 1 ]; then
      mem_info=$(free -m 2>/dev/null | awk '/^Mem:/{printf "%d/%dMB", $3, $2}')
    else
      mem_info=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if(t) printf "%d/%dMB", (t-a)/1024, t/1024}' /proc/meminfo 2>/dev/null)
    fi
    [ -z "$mem_info" ] && mem_info="-"
    if [ "$HAS_TOP" = 1 ]; then
      cpu_pct=$(top -bn1 2>/dev/null | grep -i "Cpu(s)" | awk '{print $2}' | cut -d% -f1)
      [ -z "$cpu_pct" ] && cpu_pct="-"
      cpu_line="  CPU: $cpu_pct% (load $load1)  ·  内存: $mem_info"
    else
      # BusyBox 的 top 没有 -bn1，CPU 百分比拿不到，只看负载。
      cpu_line="  负载: $load1  ·  内存: $mem_info"
    fi
    menu_header "HLS 中继管理  ·  :$RELAY_PORT"
    printf "  本机 IP: %s\n" "$ip_addr"
    printf "%s\n" "$cpu_line"
    printf "  带宽: ↓ %s Mbps  ↑ %s Mbps  (2秒刷新)\n" "$rx_mbps" "$tx_mbps"
    echo ""
    echo "  1) 状态与监控"
    echo "  2) 频道管理"
    echo "  3) 用户 / Token 管理"
    echo "  4) 服务管理"
    echo ""
    echo "  0) 退出 (按 0，不用回车)"
    echo ""
    echo -e "${C_BOLD}  主用户 main · $RELAY_PORT (完整链接)${C_RESET}"
    T=$(main_token)
    for ch in $STREAMS; do
      printf "  %s: http://%s:%s/%s/%s/index.m3u8\n" "$(stream_label "$ch")" "$ip_addr" "$RELAY_PORT" "$T" "$ch"
    done
    echo ""
    echo "  (2秒后自动刷新，按 1-4 选，0 退出)"
    opt=""
    if read -t 2 -n 1 -s opt 2>/dev/null; then
      echo ""
      case "$opt" in
        1) submenu_status;;
        2) submenu_channel;;
        3) submenu_token;;
        4) submenu_service;;
        0) echo "再见"; exit 0;;
        *) ;;
      esac
    else
      rc=$?
      # read 返回 >128 是 2 秒超时 -> 刷新；否则是 EOF/出错 -> 退出，避免空转刷屏
      if [ "$rc" -gt 128 ]; then continue; fi
      echo ""; echo "输入已关闭，退出"; exit 0
    fi
  done
}

# 启动前检查：缺了哪个就明说，别等进菜单才报错。
if [ "$BACKEND" = docker ]; then
  for _cmd in docker curl; do
    command -v "$_cmd" >/dev/null 2>&1 || echo "警告：没找到 $_cmd，先装好再跑（docker 来自 luci-app-dockerman 或 apt install docker.io）"
  done
  [ "$HAS_GAWK" = 0 ] && echo "提示：没装 gawk，观众统计只能按最近 200 条请求算；要准确算请装 gawk"
fi

main_menu
