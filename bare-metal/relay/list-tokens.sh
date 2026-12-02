#!/bin/bash
# List all tokens and their links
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
for f in "$DIR"/tokens/*.txt; do
  [ -e "$f" ] || continue
  NAME=$(basename "$f" .txt)
  T=$(cat "$f" | tr -d ' \n\r')
  echo "=== $NAME ==="
  print_links "$T"
  echo ""
done
