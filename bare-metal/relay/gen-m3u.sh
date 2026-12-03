#!/bin/bash
# 生成 m3u 频道清单：gen-m3u.sh <用户名>
# 从同目录的 streams.conf 读频道、tokens/<用户名>.txt 读 token，
# 频道清单打到 stdout（菜单会同时存一份 channels-<用户名>.m3u，拷到
# 手机/电脑导入 TiviMate 就能看，屏幕上打印的也能直接鼠标复制）。
# 格式：首行 #EXTM3U，每个频道两行（#EXTINF:-1,名字 (720p/1080p) + 链接）。
# ViuTV 只有 1080p，没有 720p 那一行（不转码）。
# RELAY_HOST / RELAY_PORT 从环境读，默认 127.0.0.1:8080。
set -e
[ -n "$1" ] || { echo "用法: $0 <用户名>  例如: $0 main" >&2; exit 1; }
DIR="$(cd "$(dirname "$0")" && pwd)"
CONF="$DIR/streams.conf"
TOKEN_FILE="$DIR/tokens/$1.txt"
[ -f "$TOKEN_FILE" ] || { echo "没有用户 $1（找不到 $TOKEN_FILE），先在菜单里新增用户" >&2; exit 1; }
T=$(cat "$TOKEN_FILE" | tr -d ' \n\r')
[ -n "$T" ] || { echo "用户 $1 的 token 是空的" >&2; exit 1; }
HOST="${RELAY_HOST:-127.0.0.1}"
PORT="${RELAY_PORT:-8080}"
echo "#EXTM3U"
while IFS='|' read -r id name url; do
  case "$id" in ''|'#'*) continue;; esac
  case "$url" in *jdshipin*) ;; *)
    echo "#EXTINF:-1,$name (720p)"
    echo "http://$HOST:$PORT/$T/$id/index.m3u8"
    ;;
  esac
  echo "#EXTINF:-1,$name (1080p)"
  echo "http://$HOST:$PORT/$T/$id-fhd/index.m3u8"
done < "$CONF"
