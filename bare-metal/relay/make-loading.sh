#!/bin/bash
# 给 streams.conf 里的每个频道生成一个“正在加载”片：黑底 1280x720、4 秒、带静音音频。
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
for id in $IDS; do
  ffmpeg -y -v error -f lavfi -i "color=c=black:s=1280x720:r=25:d=4" \
    -f lavfi -i "anullsrc=r=48000:cl=stereo" \
    -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest -t 4 \
    "$OUT/loading_$id.ts"
done
ls -lh "$OUT"/loading_*.ts
