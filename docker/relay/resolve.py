#!/usr/bin/env python3
# 解析主列表，找出指定清晰度的视频轨和默认音频轨。
# 用法：resolve.py <主列表URL> <720p|1080p>
# 输出两行：第一行视频轨 URL，第二行音频轨 URL（没有音频轨时为空行）。
# 一个台只有一个主列表（index-fhd.m3u8），里面分轨：
#   1920x1080 视频、1280x720 视频、默认音频 A1（还有 A2/A3 备用，不用）。
# 用户只要填主列表地址，不用知道里面各轨的地址。
# 只用标准库，容器里和裸机上都能跑。
import re
import sys
import urllib.request
from urllib.parse import urljoin

RESOLUTIONS = {"720p": (1280, 720), "1080p": (1920, 1080)}


def parse_attrs(line):
    # 把 #EXT-X-STREAM-INF:... 或 #EXT-X-MEDIA:... 后面的 k=v 串解析成 dict。
    # 值可能是带引号的（"program_audio"），也可能不带（1280x720）。
    attrs = {}
    for m in re.finditer(r'([A-Z-]+)=("[^"]*"|[^,]*)', line):
        attrs[m.group(1)] = m.group(2).strip('"')
    return attrs


def main():
    if len(sys.argv) != 3 or sys.argv[2] not in RESOLUTIONS:
        print("用法: resolve.py <主列表URL> <720p|1080p>", file=sys.stderr)
        return 1
    master_url, quality = sys.argv[1], sys.argv[2]
    want_w, want_h = RESOLUTIONS[quality]
    try:
        req = urllib.request.Request(master_url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            text = resp.read().decode("utf-8", errors="ignore")
    except Exception as e:
        print(f"拉不到主列表 {master_url}: {e}", file=sys.stderr)
        return 1
    lines = [ln.strip() for ln in text.splitlines()]
    video_uri = None
    audio_group = None
    audios = []  # (group_id, is_default, uri)
    for i, line in enumerate(lines):
        if line.startswith("#EXT-X-STREAM-INF:"):
            attrs = parse_attrs(line)
            res = attrs.get("RESOLUTION", "")
            m = re.fullmatch(r"(\d+)x(\d+)", res)
            if m and int(m.group(1)) == want_w and int(m.group(2)) == want_h:
                if i + 1 < len(lines) and lines[i + 1] and not lines[i + 1].startswith("#"):
                    video_uri = lines[i + 1]
                    audio_group = attrs.get("AUDIO")
        elif line.startswith("#EXT-X-MEDIA:"):
            attrs = parse_attrs(line)
            if attrs.get("TYPE") == "AUDIO" and attrs.get("URI"):
                audios.append((attrs.get("GROUP-ID", ""),
                               attrs.get("DEFAULT", "NO") == "YES",
                               attrs["URI"]))
    if not video_uri:
        print(f"主列表里没有 {quality} 的视频轨: {master_url}", file=sys.stderr)
        return 1
    audio_uri = ""
    # 先找同组又默认的音频，再找任意默认的，最后找第一个音频轨。
    for group, is_default, uri in audios:
        if group == audio_group and is_default:
            audio_uri = uri
            break
    if not audio_uri:
        for group, is_default, uri in audios:
            if is_default:
                audio_uri = uri
                break
    if not audio_uri and audios:
        audio_uri = audios[0][2]
    print(urljoin(master_url, video_uri))
    print(urljoin(master_url, audio_uri) if audio_uri else "")
    return 0


if __name__ == "__main__":
    sys.exit(main())
