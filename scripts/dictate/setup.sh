#!/bin/bash
# 备好识别资源和假麦克风。用法：setup.sh <小 App 在哪> [voices]；voices：再取真人的声音，接好两句两句挤在一起的。
set -eo pipefail
out=$1; tar -xzf "$out/out.tgz" -C "$out"; mkdir -p shots sound
for locale in zh_CN ja_JP en_US; do LIMIT=400 "$out/probe" assets dictation $locale | grep -E '下载|status 后' || true; done
if [ "${2:-}" = voices ]; then
  python3 -I scripts/dictate/human.py human
  for f in human/*.raw.wav; do n=$(basename "$f" .raw.wav); afconvert -f WAVE -d LEI16@16000 -c 1 "$f" "human/$n.wav"; done
  python3 -I scripts/dictate/mixes.py human mixes; cp mixes.tsv shots/
fi
HOMEBREW_NO_AUTO_UPDATE=1 brew install --cask blackhole-2ch > /dev/null 2>&1 || true
sudo killall coreaudiod || true; sleep 3
"$out/probe" input BlackHole; "$out/probe" output BlackHole
