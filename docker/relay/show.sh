#!/bin/bash
# 快速看一眼状态（容器里跑：docker exec hls-relay /root/hls-relay/show.sh）
DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$DIR/streams.conf"
echo "=== Users ==="
ls "$DIR/tokens/" 2>/dev/null | sed 's/.txt//'
echo ""
echo "=== Links (main) ==="
if [ -f "$DIR/links.txt" ]; then cat "$DIR/links.txt"; else "$DIR/list-tokens.sh" 2>/dev/null | head -20; fi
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
supervisorctl status nginx 2>/dev/null | head -1
curl -s -o /dev/null -w "nginx 8080: %{http_code} (403 = 正常，没 token 就是 403)\n" --max-time 3 http://127.0.0.1:8080/ || echo "nginx 8080: no response"
