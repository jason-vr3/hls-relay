#!/bin/bash
# 拉流脚本：run-channel.sh <输出频道id>
# 一个源只填一条主列表，输出两档：<id> 是 720p，<id>-fhd 是 1080p。
# 例如 run-channel.sh ch76 拉 720p，run-channel.sh ch76-fhd 拉 1080p。
# 主列表里的各轨地址由 resolve.py 现场解析，不用在 streams.conf 里写死。
# 用 ffmpeg -c copy 不转码，输出 HLS 到 /var/www/html/<输出频道id>/index.m3u8。
set -e
OUT_ID="$1"
[ -n "$OUT_ID" ] || { echo "用法: $0 <输出频道id>  例如: $0 ch76 或 $0 ch76-fhd"; exit 1; }
DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$DIR/streams.conf"
# 输出 id 拆成源 id 和清晰度：ch76-fhd -> 源 ch76 + 1080p；ch76 -> 源 ch76 + 720p。
case "$OUT_ID" in
  *-fhd) SRC_ID="${OUT_ID%-fhd}"; QUALITY="1080p" ;;
  *)     SRC_ID="$OUT_ID";      QUALITY="720p" ;;
esac
LINE=$(grep -E "^${SRC_ID}\\|" "$CONF" 2>/dev/null | grep -v '^#' | head -1)
[ -n "$LINE" ] || { echo "streams.conf 里没有频道 $SRC_ID"; exit 1; }
MASTER=$(echo "$LINE" | cut -d'|' -f3)
[ -n "$MASTER" ] || { echo "频道 $SRC_ID 没有主列表 URL（streams.conf 第 3 列）"; exit 1; }
# 现场解析主列表，拿到该清晰度的视频轨和默认音频轨。
RESOLVED=$(python3 "$DIR/resolve.py" "$MASTER" "$QUALITY") || exit 1
VIDEO=$(echo "$RESOLVED" | sed -n '1p')
AUDIO=$(echo "$RESOLVED" | sed -n '2p')
[ -n "$VIDEO" ] || { echo "解析不到 $SRC_ID 的 $QUALITY 视频轨"; exit 1; }
echo "拉流 $OUT_ID ($QUALITY)：视频 $VIDEO"
[ -n "$AUDIO" ] && echo "拉流 $OUT_ID ($QUALITY)：音频 $AUDIO"
WWW="${HLS_WWW:-/var/www/html}"
mkdir -p "$WWW/$OUT_ID"
if [ -n "$AUDIO" ]; then
  exec ffmpeg -hide_banner -loglevel info \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$VIDEO" \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$AUDIO" \
    -map 0:v:0 -map 1:a:0 -c copy -f hls -hls_time 4 -hls_list_size 6 \
    -hls_flags delete_segments+append_list \
    -hls_segment_filename "$WWW/$OUT_ID/seg_%03d.ts" "$WWW/$OUT_ID/index.m3u8"
else
  exec ffmpeg -hide_banner -loglevel info \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$VIDEO" \
    -map 0:v:0 -c copy -f hls -hls_time 4 -hls_list_size 6 \
    -hls_flags delete_segments+append_list \
    -hls_segment_filename "$WWW/$OUT_ID/seg_%03d.ts" "$WWW/$OUT_ID/index.m3u8"
fi
