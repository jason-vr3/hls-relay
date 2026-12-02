#!/bin/bash
# 通用拉流脚本：run-channel.sh <频道id>
# 从同目录的 streams.conf 里找该频道的视频源、音频源，用 ffmpeg -c copy
# 不转码，输出 HLS 到 /var/www/html/<频道id>/index.m3u8。
# 以前是每个频道一个 runXX.sh，现在一个脚本管全部频道，频道全在 streams.conf 里。
set -e
ID="$1"
[ -n "$ID" ] || { echo "用法: $0 <频道id>  例如: $0 ch1"; exit 1; }
DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$DIR/streams.conf"
LINE=$(grep -E "^${ID}\|" "$CONF" 2>/dev/null | grep -v '^#' | head -1)
[ -n "$LINE" ] || { echo "streams.conf 里没有频道 $ID"; exit 1; }
VIDEO=$(echo "$LINE" | cut -d'|' -f4)
AUDIO=$(echo "$LINE" | cut -d'|' -f5)
[ -n "$VIDEO" ] || { echo "频道 $ID 没有视频源 URL（streams.conf 第 4 列）"; exit 1; }
WWW="${HLS_WWW:-/var/www/html}"
mkdir -p "$WWW/$ID"
if [ -n "$AUDIO" ]; then
  exec ffmpeg -hide_banner -loglevel info \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$VIDEO" \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$AUDIO" \
    -map 0:v:0 -map 1:a:0 -c copy -f hls -hls_time 4 -hls_list_size 6 \
    -hls_flags delete_segments+append_list \
    -hls_segment_filename "$WWW/$ID/seg_%03d.ts" "$WWW/$ID/index.m3u8"
else
  exec ffmpeg -hide_banner -loglevel info \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$VIDEO" \
    -map 0:v:0 -c copy -f hls -hls_time 4 -hls_list_size 6 \
    -hls_flags delete_segments+append_list \
    -hls_segment_filename "$WWW/$ID/seg_%03d.ts" "$WWW/$ID/index.m3u8"
fi
