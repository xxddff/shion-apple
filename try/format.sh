#!/bin/bash
# 每种格式同时写 12 秒多，kill -9，看还剩多少；再正常收尾一份作对照。结果放进 $OUT
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$OUT/killed" "$OUT/closed"
swiftc -O -swift-version 5 "$here/format.swift" -o "$OUT/format" || exit 1
all="caf-aac.caf caf-pcm.caf wav.wav m4a.m4a adts.aac flac.flac caf-opus.caf ogg-opus.ogg m4a-frag.m4a mp4-frag.mp4 mov-frag.mov mp4-seg.mp4"
cd "$OUT/killed"; for f in $all; do "$OUT/format" write "${f%.*}" "$f" & done
sleep 13.4; kill -9 $(jobs -p) 2> /dev/null; wait 2> /dev/null
echo "######## 强行结束"; ls -l; "$OUT/format" check $(ls $all 2> /dev/null)
cd "$OUT/closed"; for f in $all; do "$OUT/format" write "${f%.*}" "$f" 13 fast & done; wait
echo "######## 正常收尾"; "$OUT/format" check $(ls $all 2> /dev/null)
if command -v ffmpeg > /dev/null; then
  for d in killed closed; do echo "######## ffmpeg 看 $d"; cd "$OUT/$d"
    for f in $(ls $all 2> /dev/null); do
      echo "■ $f 写着 $(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f" 2>&1 | head -1)，解出 $(ffmpeg -nostdin -v error -i "$f" -f s16le -ac 1 -ar 1000 - 2> "$f.err" | wc -c | awk '{printf "%.2f", $1/2000}') 秒 $(head -c 160 "$f.err" | tr '\n' ' ')"
    done; done
fi
