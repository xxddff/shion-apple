#!/bin/bash
# 用 open 打开小 App，按系统弹出来的“允许”，再往假麦克风里放声音。用法：app.sh <小 App 在哪> <截图和日志放哪> [short]
# short：只看权限。不然还要 sound/ 里的声音。
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; shots=$(cd "$2" && pwd)
sudo log stream --info --debug --style compact --predicate 'subsystem == "com.apple.TCC"' > "$shots/tcc.log" 2>&1 & sleep 2

press() {                                                           # 等系统的询问框，截图，按“允许”。press <截图名>
  for _ in $(seq 60); do
    found=$(osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to get {name of every button, value of every static text} of window 1' 2>/dev/null)
    if [ -n "$found" ]; then
      echo "询问框：$found"; screencapture -x "$shots/$1.png"
      osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' > /dev/null 2>&1; return
    fi
    sleep 0.5
  done
  echo "半分钟没见到询问框"; screencapture -x "$shots/$1-none.png"
}
run() {                                                             # run <App> <输出名> <参数…>
  local app=$1 name=$2; shift 2
  open -n -W --stdout "$shots/$name.txt" --stderr "$shots/$name.err" "$out/$app.app" --args "$@"
  sed "s/^/[${name}] /" "$shots/$name.txt"; [ ! -s "$shots/$name.err" ] || sed "s/^/[${name}!] /" "$shots/$name.err" | head -5
}
asked() {                                                           # 这个包名的 App 问过哪几项，弹过几次框
  local mine; mine=$(grep -E "org.example.$1([^a-z]|$)" "$shots/tcc.log")
  for s in $(echo "$mine" | grep 'Handling access request to' | grep -oE 'kTCCService[A-Za-z]+' | sort -u); do
    echo "  ${s}：查过 $(echo "$mine" | grep -c "Handling access request to ${s},") 次，弹框 $(echo "$mine" | grep 'AUTHREQ_PROMPTING' | grep -c "$s") 次"
  done
}

load() { sleep "$1"; echo "  这时候的占用（CPU%，内存 KB）："; ps -Ao pcpu,rss,comm | grep -iE 'speech|MacOS/Hear' | grep -v grep; }      # 听到一半看一眼
echo "== 听麦克风，第一次"; press first & run Hear first --mic 2 --in zh_CN; asked hear
[ "${3:-}" = short ] && exit 0
three=zh_CN,ja_JP,en_US
echo "== 还没开始听就不要了"; run Hear cancel --cancel 0.03 --in $three
echo "== 三种语言轮着说，不告诉它是哪种"
( sleep 4; say -v Tingting "明天下午三点和田中开会。 [[slnc 1800]] 我想先把预算定下来，然后再给山田写邮件。"; sleep 1.6; say -v Kyoko "明日の三時に田中さんと会います。 [[slnc 1800]] まず予算を決めてから、山田さんにメールを書きます。"; sleep 1.6; say -v Samantha "By the way, what do you think of the last plan? [[slnc 1800]] I want to settle the budget first." ) &
load 12 & run Hear turns --mic 38 --in $three
for f in human-all:36 human-zh:46 human-ja:34 human-en:34 short:62 human-mix:112; do
  echo "== ${f%%:*}，三种一起听"; ( sleep 3; afplay "sound/${f%%:*}.wav" ) & run Hear "${f%%:*}" --mic "${f##*:}" --in $three --quiet
done
load 20 & echo "== human-mix，只听中文"; ( sleep 3; afplay sound/human-mix.wav ) & run Hear mix-zh --mic 112 --in zh_CN --quiet
echo "== 新旧两种识别比一比"; ( sleep 5; say -v Tingting "明天下午三点和田中开会。 [[slnc 1800]] 我想先把预算定下来，然后再给山田写邮件。" ) & run Hear compare --compare $three --seconds 16
