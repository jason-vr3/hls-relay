#!/usr/bin/env python3
# 按需拉流守护：有人点开某个频道才启动它的 ffmpeg，没人看 120 秒就停台。
# 频道不在代码里写死，从同目录的 streams.conf 读（一行一个源，出两路：
# <id> 是 720p，<id>-fhd 是 1080p）。
# Docker 部署和裸机部署用的是同一份，路径都按脚本所在目录算。
import os, re, subprocess, time, threading, glob

APP_DIR = os.path.dirname(os.path.abspath(__file__))
STREAMS_CONF = os.path.join(APP_DIR, "streams.conf")
LOG = "/var/log/nginx/access.log"
WWW = "/var/www/html"
IDLE_TIMEOUT = 120  # 2 min no request -> stop ffmpeg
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
    # 一个源只填一条主列表，输出两路：<id> 是 720p，<id>-fhd 是 1080p。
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
# 3 个源展开成 6 路输出：ch76 -> 720p，ch76-fhd -> 1080p。
STREAMS = []
NAMES = {}
for _cid, _name, _master in SOURCES:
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

def is_running(ch):
    # 用输出播放列表路径做唯一标识：/<频道id>/index.m3u8。
    # 末尾的 / 保证 ch1 不会匹配到 ch10，短横线后的档位也不会串
    # （/<id>/index.m3u8 匹配不到 /<id>-hd/index.m3u8）。
    r = subprocess.run(["pgrep", "-f", f"/{ch}/index.m3u8"], capture_output=True, text=True)
    return bool(r.stdout.strip())

def loading_file(ch):
    # 停台时循环播的“正在加载”片：优先用本频道的；没有就用任意一个现成的；
    # 再没有就回本频道的名字（播放列表只写片名，播不了会 404，
    # ffmpeg 拉起后会覆盖成真列表）。
    cand = os.path.join(WWW, "loading", f"loading_{ch}.ts")
    if os.path.exists(cand):
        return f"loading_{ch}.ts"
    found = sorted(glob.glob(os.path.join(WWW, "loading", "loading_*.ts")))
    if found:
        return os.path.basename(found[0])
    return f"loading_{ch}.ts"

def write_loading_playlist(ch):
    # 停台时把播放列表换成“正在加载”循环片，不留旧内容，避免跳 2 分钟前的画面。
    # 播放器会循环播加载片（4 秒），等 ffmpeg 拉起后它会覆盖成真列表，
    # 播放器下次轮询就切到直播。
    try:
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
    subprocess.Popen([os.path.join(APP_DIR, "run-channel.sh"), ch],
                     stdout=logf, stderr=subprocess.STDOUT,
                     start_new_session=True, close_fds=True)

def stop_ffmpeg(ch):
    if not is_running(ch):
        starting.pop(ch, None)
        return
    logmsg(f"stop ffmpeg {ch} (idle {IDLE_TIMEOUT}s, show loading slate)")
    subprocess.run(["pkill", "-f", f"/{ch}/index.m3u8"])
    # 等 ffmpeg 彻底退出再换加载中播放列表
    for _ in range(20):
        if not is_running(ch):
            break
        time.sleep(0.5)
    else:
        subprocess.run(["pkill", "-9", "-f", f"/{ch}/index.m3u8"])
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
            for ch in STREAMS:
                if is_running(ch) and last_seen[ch] == 0:
                    last_seen[ch] = now
            for ch in STREAMS:
                if is_running(ch) and last_seen[ch] > 0 and now - last_seen[ch] > IDLE_TIMEOUT:
                    stop_ffmpeg(ch)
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
    logmsg("hls-relay ondemand daemon started, idle_timeout=120s, streams=" + ",".join(STREAMS))
    t1 = threading.Thread(target=watcher, daemon=True)
    t1.start()
    tail_log()
