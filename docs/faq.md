# 常见问题

- **第一次打开回 404**：正常。没人看的频道是停着的，点一下就拉起，等 10 秒再刷新，就是 200。
- **回 403**：链接里没有 token，或 token 不对。从管理菜单里抄链接，别手打。
- **停台等待时间怎么改**：用菜单 4) 服务管理 → 8) 改停台等待时间，30–3600 秒，默认 120 秒。改完重启守护生效（Docker 会重建容器，正在看的断几秒）。手动改也行：裸机改 `/root/hls-relay/relay.env` 里的 `IDLE_TIMEOUT` 再 `systemctl restart hls-relay-ondemand.service`；Docker 改 `docker/.env` 里的 `IDLE_TIMEOUT` 再 `docker compose up -d`。
- **菜单 1) → 3) 里 720p 显示「已停止」**：正常。按需拉流是有人点才启动，没点过的频道就是停着的，码流和播放列表栏显示 `-` / `无`。点开一次 720p 链接（或菜单 2) → 1) 启动单个频道），再进 1) → 3) 就显示运行中和码流了。1080p 同理。
- **端口怎么改**：用菜单 4) 服务管理 → 7) 改端口（带占用检查，会自动重建、测链接）。裸机是改 relay.env、重建 nginx 站点、重启 nginx；Docker 是改 docker/.env、docker compose up -d 重建容器。手动改也行：裸机改 `/root/hls-relay/relay.env` 里的 `RELAY_PORT`，再 `bash /root/hls-relay/rebuild-nginx.sh && systemctl restart nginx`（只改 relay.env 不重建配置，端口不会变）；Docker 改 `docker/.env` 里的 `RELAY_PORT`，再 `docker compose up -d`。容器里的端口永远是 8080，不用动。
- **视频不要走 Cloudflare**：Tunnel、代理、CDN 都不行，视频直连公网 IP:端口，域名只做 DNS 解析、不开代理。
- **TiviMate / Tiviate 里怎么加**：不要直接加单条 `index.m3u8` 当播放列表，它认不出来。写一个 `.m3u` 频道清单再导入：首行 `#EXTM3U` 只写一次，每个频道两行（`#EXTINF:-1,名字` + 链接），中间不要有空行。菜单里能直接生成：用户 / Token 管理 → 6) 生成 m3u 频道清单，屏幕上打印出来（鼠标复制），同时存一份 `channels-<用户名>.m3u`，拷到手机/电脑导入就行。
- **怎么加港台 / ViuTV / PetClub**：`streams.conf` 里已经有这 7 行真实地址，直接能用，不用改。想加别的源也是一行一个，主列表地址按上面四种样子分模板拼（hoy 的 index-fhd.m3u8、港台的 master.m3u8、PetClub 的 playlist.m3u8、ViuTV 的 jdshipin 入口），别的样子会报「不支持的主列表地址」。改完重启按需守护（Docker：`docker compose restart`；裸机：`systemctl restart hls-relay-ondemand`）。
- **为什么 ViuTV 没有 720p**：源站主列表里只有一档 1080p，没有 720p。转码能造出来，但在 hk3 单核机上 1080p→720p 只有 0.6 倍，跟不上实时、会越落越远，所以不转码，只出 1080p 这一路。
- **ViuTV 在容器里拉不起来、日志报 `not in allowed_segment_extensions`**：它的分片文件名是 `.jpg`（内藏 fMP4），容器里的 ffmpeg 8.1 会拒收；run-channel.sh 的 ViuTV 分支已加 `-extension_picky 0 -allowed_extensions ALL -allowed_segment_extensions ALL`（三个缺一不可），主机 ffmpeg 6.1 不用加。
- **菜单测 ViuTV 说主列表 301 不通**：那是测试的误报，不是播不通——jdshipin 入口回 301 跳到真主列表，v1.13.2 起测试会跟跳转；ffmpeg 拉流自己会跟跳转，播一直是通的。
- **菜单生成 m3u 报 `permission denied`（`exec: "/root/hls-relay/gen-m3u.sh"`）**：v1.13 新增的 gen-m3u.sh 经 Contents API 入库是 644，全新 clone 后直接 exec 没权限；v1.13.3 起菜单改走 `sh` 调用，并把仓库里两份 gen-m3u.sh 的模式改回 755。应急：`chmod +x docker/relay/gen-m3u.sh` 再进菜单 3→6。
- **某个频道上游挂了，1080p 路报 404**：v1.13.1 起，没在跑、又没有播放列表的频道会自动补一张「正在加载」播放列表，点播回 200 播等待片，上游恢复后下次点播自动拉起。先确认是不是上游本身挂了（例如港台 33/34/35 曾全分流 404，31/32 正常）。
- **上游测试全 FAIL，但容器里 curl 是通的**：本机 curl 坏了。OpenWrt 上 `opkg install curl` 后新版 curl 可能和旧版 libcurl 对不上，报错 `Error relocating ... symbol not found`。跑 `opkg install libcurl4` 升到配套版本，`curl --version` 不报错再测。菜单的上游测试和下游测试用的都是本机 curl，本机 curl 坏了全是误报。
- **容器出不去（`docker exec` 里 curl 回 000）**：容器到外网的路没通，DNS 能解析也不代表通。先看网桥进没进 docker 区域：`grep -c <网桥名> /etc/config/firewall` 是 0 就是没进去；再看文件时间 `ls -l /etc/config/firewall` 是不是今天——LuCI 只点保存不点「保存并应用」等于没改，改完必须点保存并应用，等它跑完再验。通了的标志：`docker exec hls-relay curl -s -o /dev/null -w "%{http_code}\n" https://example.com` 回 200。
- **开端口放 TCP 还是 UDP**：只放 TCP。HLS 的播放列表和视频分片全走 HTTP，没有 UDP 流量。
- **`docker ps` 里多一个 `80/tcp`**：那是底子镜像 nginx:alpine 自带的 EXPOSE 声明，只声明、没映射，外面连不上，不用管；真正通的是带箭头的那一项（`<主机端口>->8080/tcp`）。
