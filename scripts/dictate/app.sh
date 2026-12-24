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

load() { sleep "$1"; echo "  这时候识别用的（CPU%，内存 KB）：$(ps -Ao pcpu,rss,comm | grep -E 'XPCServices/localspeechrecognition' | sort -rn | head -1 | awk '{print $1, $2}')"; }      # 听到一半看一眼
speak() { sleep "$1"; say -v Tingting "明天下午三点和田中开会。 [[slnc 1800]] 我想先把预算定下来，然后再给山田写邮件。"; }
three=zh_CN,ja_JP,en_US

echo "== 听麦克风，第一次"; press first & run Hear first --mic 2 --in zh_CN; asked hear
[ "${3:-}" = short ] && exit 0
echo "== 还没开始听就不要了"; run Hear cancel --cancel 0.03 --in $three
echo "== 让子进程去听，权限算谁的"; speak 7 & press spawn & run HardMic spawn --spawn --in zh_CN; asked hardmic
echo "== 只听中文，同时有另一路在录"; speak 4 & load 9 & run Hear both --mic 17 --in zh_CN --record "$shots/record.caf"
afinfo "$shots/record.caf" | grep -E 'duration'
afconvert -f WAVE -d LEI16@16000 -c 1 "$shots/record.caf" "$shots/record.wav" && run Hear recorded --file "$shots/record.wav" --in zh_CN
echo "== 停一秒到两秒就接着说，每句开头的字还在不在"
for how in zh_CN $three; do ( sleep 3; afplay sound/gaps.wav ) & run Hear "gaps-${how%%,*}${how##*_}" --mic 24 --in $how --quiet; done
turns() { sleep 4; say -v Tingting "明天下午三点和田中开会。 [[slnc 2000]] 我想先把预算定下来，然后再给山田写邮件。"; sleep 1.8; say -v Kyoko "明日の三時に田中さんと会います。 [[slnc 2000]] まず予算を決めてから、山田さんにメールを書きます。"; sleep 1.8; say -v Samantha "By the way, what do you think of the last plan? [[slnc 2000]] I want to settle the budget first."; }
echo "== 三种语言轮着说，不告诉它是哪种"
for i in 1; do turns & load 12 & run Hear "turns$i" --mic 42 --in $three --quiet; wait %% 2>/dev/null; sleep 3; done
echo "== 真人的，中日英各一句，再一句夹英文的"; ( sleep 3; afplay sound/human-all.wav ) & run Hear human-all --mic 36 --in $three --quiet
echo "== 听到一半，系统那边干活的进程没了"; speak 4 & ( sleep 8; sudo pkill -9 -x localspeechrecognition ) & run Hear killed --mic 14 --in $three --quiet
echo "== 给用户试的那个对照"; speak 5 & run Hear compare --compare $three --seconds 18
[ "${3:-}" = quick ] && exit 0
echo "== 真人的，夹着英文，十五段"; ( sleep 3; afplay sound/human-mix.wav ) & run Hear human-mix --mic 112 --in $three --quiet
echo "== 短句，两秒半一句"; ( sleep 3; afplay sound/short.wav ) & run Hear short --mic 58 --in $three --quiet
echo "== 说完就忘了关"; speak 4 & run Hear forgot --mic 80 --in $three --quiet
echo "== 一直没人说话"; run Hear silent --mic 80 --in $three
echo "== 听到一半麦克风没了"; speak 4 & ( sleep 8; sudo mv /Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver "$shots/"; sudo killall coreaudiod ) & run Hear gone --mic 14 --in $three --quiet
sleep 3; python3 -I "$(dirname "$0")/crash.py" "$shots"
