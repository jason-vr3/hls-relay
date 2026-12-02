#!/bin/bash
# Rotate the main token. Other users' tokens are untouched.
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
NEW=$(openssl rand -hex 12)
echo "$NEW" > "$DIR/tokens/main.txt"
chmod 600 "$DIR/tokens/main.txt"
# keep old single-token file in sync for reference
echo "$NEW" > "$DIR/token.txt"
chmod 600 "$DIR/token.txt"
"$DIR/rebuild-nginx.sh"
systemctl restart nginx
print_links "$NEW" > "$DIR/links.txt"
echo "已换新 main token，旧 main 链接立刻失效，其他人的 token 不受影响，新链接见 $DIR/links.txt"
cat "$DIR/links.txt"
