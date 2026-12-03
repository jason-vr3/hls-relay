#!/bin/bash
# 给 streams.conf 里的每个频道生成一个“正在加载”片：深蓝底 1280x720、4 秒、带静音音频。
# 有 DejaVu 字体时片上写频道名 + Loading...（原 2026-12-02 裸机版就是这个样式）；
# 没字体时（例如 Alpine 容器）回落到纯黑片，保证总能生成，不报错退出。
# 停台时播放列表循环播它，等 ffmpeg 拉起后会被真流覆盖。
# 用法：bash make-loading.sh [输出目录，默认 ./html/loading 或 /var/www/html/loading]
# 频道表在脚本同目录的 streams.conf；找不到就只生成一个 loading_default.ts。
set -e
OUT="${1:-./html/loading}"
mkdir -p "$OUT"
DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$DIR/streams.conf"
IDS=""
if [ -f "$CONF" ]; then
  IDS=$(awk -F'|' '!/^#/ && NF>=3 && $1!="" {print $1}' "$CONF" 2>/dev/null)
fi
[ -n "$IDS" ] || IDS="default"
FONT=""
for f in /usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf /usr/share/fonts/TTF/DejaVuSans-Bold.ttf /usr/share/fonts/dejavu/DejaVuSans-Bold.ttf; do
  [ -f "$f" ] && FONT="$f" && break
done
# 上面三个路径都没命中时再全盘找一遍（Alpine 的 ttf-dejavu 实际装在 /usr/share/fonts/dejavu/）。
[ -z "$FONT" ] && FONT=$(find /usr/share/fonts -name 'DejaVuSans-Bold.ttf' 2>/dev/null | head -1)
for id in $IDS; do
  # 已预生成好的片直接用，不每次都重新生成（省 CPU/时间；重启容器也不会覆盖）。
  [ -s "$OUT/loading_$id.ts" ] && continue
  label="$(echo "$id" | tr 'a-z' 'A-Z')"
  if [ -n "$FONT" ]; then
    ffmpeg -y -v error -f lavfi -i "color=c=0x061226:s=1280x720:r=25:d=4" \
      -f lavfi -i "anullsrc=r=48000:cl=stereo" \
      -vf "drawtext=fontfile=$FONT:text='$label':fontsize=96:fontcolor=white:x=(w-text_w)/2:y=(h-text_h)/2-40,drawtext=fontfile=$FONT:text='Loading...':fontsize=48:fontcolor=white:x=(w-text_w)/2:y=(h-text_h)/2+80" \
      -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest -t 4 \
      "$OUT/loading_$id.ts" || \
    ffmpeg -y -v error -f lavfi -i "color=c=black:s=1280x720:r=25:d=4" \
      -f lavfi -i "anullsrc=r=48000:cl=stereo" \
      -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest -t 4 \
      "$OUT/loading_$id.ts"
  else
    ffmpeg -y -v error -f lavfi -i "color=c=black:s=1280x720:r=25:d=4" \
      -f lavfi -i "anullsrc=r=48000:cl=stereo" \
      -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest -t 4 \
      "$OUT/loading_$id.ts"
  fi
done
ls -lh "$OUT"/loading_*.ts
