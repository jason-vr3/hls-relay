# 常见问题

- **第一次打开回 404**：正常。没人看的频道是停着的，点一下就拉起，等 10 秒再刷新，就是 200。
- **回 403**：链接里没有 token，或 token 不对。从管理菜单里抄链接，别手打。
- **端口怎么改**：用菜单 4) 服务管理 → 7) 改端口（带占用检查，会自动重建、测链接）。裸机是改 relay.env、重建 nginx 站点、重启 nginx；Docker 是改 docker/.env、docker compose up -d 重建容器。手动改也行：裸机改 `/root/hls-relay/relay.env` 里的 `RELAY_PORT`，再 `bash /root/hls-relay/rebuild-nginx.sh && systemctl restart nginx`（只改 relay.env 不重建配置，端口不会变）；Docker 改 `docker/.env` 里的 `RELAY_PORT`，再 `docker compose up -d`。容器里的端口永远是 8080，不用动。
- **视频不要走 Cloudflare**：Tunnel、代理、CDN 都不行，视频直连公网 IP:端口，域名只做 DNS 解析、不开代理。
- **TiviMate / Tiviate 里怎么加**：不要直接加单条 `index.m3u8` 当播放列表，它认不出来。写一个 `.m3u` 频道清单再导入：首行 `#EXTM3U` 只写一次，每个频道两行（`#EXTINF:-1,名字` + 链接），中间不要有空行。
