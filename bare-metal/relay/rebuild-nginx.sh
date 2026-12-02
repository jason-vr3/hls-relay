#!/bin/bash
# Rebuild nginx site config from tokens in this directory (tokens/*.txt).
# Each file contains one token, filename (without .txt) is the user name.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT=/etc/nginx/sites-available/relay
# 端口读 relay.env（install.sh 第 4 步写它），默认 8080；改端口后重跑本脚本 + systemctl restart nginx 即生效。
if [ -f "$DIR/relay.env" ]; then . "$DIR/relay.env"; fi
PORT="${RELAY_PORT:-8080}"
case "$PORT" in ''|*[!0-9]*) PORT=8080;; esac
{
  echo "server {"
  echo "    listen $PORT;"
  echo "    server_name _;"
  for f in "$DIR"/tokens/*.txt; do
    [ -e "$f" ] || continue
    T=$(cat "$f" | tr -d ' \n\r')
    [ -n "$T" ] || continue
    echo "    location /$T/ {"
    echo "        alias /var/www/html/;"
    echo "        types {"
    echo "            application/vnd.apple.mpegurl m3u8;"
    echo "            video/mp2t ts;"
    echo "        }"
    echo "        add_header Access-Control-Allow-Origin * always;"
    echo "        add_header Cache-Control \"no-cache\" always;"
    echo "        try_files \$uri =404;"
    echo "    }"
  done
  echo "    location / {"
  echo "        return 403 \"Forbidden\\n\";"
  echo "    }"
  echo "}"
} > "$OUT"
nginx -t
# 裸机上重启 nginx 由调用方做（add/remove/rotate 脚本里 systemctl restart nginx，
# 安装时 install.sh 写完站点后会 systemctl reload nginx），这里只写配置、只校验。
