# hls-relay

把你有权转发的 HLS 直播源接进来，用带 token 的链接再分发出去。每个频道一条 ffmpeg 进程，不转码（`-c copy`），没人看时自动停台，120 秒没人看就停，有人点开再拉起。

## 能干什么

- 频道在 `relay/streams.conf` 里自己定义，一行一个源：`频道id|显示名|主列表URL`。一个源一般出两路：`<id>` 是 720p，`<id>-fhd` 是 1080p。变体地址按主列表地址的样子分模板拼，不拉主列表、不解析：hoy.tv 的 `index-fhd.m3u8`（视频轨 + 音频轨分开拉，后缀 ch76、ch78 用 5，ch77 用 4）、港台的 `master.m3u8`（stream04 是 720p、stream05 是 1080p）、PetClub 的 `playlist.m3u8`（playlist720p / playlist1080p）、ViuTV（jdshipin 入口，主列表直接拉）。示例里 HOY 三行地址是占位用的 example.com，换成你自己的源；港台 31–35、ViuTV 99、PetClub TV 七行是真实公开源，2026-12-03 已验证能播。ViuTV 只有 1080p，没有 720p（不转码）。
- 每个用户一个 token：`http://<你的IP>:<端口>/<token>/<频道id>/index.m3u8`，VLC、TiviMate、手机浏览器都能直接打开。谁的链接漏了就删谁的，不用换大家的。
- 管理菜单：状态、带宽、码流、观众、频道启停、上下游测试、加人/删人/轮换 token、生成 m3u 频道清单（用户 / Token 管理 → 6，屏幕打印 + 存一份 `channels-<用户名>.m3u`，导入播放器）、重启服务。

## 部署：两种方式，选一种

### 方式一：Docker（推荐，VPS 和 OpenWrt 都行）

```bash
git clone https://github.com/jason-vr3/hls-relay.git
cd hls-relay/docker
cp .env.example .env   # 改 RELAY_HOST（你的公网 IP 或域名）和 RELAY_PORT（默认 8080）
# 先把 relay/streams.conf 里的示例地址换成你有权转发的源
docker compose up -d
# 装完 main token 已自动生成，链接在 docker logs hls-relay 里，菜单主界面也有
cd ..
bash menu.sh        # 统一菜单，三种部署都用它，后端自动检测
```

镜像从 GHCR 拉（`ghcr.io/jason-vr3/hls-relay:latest`），`docker compose up -d` 就行，不用本地 build。本地改代码也不用重建镜像：代码只有 `./relay` 挂载这一份，改完重启容器就行。

### 方式二：VPS 一键部署（裸机，不用 Docker）

只适合 Ubuntu 22.04/24.04 或 Debian 12 的 VPS，**不能用于 OpenWrt**。

```bash
git clone https://github.com/jason-vr3/hls-relay.git
cd hls-relay
sudo bash bare-metal/install.sh
```

它会装 nginx、ffmpeg、python3，拷脚本到 `/root/hls-relay`，生成第一个 main token，启动服务。装完先换 streams.conf 里的源地址，再 `systemctl restart hls-relay-ondemand`。

## VPS 和 OpenWrt 的区别

|  | Ubuntu VPS | OpenWrt 路由器 |
| --- | --- | --- |
| 装 Docker | `apt install docker.io docker-compose-v2` | LuCI 装 `luci-app-dockerman`，再 `opkg install bash coreutils grep gawk curl` |
| 初始化系统 | systemd | procd，没有 systemd，服务用容器里的 supervisord 管 |
| 防火墙 | `ufw allow <端口>/tcp`，或云厂商控制台放行 | LuCI 防火墙 docker 区域高级设置里勾 `hls-net` 的网桥，保留 `docker0`，不勾 `br-lan`，改前备份 `/etc/config/firewall` |
| 菜单 | `menu.sh`，全部功能可用 | `menu.sh`，和 VPS 同一个文件，CPU、内存、观众统计是 BusyBox 精简版（自动降级） |

## 管理菜单：就一个文件

`menu.sh` 在仓库根目录，三种部署都用它，不用分版本。后端自动检测：脚本旁边有 `docker/relay/streams.conf` 或 `relay/streams.conf` 就走 Docker（`docker exec hls-relay supervisorctl ...`）；`/root/hls-relay/streams.conf` 存在就走裸机（`systemctl`）。`MENU_BACKEND=docker|baremetal` 可强制指定。

| 部署 | 菜单放哪里 | 怎么跑 | 依赖 | 功能差异 |
| --- | --- | --- | --- | --- |
| VPS + Docker | 仓库根目录 `menu.sh` | `bash menu.sh` | docker、bash、free、top、ip、gawk、curl | 全部可用 |
| VPS + 裸机 | 装好后 `/root/hls-relay/menu.sh` | `bash /root/hls-relay/menu.sh` | systemctl、bash、free、top、ip、gawk、curl | 全部可用 |
| OpenWrt + Docker | 仓库根目录 `menu.sh` | `bash menu.sh`（路由器上） | docker、bash、coreutils、grep、gawk、curl（先 `opkg install`） | 状态/频道/token/服务可用；CPU、内存只看 loadavg 和 `/proc/meminfo`；没装 gawk 时观众统计只按最近 200 条请求算 |

## 使用须知

- 只能转发你有权转发的源，遵守当地版权法和源站的服务条款，不要用于转播他人版权内容。
- 视频流量直连公网 IP:端口，不要走 Cloudflare Tunnel、代理或 CDN 传视频。
- 端口在 `.env`（Docker）或 `/root/hls-relay/relay.env`（裸机）里改，容器里的端口永远是 8080。

## 已知问题

- `.github/workflows/docker-publish.yml`（打 tag 自动发布镜像到 GHCR）：GitHub 要求 token 有 `workflow` 权限才能写 `.github/workflows/` 下的文件，当前存的 token 没有，API 回 404，所以这个文件要先在 GitHub 网页上传一次（Add file → Upload files，路径 `.github/workflows/docker-publish.yml`）；传完不用再打标签，在 Actions 页点 Run workflow 就能手动发布 `ghcr.io/jason-vr3/hls-relay:latest`。

## 版本

- v1.13.3：菜单生成 m3u 改走 `sh gen-m3u.sh` 调用，不依赖文件权限位。根因：v1.13 新增的 gen-m3u.sh 是经 GitHub Contents API 推上去的，入库就是 644，全新 clone 后 `docker exec` 直接跑它会 permission denied（hk3 没事是因为那份是 scp 传过去的、带 +x；教训：新功能必须按全新 clone 的路径验一遍，不能只验 scp 那套）。同时把仓库里两份 gen-m3u.sh 的模式改回 755。
- v1.13.2：菜单「测试上游源站」测主列表时跟跳转（`curl -L`）：ViuTV 的 jdshipin 入口回 301 跳到真主列表，之前不加 `-L` 会误报主列表不通；播本身一直是通的（ffmpeg 自己会跟跳转）。
- v1.13.1：两处修补，都是 hk3 Docker 实机验出来的。① ViuTV 在容器里拉不起来：它的分片文件名是 `.jpg`（内藏 fMP4），容器里的 ffmpeg 8.1 会拒收，run-channel.sh 的 ViuTV 分支加了 `-extension_picky 0 -allowed_extensions ALL -allowed_segment_extensions ALL`（三个缺一不可，容器里实测通过；主机 ffmpeg 6.1 不用加）。② 上游挂了的频道（例如港台 33/34/35 分流全 404）1080p 路会直接报 404：ondemand 的 watcher 现在会给没在跑、又没有播放列表的频道补一张「正在加载」播放列表，点播回 200 播等待片，上游恢复后下次点播自动拉起。
- v1.13：加港台 31–35、ViuTV 99、PetClub TV 三类新源模板（全是 `-c copy`，不转码）：港台 `master.m3u8` 走 stream04（720p）/ stream05（1080p）、PetClub `playlist.m3u8` 走 playlist720p / playlist1080p、ViuTV 主列表直接拉。ViuTV 只有 1080p，没有 720p——hk3 单核机上 1080p→720p 转码只有 0.6 倍，跟不上实时，所以不转码，只出 `-fhd` 这一路。菜单 Token 管理加第 6 项「生成 m3u 频道清单」：打印到屏幕（鼠标复制）同时存一份 `channels-<用户名>.m3u`，导入 TiviMate 就能看。
- v1.12：两件事。① 停台等待时间可以在菜单里改了：服务管理 → 8) 改停台等待时间，30–3600 秒，改完重启守护（Docker 会重建容器，正在看的断几秒）。`IDLE_TIMEOUT` 从环境变量读，默认 120 秒；裸机 install.sh 写进 relay.env，systemd 单元加了 `EnvironmentFile`。② 修列链接只给一路：`list-tokens.sh` 以前每频道只印一条链接（720p），还把上游 URL 当成括号里的画质印出来；现在每频道印两条，标清 720p / 1080p。
- v1.11：补 v1.10 的漏：字体是装了，但 Alpine 的 ttf-dejavu 实际在 `/usr/share/fonts/dejavu/`，脚本只认 truetype/TTF 两个路径还是找不到。两份 make-loading.sh 都加了这个路径，找不到时再 `find /usr/share/fonts` 兜底找一遍。hk3 沙盒实测：新镜像第一次启动生成的片角落像素是 6,18,38（0x061226 深蓝），不是黑。
- v1.10：修新装等待片是黑屏：镜像里一直没装字体，make-loading.sh 找不到 DejaVu 就回落成纯黑片，hk3 那套深蓝片是当初手工生成的。Dockerfile 加 `ttf-dejavu`、裸机 install.sh 加 `fonts-dejavu-core`，新装直接生成深蓝带字片。已装好的要删掉旧黑片再重启容器才会重新生成（`rm html/loading/loading_*.ts && docker compose up -d`）。
- v1.9：只改文档，把 OpenWrtPro 实机部署踩的坑写进去了（`docs/docker-openwrt.md` 和 `docs/faq.md`）：opkg 有源失败时 update 和 install 分开写、curl 和 libcurl 版本对不上要升 libcurl4、防火墙改完必须点「保存并应用」并验文件和容器出网、hls-net 网桥用 `docker network inspect` 认、放行端口只放 TCP、`docker ps` 里 80/tcp 不用管。代码没动，不用重建镜像。
- v1.8：Docker 新装自动生成 main token：容器第一次启动时没有 main 就生成一个，重建 nginx 配置、把 6 条链接打到容器日志里，装完直接能看，不用自己建 token；想换再进菜单改。裸机 install.sh 本来就自动生成，不用改。
- v1.7：菜单改端口支持 Docker 版：改 docker/.env、docker compose up -d 重建容器、等一轮再测链接；裸机分支不变；目标端口被占就拒绝。修 compose 端口不生效：菜单启动时已 export 旧 RELAY_PORT，compose 优先读环境变量会盖掉 .env 新值，须显式 RELAY_PORT=新口传给 compose 才重建。
- v1.6：菜单服务管理加第 7 项「改端口（仅裸机，带占用检查）」：改 relay.env、重建 nginx 站点、重启 nginx、测一遍再打印新链接；目标端口被占就拒绝；Docker 版不在 menu 里改端口（改 docker/.env 再 up -d）。
- v1.5：等待片改回深蓝底 + 频道名 + Loading...（有 DejaVu 字体时生成，没字体回落纯黑）；make-loading.sh 只在片不存在时生成，已预生成好的片重启/重装不再覆盖；修 loading_file 高清路匹配——先去 -fhd 再找片，不然 ch77-fhd/ch78-fhd 停台会播成 HOY 76 的片。
- v1.4：修空白重装实测里裸机一次没通过的两个 bug——rebuild-nginx.sh 的 listen 不再写死 8080，改读 relay.env 的 RELAY_PORT；install.sh 写完站点后 systemctl reload nginx（之前只 enable --now，nginx 已在跑时是空操作，站点从没加载）；文档补上 Docker 新装要先建 main token 再测、裸机改端口要先重建配置。
- v1.3：大清理——三个菜单合成一个 `menu.sh`（后端自动检测，三种部署通用）；镜像不再 COPY 中继代码，代码只有 `./relay` 挂载这一份，compose 改拉 GHCR 镜像；修了 entrypoint / make-loading / install.sh 里 `NF>=4` 读不到 3 列频道表的毛病、菜单里 `show_user_links` 只列 3 路的毛病、两个死函数。
- v1.2：删掉 resolve.py，变体地址直接按固定结构拼（ch76、ch78 后缀 5，ch77 后缀 4），不拉主列表、不解析。
- v1.1：频道表改成一行一个源（`频道id|显示名|主列表URL`），一个源自动出 720p 和 1080p 两路；修了按需守护重复拉起、菜单链接多一个 ch、Docker 菜单重启用宿主机 pkill 的问题。
- v1.0：第一版。通用 HLS 中继：频道由用户在 streams.conf 里定义，带 token 鉴权、按需拉流，Docker 和裸机两种部署。

## 许可证

MIT。
