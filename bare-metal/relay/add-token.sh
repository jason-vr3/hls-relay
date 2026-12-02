#!/bin/bash
# Usage: add-token.sh <name>
# 给一个用户生成 token，重建 nginx 配置，重启 nginx，打印他的全部频道链接。
# 频道从同目录的 streams.conf 读，链接格式：http://<IP>:<端口>/<token>/<频道id>/index.m3u8
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "$DIR/relay.env" ] && . "$DIR/relay.env"
RELAY_HOST="${RELAY_HOST:-127.0.0.1}"
RELAY_PORT="${RELAY_PORT:-8080}"
CONF="$DIR/streams.conf"
print_links() {
  local T="$1" HOST="${RELAY_HOST:-127.0.0.1}" PORT="${RELAY_PORT:-8080}"
  while IFS='|' read -r id name quality _video _audio; do
    case "$id" in ''|'#'*) continue;; esac
    echo "$name ($quality): http://$HOST:$PORT/$T/$id/index.m3u8"
  done < "$CONF"
}
NAME="$1"
if [ -z "$NAME" ]; then echo "用法: $0 <名字>  例如: $0 手机"; exit 1; fi
mkdir -p "$DIR/tokens"
if [ -f "$DIR/tokens/$NAME.txt" ]; then echo "名字 $NAME 已存在，先用 remove-token.sh 删掉再加"; exit 1; fi
NEW=$(openssl rand -hex 12)
echo "$NEW" > "$DIR/tokens/$NAME.txt"
chmod 600 "$DIR/tokens/$NAME.txt"
"$DIR/rebuild-nginx.sh"
systemctl restart nginx
echo "=== $NAME 的链接（端口 ${RELAY_PORT:-8080}）==="
print_links "$NEW"
