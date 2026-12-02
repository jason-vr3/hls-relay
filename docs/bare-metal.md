# 裸机部署：VPS 一键安装

只适合 Ubuntu 22.04/24.04 或 Debian 12 的 VPS。**不能用于 OpenWrt**，OpenWrt 没有 systemd 和 apt，请用 Docker 方式。

```bash
git clone https://github.com/jason-vr3/hls-relay.git
cd hls-relay
sudo bash bare-metal/install.sh
```

- 它会装 nginx、ffmpeg、python3、openssl，拷脚本到 `/root/hls-relay`，生成第一个 main token，启动 `nginx` 和 `hls-relay-ondemand.service`。
- 装完先把 `/root/hls-relay/streams.conf` 里的示例地址换成你有权转发的源，再 `systemctl restart hls-relay-ondemand`。
- 管理菜单：`bash /root/hls-relay/menu.sh`。改端口：改 `/root/hls-relay/relay.env` 里的 `RELAY_PORT`，再 `systemctl restart nginx`。
