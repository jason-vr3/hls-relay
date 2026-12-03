#!/usr/bin/env python3
# 按需拉流守护：有人点开某个频道才启动它的 ffmpeg，没人看 IDLE_TIMEOUT 秒就停台。
# IDLE_TIMEOUT 从环境变量读（默认 120 秒），Docker 在 compose 的 environment 里传，
# 裸机在 /root/hls-relay/relay.env 里写，改完重启守护生效（菜单 4→8）。
# 频道不在代码里写死，从同目录的 streams.conf 读（一行一个源，一般出两路：
# <id> 是 720p，<id>-fhd 是 1080p；ViuTV 只有 1080p 那一路，没有 720p）。
# Docker 部署和裸机部署用的是同一份，路径都按脚本所在目录算。
import os, re, subprocess, time, threading, glob

APP_DIR = os.path.dirname(os.path.abspath(__file__))
STREAMS_CONF = os.path.join(APP_DIR, "streams.conf")
LOG = "/var/log/nginx/access.log"
WWW = "/var/www/html"
IDLE_TIMEOUT = int(os.environ.get("IDLE_TIMEOUT", "120"))  # 没人看这么多秒就停台，默认 120 秒
CHECK_INTERVAL = 10

def logmsg(msg):
    ts = time.strftime("%Y-%m-%d %H:%M:%S")
    line = f"[{ts}] {msg}\n"
    print(line, end="", flush=True)
    try:
        with open(os.path.join(APP_DIR, "ondemand.log"), "a") as f:
            f.write(line)
    except Exception:
        pass

def load_streams():
    # 返回 [(id, 名字, 主列表URL)]，跳过注释和空行。
    # 频道 id 只认小写字母、数字、短横线，其他的跳过并写日志。
    # 一个源只填一条主列表，一般输出两路：<id> 是 720p，<id>-fhd 是 1080p。
    # 例外：ViuTV 的源站只有 1080p（不转码），只出 <id>-fhd 这一路。
    out = []
    try:
        with open(STREAMS_CONF, "r", encoding="utf-8", errors="ignore") as f:
            for raw in f:
                line = raw.strip()
                if not line or line.startswith("#"):
                    continue
                parts = line.split("|")
                if len(parts) < 3:
                    logmsg(f"streams.conf 跳过坏行: {line}")
                    continue
                cid = parts[0].strip()
                if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", cid):
                    logmsg(f"streams.conf 跳过坏频道 id: {cid}")
                    continue
                out.append((cid, parts[1].strip(), parts[2].strip()))
    except FileNotFoundError:
        logmsg(f"找不到 {STREAMS_CONF}，先按 README 写好频道表再启动")
    return out

SOURCES = load_streams()
# 每个源展开成输出路：一般是两路（<id> 720p + <id>-fhd 1080p）；
# ViuTV 的主列表地址含 jdshipin，源站只有 1080p，只出 <id>-fhd 这一路。
STREAMS = []
NAMES = {}
for _cid, _name, _master in SOURCES:
    if "jdshipin" not in _master:
        STREAMS.append(_cid)
        NAMES[_cid] = f"{_name} (720p)"
    STREAMS.append(f"{_cid}-fhd")
    NAMES[f"{_cid}-fhd"] = f"{_name} (1080p)"
last_seen = {c: 0 for c in STREAMS}
# 正在拉起的频道：run-channel.sh 是 bash 套壳，ffmpeg 要 0.5-1 秒后才出现在
# pgrep 里；这段时间内又来一条同频道的请求，is_running 还是 False，
# 不记下来就会重复拉起（实测：6 路变 11 个 ffmpeg，两个进程写同一份分片）。
# 记下每次拉起的时间，15 秒内同一频道不再重复拉起；拉起失败的话 15 秒后
# 下一次请求会再试，不会一直卡住。
starting = {}

def _is_docker_pid(pid):
    # 容器里的 ffmpeg 在宿主机 /proc 里也能看到（cgroup 带 docker），但它归
    # 容器自己的守护管。裸机部署跑在宿主机上时，只能管宿主机自己的 ffmpeg，
    # 不能把容器里的同名进程也杀掉（2026-12-03 实测：容器改用 ch76/77/78
    # 做输出 id 后，宿主机守护按模式 pkill 会把容器的 ffmpeg 也杀掉）。
    # 容器里跑时只能看到容器自己的进程，cgroup 里没有 docker 字样，不影响。
    try:
        with open(f"/proc/{pid}/cgroup", "r") as f:
            return "docker" in f.read()
    except Exception:
        return False

def matching_pids(ch):
    # 返回本机自己的、输出路径匹配的 ffmpeg pid（去掉容器里的进程）。
    # 还要认准 comm 是 ffmpeg：不然任何命令行里带 /<频道>/index.m3u8 的进程
    #（比如正在跑这条测试命令的 ssh shell）都会被当成“频道在跑”，
    # start_ffmpeg 就会直接返回，频道永远拉不起来（2026-12-03 实测）。
    r = subprocess.run(["pgrep", "-f", f"/{ch}/index.m3u8"], capture_output=True, text=True)
    out = []
    for line in r.stdout.split():
        try:
            pid = int(line)
        except ValueError:
            continue
        if _is_docker_pid(pid):
            continue
        try:
            with open(f"/proc/{pid}/comm", "r") as f:
                if f.read().strip() != "ffmpeg":
                    continue
        except Exception:
            continue
        out.append(pid)
    return out

def is_running(ch):
    # 用输出播放列表路径做唯一标识：/<频道id>/index.m3u8。
    # 末尾的 / 保证 ch1 不会匹配到 ch10，短横线后的档位也不会串
    # （/<id>/index.m3u8 匹配不到 /<id>-hd/index.m3u8）。
    # 注意：只算本机自己的进程，容器里的同名进程不算（见 _is_docker_pid）。
    return bool(matching_pids(ch))

def loading_file(ch):
    # 停台时循环播的“正在加载”片：优先用本频道的；没有就用 loading_default.ts；
    # 再没有才用任意一个现成的；最后回本频道的名字（播放列表只写片名，播不了会 404，
    # ffmpeg 拉起后会覆盖成真列表）。
    # 高清路没有自己的片（只有 720p 的 loading_ch76.ts 这 3 个），先去掉 -fhd
    # 再找，不然 ch77-fhd/ch78-fhd 会 fallback 到排序第一个 loading_ch76.ts，
    # 停台时显示成 HOY 76（2026-12-03 实测：Docker 的 ch77-fhd 播放列表
    # 里就是 loading_ch76.ts）。
    base = ch[:-4] if ch.endswith("-fhd") else ch
    cand = os.path.join(WWW, "loading", f"loading_{base}.ts")
    if os.path.exists(cand):
        return f"loading_{base}.ts"
    default = os.path.join(WWW, "loading", "loading_default.ts")
    if os.path.exists(default):
        return "loading_default.ts"
    found = sorted(glob.glob(os.path.join(WWW, "loading", "loading_*.ts")))
    if found:
        return os.path.basename(found[0])
    return f"loading_{base}.ts"

def write_loading_playlist(ch):
    # 停台时把播放列表换成“正在加载”循环片，不留旧内容，避免跳 2 分钟前的画面。
    # 播放器会循环播加载片（4 秒），等 ffmpeg 拉起后它会覆盖成真列表，
    # 播放器下次轮询就切到直播。
    try:
        os.makedirs(os.path.join(WWW, ch), exist_ok=True)
        lines = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:4", "#EXT-X-MEDIA-SEQUENCE:0"]
        for _ in range(10):
            lines.append("#EXTINF:4.000000,")
            lines.append(f"../loading/{loading_file(ch)}")
        with open(os.path.join(WWW, ch, "index.m3u8"), "w") as f:
            f.write("\n".join(lines) + "\n")
    except Exception as e:
        logmsg(f"write loading playlist {ch} failed: {e}")

def start_ffmpeg(ch):
    now = time.time()
    if ch in starting and now - starting[ch] < 15:
        return
    if is_running(ch):
        return
    starting[ch] = now
    logmsg(f"start ffmpeg {ch} (on demand)")
    # 不删加载中播放列表：ffmpeg 就绪后会覆盖它，播放器下次轮询就切到直播
    logf = open(os.path.join(APP_DIR, f"{ch}.log"), "a")
    # 留住 Popen 对象：不留的话，ffmpeg 退出后会变成僵尸进程（父进程没人收），
    # 僵尸的命令行是空的，pgrep 就认不出它还“在跑”，守护会重复拉起。
    procs[ch] = subprocess.Popen([os.path.join(APP_DIR, "run-channel.sh"), ch],
                                 stdout=logf, stderr=subprocess.STDOUT,
                                 start_new_session=True, close_fds=True)

# 各频道拉起的 ffmpeg 进程对象（用来收僵尸，见 start_ffmpeg）。
procs = {}

def stop_ffmpeg(ch):
    pids = matching_pids(ch)
    if not pids:
        starting.pop(ch, None)
        return
    logmsg(f"stop ffmpeg {ch} (idle {IDLE_TIMEOUT}s, show loading slate)")
    # 按 pid 杀，只杀本机自己的；pkill -f 会连容器里的同名进程一起杀掉。
    for pid in pids:
        try:
            os.kill(pid, 15)
        except Exception:
            pass
    # 等 ffmpeg 彻底退出再换加载中播放列表
    for _ in range(20):
        if not is_running(ch):
            break
        time.sleep(0.5)
    else:
        for pid in matching_pids(ch):
            try:
                os.kill(pid, 9)
            except Exception:
                pass
        time.sleep(1)
    starting.pop(ch, None)
    # 删旧分片，换成加载中循环片
    for f in glob.glob(os.path.join(WWW, ch, "seg_*.ts")):
        try:
            os.remove(f)
        except Exception:
            pass
    write_loading_playlist(ch)

def watcher():
    while True:
        try:
            now = time.time()
            # 收已退出的 ffmpeg（僵尸进程）：poll 一下就收掉了，不收的话
            # pgrep 认不出僵尸，守护会以为频道没在跑而重复拉起。
            for ch, p in list(procs.items()):
                if p.poll() is not None:
                    procs.pop(ch, None)
            for ch in STREAMS:
                if is_running(ch) and last_seen[ch] == 0:
                    last_seen[ch] = now
            for ch in STREAMS:
                if is_running(ch) and last_seen[ch] > 0 and now - last_seen[ch] > IDLE_TIMEOUT:
                    stop_ffmpeg(ch)
            # 没在跑、又没有播放列表的频道（刚启动、或上游挂了 ffmpeg 没拉起来），
            # 先写一张“正在加载”播放列表：点播直接回 200 播等待片，而不是 404；
            # ffmpeg 就绪后会覆盖它（见 start_ffmpeg 注释），下次点播失败会再拉起。
            for ch in STREAMS:
                if not is_running(ch):
                    pl = os.path.join(WWW, ch, "index.m3u8")
                    if not os.path.exists(pl):
                        write_loading_playlist(ch)
            time.sleep(CHECK_INTERVAL)
        except Exception as e:
            logmsg(f"watcher error: {e}")
            time.sleep(CHECK_INTERVAL)

def tail_log():
    # Trigger on 200/206 (playing) OR 404 (playlist missing because ffmpeg stopped)
    # but only for tokenized paths: /<24-hex-token>/<频道id>/...  - scanners hitting
    # /<频道id>/ without token return 403 and do not match, so they never start ffmpeg.
    # 注意：播放器会用 Range 请求拿播放列表，返回的是 206 不是 200，必须也算上，不然按需永远不拉起
    pat = re.compile(r'"GET (/[a-f0-9]{24}/([A-Za-z0-9][A-Za-z0-9_-]*)/[^"]*?) HTTP[^"]*" (200|206|404)')
    f = None
    inode = None
    while True:
        try:
            if f is None:
                f = open(LOG, "r", errors="ignore")
                f.seek(0, os.SEEK_END)
                inode = os.fstat(f.fileno()).st_ino
            line = f.readline()
            if not line:
                try:
                    st = os.stat(LOG)
                    if st.st_ino != inode:
                        f.close(); f = None; continue
                except Exception:
                    pass
                time.sleep(0.5)
                continue
            m = pat.search(line)
            if not m:
                continue
            ch = m.group(2)
            if ch not in last_seen:
                continue
            last_seen[ch] = time.time()
            if not is_running(ch):
                start_ffmpeg(ch)
        except Exception as e:
            logmsg(f"tail error: {e}")
            time.sleep(1)
            try:
                if f: f.close()
            except Exception: pass
            f = None

if __name__ == "__main__":
    logmsg("hls-relay ondemand daemon started, idle_timeout=" + str(IDLE_TIMEOUT) + "s, streams=" + ",".join(STREAMS))
    t1 = threading.Thread(target=watcher, daemon=True)
    t1.start()
    tail_log()
