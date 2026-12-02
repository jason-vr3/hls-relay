# Docker 部署：Ubuntu VPS

```bash
git clone https://github.com/jason-vr3/hls-relay.git
cd hls-relay/docker
sudo apt update && sudo apt install -y docker.io docker-compose-v2
cp .env.example .env
# 改 .env 里的 RELAY_HOST（你的公网 IP 或域名）和 RELAY_PORT（默认 8080）
# 把 relay/streams.conf 里的示例地址换成你有权转发的源
docker compose up -d
# 新装还没有 token：先建 main 用户（菜单 3) 用户/Token管理 → 2) 新增用户，名字填 main），
# 或直接跑：docker exec hls-relay /root/hls-relay/add-token.sh main
cd ..
bash menu.sh
```

- 防火墙：`ufw allow <端口>/tcp`，云厂商控制台也要放行这个端口。
- 测：菜单 → 2) 频道管理 → 5) 测试下游播放链接，都回 200 就行；先回 404 是正常的，等 10 秒再测。
- 改端口：改 `.env` 里的 `RELAY_PORT`，再 `docker compose up -d`，不用重做镜像。
- 改频道：改 `relay/streams.conf`，再 `docker compose restart`。
- 容器名 `hls-relay`，网桥 `hls-net`，日志在 `logs/`，token 在 `relay/tokens/`。
