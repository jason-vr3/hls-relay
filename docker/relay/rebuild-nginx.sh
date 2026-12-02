#!/bin/bash
# Rebuild nginx site config from tokens in this directory (tokens/*.txt).
# Each file contains one token, filename (without .txt) is the user name.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT=/etc/nginx/conf.d/relay.conf
{
  echo "server {"
  echo "    listen 8080;"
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
# 容器里没有 systemd：supervisord 在跑时用 supervisorctl 重启 nginx，
# 首次启动（entrypoint）时 supervisord 还没起，跳过重启，nginx 启动即用新配置。
if supervisorctl status nginx >/dev/null 2>&1; then supervisorctl restart nginx; fi
