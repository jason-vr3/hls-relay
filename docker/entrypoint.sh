#!/bin/sh
# 容器启动时：先按 tokens 生成 nginx 配置（supervisord 还没起，
# rebuild 脚本里的 supervisorctl 重启会自行跳过），再给各频道写好
# 加载片播放列表（ffmpeg 拉起后会覆盖它），最后交给 supervisord。
# 频道从 /root/hls-relay/streams.conf 读。
set -e
APP=/root/hls-relay
# 权限修复（实机测试发现）：部署包经 tar 传到主机后，
# html 目录常带 2770 权限（root:组，其他人无权），容器里 nginx 以 nginx
# 用户跑，stat() 会报 13 Permission denied、全部 404。ffmpeg 以 root 跑，
# 能写不能代 nginx 读，所以必须在启动时把目录改成 755。
chmod 755 /var/www/html /var/www/html/loading 2>/dev/null || true
for id in $(awk -F'|' '!/^#/ && NF>=3 && $1!="" {print $1}' "$APP/streams.conf" 2>/dev/null); do
  mkdir -p "/var/www/html/$id"
  chmod 755 "/var/www/html/$id" 2>/dev/null || true
done
# “正在加载”片不存在就现生成（黑底 4 秒），停台时循环播它。
# 加载片不提交进仓库，第一次启动时生成即可。
"$APP/make-loading.sh" /var/www/html/loading 2>/dev/null || true
# 新装自动生成 main token，不用用户自己建：装完直接有链接，
# 想换再进菜单改（2026-12-03 用户指出：手动建 token 对普通用户莫名其妙）。
# 只在 main 不存在时生成一次，已有的 token 绝不覆盖。
mkdir -p "$APP/tokens"
if [ ! -f "$APP/tokens/main.txt" ]; then
  openssl rand -hex 12 > "$APP/tokens/main.txt"
  chmod 600 "$APP/tokens/main.txt"
  echo "main token 已自动生成（relay/tokens/main.txt）"
fi
if ls "$APP/tokens/"*.txt >/dev/null 2>&1; then
  "$APP/rebuild-nginx.sh" || echo "rebuild-nginx failed, nginx will start with existing config"
else
  echo "no tokens in $APP/tokens yet: add a token after start (see README)"
fi
# 把 main 的链接打到容器日志里，装完 docker logs 就能直接抄，菜单主界面也有。
TOKEN=$(cat "$APP/tokens/main.txt" 2>/dev/null || true)
if [ -n "$TOKEN" ]; then
  echo "=== main 的链接（${RELAY_HOST:-127.0.0.1}:${RELAY_PORT:-8080}）==="
  awk -F'|' '!/^#/ && NF>=3 && $1!="" {print $1"|"$2}' "$APP/streams.conf" 2>/dev/null | while IFS='|' read -r id name; do
    echo "$name (720p): http://${RELAY_HOST:-127.0.0.1}:${RELAY_PORT:-8080}/$TOKEN/$id/index.m3u8"
    echo "$name (1080p): http://${RELAY_HOST:-127.0.0.1}:${RELAY_PORT:-8080}/$TOKEN/$id-fhd/index.m3u8"
  done || true
fi
for id in $(awk -F'|' '!/^#/ && NF>=3 && $1!="" {print $1}' "$APP/streams.conf" 2>/dev/null); do
  if [ ! -f "/var/www/html/$id/index.m3u8" ]; then
    { echo "#EXTM3U"; echo "#EXT-X-VERSION:3"; echo "#EXT-X-TARGETDURATION:4"; echo "#EXT-X-MEDIA-SEQUENCE:0"
      i=1; while [ $i -le 10 ]; do echo "#EXTINF:4.000000,"; echo "../loading/loading_${id}.ts"; i=$((i+1)); done; } > "/var/www/html/$id/index.m3u8"
  fi
done
exec "$@"
