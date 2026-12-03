#!/bin/bash
# hls-relay 裸机一键安装（只适合 Ubuntu 22.04/24.04 或 Debian 12 的 VPS）
# 不能用于 OpenWrt：OpenWrt 没有 systemd 和 apt，装不上。请用 Docker 方式。
# 用法：sudo bash bare-metal/install.sh
# 装完用 bash /root/hls-relay/menu.sh 管理。
# 频道在 relay/streams.conf 里定义，装完先按 README 把示例地址换成你有权转发的源。
set -e
if [ "$(id -u)" != "0" ]; then echo "请用 root 或 sudo 跑：sudo bash install.sh"; exit 1; fi
if [ -f /etc/os-release ]; then . /etc/os-release; else echo "认不出系统，只支持 Ubuntu/Debian"; exit 1; fi
case "$ID" in
  ubuntu|debian) ;;
  *) echo "只支持 Ubuntu / Debian，当前是 $ID。OpenWrt 请用 Docker 方式。"; exit 1;;
esac
echo "== 1/5 装软件：nginx、ffmpeg、python3、openssl =="
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq nginx ffmpeg python3 openssl curl procps iproute2 fonts-dejavu-core
echo "== 2/5 拷脚本到 /root/hls-relay =="
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /root/hls-relay/tokens /var/www/html/loading
cp "$SCRIPT_DIR/relay/"*.sh "$SCRIPT_DIR/relay/"*.py /root/hls-relay/
cp "$SCRIPT_DIR/relay/streams.conf" /root/hls-relay/streams.conf
cp "$SCRIPT_DIR/../menu.sh" /root/hls-relay/menu.sh  # 统一菜单在仓库根目录，装好后就叫 menu.sh
cp "$SCRIPT_DIR/hls-relay-ondemand.service" /etc/systemd/system/hls-relay-ondemand.service
chmod +x /root/hls-relay/*.sh /root/hls-relay/menu.sh
for id in $(awk -F'|' '!/^#/ && NF>=3 && $1!="" {print $1}' /root/hls-relay/streams.conf 2>/dev/null); do mkdir -p "/var/www/html/$id"; done
chmod 755 /var/www/html /var/www/html/*/ /var/www/html/loading 2>/dev/null || true
echo "== 3/5 生成“正在加载”片 =="
bash /root/hls-relay/make-loading.sh /var/www/html/loading
echo "== 4/5 端口和地址 =="
read -rp "对外端口 [默认 8080]: " RELAY_PORT
RELAY_PORT="${RELAY_PORT:-8080}"
IP_AUTO="$(hostname -I 2>/dev/null | awk '{print $1}')"
read -rp "公网 IP 或域名 [默认 $IP_AUTO]: " RELAY_HOST
RELAY_HOST="${RELAY_HOST:-$IP_AUTO}"
{ echo "RELAY_HOST=$RELAY_HOST"; echo "RELAY_PORT=$RELAY_PORT"; echo "IDLE_TIMEOUT=120"; } > /root/hls-relay/relay.env
echo "== 5/5 生成 main token，启动服务 =="
if [ ! -f /root/hls-relay/tokens/main.txt ]; then
  openssl rand -hex 12 > /root/hls-relay/tokens/main.txt
  chmod 600 /root/hls-relay/tokens/main.txt
  cp /root/hls-relay/tokens/main.txt /root/hls-relay/token.txt
  chmod 600 /root/hls-relay/token.txt
fi
/root/hls-relay/rebuild-nginx.sh
ln -sf /etc/nginx/sites-available/relay /etc/nginx/sites-enabled/relay
rm -f /etc/nginx/sites-enabled/default
systemctl daemon-reload
systemctl enable --now nginx hls-relay-ondemand.service
# nginx 在第 1 步装包时就已启动，enable --now 对已运行的服务是空操作，
# 不 reload 的话新站点永远不加载；reload 是优雅重载，不断现有连接。
systemctl reload nginx
sleep 3
systemctl is-active nginx hls-relay-ondemand.service
echo ""
echo "装好了。先把 relay/streams.conf 里的示例地址换成你有权转发的源，"
echo "再 systemctl restart hls-relay-ondemand，然后看链接（main 用户）："
cat /root/hls-relay/tokens/main.txt >/dev/null && /root/hls-relay/list-tokens.sh | head -12
echo ""
echo "管理菜单：bash /root/hls-relay/menu.sh"
echo "改端口：改 /root/hls-relay/relay.env 里的 RELAY_PORT，再 bash /root/hls-relay/rebuild-nginx.sh && systemctl restart nginx"
