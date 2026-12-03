# Docker 部署：OpenWrt 路由器

和 VPS 用同一个镜像、同一份 `docker/`，不一样的只有路由器这边三件事：装 Docker 的办法、要另装的工具、防火墙。

```bash
# 1. LuCI 里装好 luci-app-dockerman，确认 docker 能跑：docker ps
# 2. 装工具（没装 bash，菜单根本跑不起来）
opkg update
opkg install bash coreutils grep gawk curl git git-http
git clone https://github.com/jason-vr3/hls-relay.git
cd hls-relay/docker
cp .env.example .env
# 改 .env 里的 RELAY_HOST 和 RELAY_PORT
# 把 relay/streams.conf 里的示例地址换成你有权转发的源
docker compose up -d
# 装完 main token 已自动生成，链接在 docker logs hls-relay 里，菜单主界面也有
cd ..
bash menu.sh
```

- `opkg update` 要是报某个源下载失败（比如 kmods 那个源），不用管：那是内核模块的包列表，跟我们要装的东西无关。但 `update` 报错会让 `&&` 后面的 install 不跑，所以 update 和 install 分两行写。
- 装完 curl 先验一下：`curl --version`。要是报 `Error relocating ... symbol not found`，是新版 curl 和旧版 libcurl 对不上号，跑 `opkg install libcurl4` 升到配套版本再试。菜单的上游测试用的是本机 curl，本机 curl 坏了会全报 FAIL，但容器里自己的 curl 是好的、拉流不受影响——拿 `docker exec hls-relay curl -s -o /dev/null -w "%{http_code}\n" <主列表地址>` 验证，别被菜单的误报带偏。
- 防火墙最容易踩坑，分三步：① 建好 `hls-net` 后，先认网桥：`docker network inspect docker_hls-net`，网桥名就是网络 ID 的前 12 位（`br-xxxxxxxxxxxx`）；② 去 LuCI 防火墙的 docker 区域高级设置里，只勾 `hls-net` 的网桥，保留 `docker0`，不要勾 `br-lan`，改前备份 `/etc/config/firewall`；③ **要点「保存并应用」才生效**，只点保存不算。验：`ls -l /etc/config/firewall` 的时间得变成现在，`grep -c <网桥名> /etc/config/firewall` 得是 1，容器出网 `docker exec hls-relay curl -s -o /dev/null -w "%{http_code}\n" https://example.com` 得回 200。容器出不去（000）就是这步没生效。
- 外网要连进来，还要在防火墙「通信规则」里放行 `.env` 的端口：**只放 TCP**，HLS 全走 HTTP、没有 UDP。源区域 wan、目标区域 docker、目标端口就是 `RELAY_PORT`，动作接受。放完用手机关 WiFi、开流量打开链接实测。
- `docker ps` 里看到一个没有箭头的 `80/tcp` 不用管：那是底子镜像 nginx:alpine 自带的 EXPOSE 声明，没映射到主机上，外面连不上它；真正通的是 `0.0.0.0:<端口>->8080/tcp` 那一项。
- OpenWrt 没有 systemd（它是 procd），服务由容器里的 supervisord 管，不用 `systemctl`。
- 菜单就是仓库根目录的 `menu.sh`，和 VPS 版同一个文件：CPU、内存只看 loadavg 和 `/proc/meminfo`；没装 gawk 时观众统计只按最近 200 条请求算。
- 磁盘：镜像约 340MB，先 `df -h` 看一眼，闪存不够就别装。
