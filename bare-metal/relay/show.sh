#!/bin/bash
# 快速看一眼状态（裸机上跑：bash /root/hls-relay/show.sh）
DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$DIR/streams.conf"
echo "=== Token ==="
cat "$DIR/token.txt" 2>/dev/null
echo ""
echo "=== Links ==="
cat "$DIR/links.txt" 2>/dev/null || "$DIR/list-tokens.sh" 2>/dev/null | head -20
echo ""
echo "=== ffmpeg ==="
ps aux | grep "[f]fmpeg" | awk "{print \$11, \$12, \$13, \$14, \$15}" | head -8
echo ""
echo "=== HLS files ==="
while IFS='|' read -r id name quality _video _audio; do
  case "$id" in ''|'#'*) continue;; esac
  ls -lh "/var/www/html/$id/index.m3u8" 2>/dev/null
done < "$CONF"
echo ""
echo "=== nginx ==="
systemctl is-active nginx
ss -tlnp 2>/dev/null | grep nginx || true
