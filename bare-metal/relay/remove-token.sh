#!/bin/bash
# Usage: remove-token.sh <name>
# Revokes that user's token immediately, rebuilds nginx, reloads.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "$DIR/relay.env" ] && . "$DIR/relay.env"
RELAY_HOST="${RELAY_HOST:-127.0.0.1}"
RELAY_PORT="${RELAY_PORT:-8080}"
NAME="$1"
if [ -z "$NAME" ]; then echo "用法: $0 <名字>"; exit 1; fi
rm -f "$DIR/tokens/$NAME.txt"
"$DIR/rebuild-nginx.sh"
systemctl restart nginx
echo "已废掉 $NAME 的 token，他的链接立刻失效"
