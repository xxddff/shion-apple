#!/bin/bash
# 打开小应用走几步，看系统问了什么，替用户点一个，再看拿到了什么声音。
# 用法：ask.sh <名字> <allow|deny|look> <步骤> [先放几秒别的声音]        结果放进 $OUT
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); name=$1 answer=$2 steps=$3 sound=${4:-60}
mkdir -p "$OUT"; log=$OUT/$name.txt; : > "$log"
echo "######## ${name}（${answer}）：$steps"
/usr/bin/log stream --style compact --info --debug --predicate 'subsystem == "com.apple.TCC"' > "$OUT/$name-tcc.log" 2>&1 & stream=$!
sleep 2
[ "$sound" = 0 ] || afplay -t "$sound" "$OUT/tone.wav" & 
open -n "$APP" --args -log "$log" -steps "$steps" -sound "$OUT/voice.wav"
answered=
for i in $(seq 90); do
  sleep 1
  seen=$(osascript -l JavaScript "$here/prompt.js" look 2>&1)
  if [ -n "$seen" ] && [ "$seen" != "$answered" ]; then
    echo "[$i 秒] 弹出：$seen"; screencapture -x "$OUT/$name-$i.png"; sleep 2
    osascript -l JavaScript "$here/prompt.js" "$answer" 2>&1 | tail -1; answered=$seen
  fi
  grep -q '  完$' "$log" && break
done
pkill -x Probe; pkill afplay; kill $stream
cat "$log"
echo "--- TCC 问了哪几项"
grep -E 'org.example.RecordProbe|Probe' "$OUT/$name-tcc.log" | grep -oE '(AUTHREQ_[A-Z_]+|service="?kTCCService[A-Za-z]+"?|kTCCService[A-Za-z]+|authValue=[0-9]+|authReason=[0-9]+)' | sort | uniq -c | sort -rn | head -20
