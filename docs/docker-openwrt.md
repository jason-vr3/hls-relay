# Docker 部署：OpenWrt 路由器

和 VPS 用同一个镜像、同一份 `docker/`，不一样的只有路由器这边三件事：装 Docker 的办法、要另装的工具、防火墙。

```bash
# 1. LuCI 里装好 luci-app-dockerman，确认 docker 能跑：docker ps
# 2. 装工具（没装 bash，菜单根本跑不起来）
opkg update && opkg install bash coreutils grep gawk curl
git clone https://github.com/jason-vr3/hls-relay.git
cd hls-relay/docker
cp .env.example .env
# 改 .env 里的 RELAY_HOST 和 RELAY_PORT
# 把 relay/streams.conf 里的示例地址换成你有权转发的源
docker compose up -d
# 新装还没有 token：先建 main 用户（菜单 3) 用户/Token管理 → 2) 新增用户，名字填 main），
# 或直接跑：docker exec hls-relay /root/hls-relay/add-token.sh main
cd ..
bash menu.sh
```

- 防火墙最容易踩坑：建好 `hls-net` 后，去 LuCI 防火墙的 docker 区域高级设置里，只勾 `hls-net` 的网桥，保留 `docker0`，不要勾 `br-lan`。改前备份 `/etc/config/firewall`，改完立刻测播放。
- OpenWrt 没有 systemd（它是 procd），服务由容器里的 supervisord 管，不用 `systemctl`。
- 菜单就是仓库根目录的 `menu.sh`，和 VPS 版同一个文件：CPU、内存只看 loadavg 和 `/proc/meminfo`；没装 gawk 时观众统计只按最近 200 条请求算。
- 磁盘：镜像约 340MB，先 `df -h` 看一眼，闪存不够就别装。
