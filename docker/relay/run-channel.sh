#!/bin/bash
# 拉流脚本：run-channel.sh <输出频道id>
# 一个源只填一条主列表，一般输出两档：<id> 是 720p，<id>-fhd 是 1080p。
# 例如 run-channel.sh ch76 拉 720p，run-channel.sh ch76-fhd 拉 1080p。
# 变体地址按主列表地址的样子分模板拼，不拉主列表、不解析：
#   hoy（主列表以 index-fhd.m3u8 结尾）：视频轨和音频轨分开拉
#     <主列表目录>/index-fhd-<后缀>-v-sd.m3u8   （720p 视频）
#     <主列表目录>/index-fhd-<后缀>-v-fhd.m3u8  （1080p 视频）
#     <主列表目录>/index-fhd-<后缀>-a1.m3u8     （音频，两档共用）
#     后缀是死的：ch76、ch78 用 5，ch77 用 4。
#   rthk（akamaized.net 的 master.m3u8）：音视频合在一个分流里
#     <主列表目录>/stream04/streamPlaylist.m3u8  （720p）
#     <主列表目录>/stream05/streamPlaylist.m3u8  （1080p）
#   petclub（amagi.tv 的 playlist.m3u8）：音视频合在一个分流里
#     <主列表目录>/playlist720p.m3u8    （720p）
#     <主列表目录>/playlist1080p.m3u8   （1080p）
#   viutv（jdshipin.com 入口）：主列表直接拉，只有 1080p，没有 720p
#     （不转码；run-channel.sh viutv 会直接报错退出）。
# 全部用 ffmpeg -c copy 不转码，输出 HLS 到 /var/www/html/<输出频道id>/index.m3u8。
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
BASE="${MASTER%/*}"
# 只看主列表地址的文本分模板，不拉主列表、不解析内容。
case "$MASTER" in
  *jdshipin.com*)  TEMPLATE=viutv ;;
  *akamaized.net*master.m3u8) TEMPLATE=rthk ;;
  *amagi.tv*playlist.m3u8)    TEMPLATE=petclub ;;
  *index-fhd.m3u8)            TEMPLATE=hoy ;;
  *) echo "不支持的主列表地址：$MASTER（只认 hoy 的 index-fhd.m3u8、港台的 master.m3u8、PetClub 的 playlist.m3u8、ViuTV 的 jdshipin 入口）"; exit 1 ;;
esac
if [ "$TEMPLATE" = viutv ] && [ "$QUALITY" = "720p" ]; then
  echo "ViuTV 只有 1080p，没有 720p（不转码）；只拉 viutv-fhd"
  exit 1
fi
if [ "$TEMPLATE" = hoy ]; then
  # 后缀直接写死。
  case "$SRC_ID" in
    ch76|ch78) SUFFIX=5 ;;
    ch77)      SUFFIX=4 ;;
    *) echo "不知道频道 $SRC_ID 的后缀"; exit 1 ;;
  esac
  if [ "$QUALITY" = "1080p" ]; then
    VIDEO="$BASE/index-fhd-$SUFFIX-v-fhd.m3u8"
  else
    VIDEO="$BASE/index-fhd-$SUFFIX-v-sd.m3u8"
  fi
  AUDIO="$BASE/index-fhd-$SUFFIX-a1.m3u8"
  echo "拉流 $OUT_ID ($QUALITY)：视频 $VIDEO"
  echo "拉流 $OUT_ID ($QUALITY)：音频 $AUDIO"
  WWW="${HLS_WWW:-/var/www/html}"
  mkdir -p "$WWW/$OUT_ID"
  exec ffmpeg -hide_banner -loglevel info \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$VIDEO" \
    -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 -i "$AUDIO" \
    -map 0:v:0 -map 1:a:0 -c copy -f hls -hls_time 4 -hls_list_size 6 \
    -hls_flags delete_segments+append_list \
    -hls_segment_filename "$WWW/$OUT_ID/seg_%03d.ts" "$WWW/$OUT_ID/index.m3u8"
fi
# rthk / petclub / viutv：一个输入，音视频都在里面。
INPUT_OPTS=""
case "$TEMPLATE" in
  rthk)
    if [ "$QUALITY" = "1080p" ]; then INPUT="$BASE/stream05/streamPlaylist.m3u8";
    else INPUT="$BASE/stream04/streamPlaylist.m3u8"; fi ;;
  petclub)
    if [ "$QUALITY" = "1080p" ]; then INPUT="$BASE/playlist1080p.m3u8";
    else INPUT="$BASE/playlist720p.m3u8"; fi ;;
  viutv)
    INPUT="$MASTER"  # 主列表直接拉，ffmpeg 自己跟 302、自己挑默认音频
    # ViuTV 的分片文件名是 .jpg（内藏 fMP4），容器里的 ffmpeg 8.1 会拒收：
    # 三个参数缺一不可（2026-12-03 hk3 容器里实测通过，主机 ffmpeg 6.1 不用加）。
    INPUT_OPTS="-extension_picky 0 -allowed_extensions ALL -allowed_segment_extensions ALL" ;;
esac
echo "拉流 $OUT_ID ($QUALITY)：$INPUT"
WWW="${HLS_WWW:-/var/www/html}"
mkdir -p "$WWW/$OUT_ID"
# shellcheck disable=SC2086  # INPUT_OPTS 是有意按空格拆成多个参数
exec ffmpeg -hide_banner -loglevel info \
  -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5 $INPUT_OPTS -i "$INPUT" \
  -map 0:v:0 -map 0:a:0 -c copy -f hls -hls_time 4 -hls_list_size 6 \
  -hls_flags delete_segments+append_list \
  -hls_segment_filename "$WWW/$OUT_ID/seg_%03d.ts" "$WWW/$OUT_ID/index.m3u8"
