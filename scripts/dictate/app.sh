#!/bin/bash
# 用 open 打开小 App，按系统弹出来的“允许”，再往假麦克风里放声音。用法：app.sh <小 App 在哪> <截图和日志放哪>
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
speak() { sleep "$1"; say -v Tingting -a "BlackHole 2ch" "明天下午三点和田中开会。 [[slnc 1500]] 我想先把预算定下来，然后再给山田写邮件。"; }
asked() {                                                           # 这个包名的 App 问过哪几项，弹过几次框
  local mine; mine=$(grep -E "org.example.$1([^a-z]|$)" "$shots/tcc.log")
  for s in $(echo "$mine" | grep 'Handling access request to' | grep -oE 'kTCCService[A-Za-z]+' | sort -u); do
    echo "  ${s}：查过 $(echo "$mine" | grep -c "Handling access request to ${s},") 次，弹框 $(echo "$mine" | grep 'AUTHREQ_PROMPTING' | grep -c "$s") 次"
  done
}

say -v Tingting -o "$shots/zh.wav" --data-format=LEI16@16000 "明天下午三点和田中开会，讨论一下预算。"
echo "== 只认文件，不碰麦克风"; run Hear file --file "$shots/zh.wav" --in zh_CN; asked hear
echo "== 听麦克风，第一次"; press first & run Hear first --mic 2 --in zh_CN; asked hear
[ "${3:-}" = short ] && exit 0
echo "== 听麦克风，声音放进假麦克风"; speak 5 & run Hear second --mic 16 --in zh_CN
echo "== 同时有另一路在录"; speak 5 & run Hear both --mic 16 --in zh_CN --record "$shots/record.caf"
afinfo "$shots/record.caf" | grep -E 'duration|format'
afconvert -f WAVE -d LEI16@16000 -c 1 "$shots/record.caf" "$shots/record.wav" && run Hear recorded --file "$shots/record.wav" --in zh_CN
echo "== 两个 App 同时听"; speak 6 & run Hear one --mic 14 --in zh_CN & run Hear two --mic 14 --in zh_CN; sleep 4
echo "== 说完就忘了关"; speak 5 & run Hear forgot --mic 80 --in zh_CN
echo "== 一直没人说话"; run Hear silent --mic 80 --in zh_CN
echo "== 听到一半换了默认麦克风"; speak 5 & ( sleep 8; "$out/probe" input "Null Audio" ) & run Hear switched --mic 14 --in zh_CN; "$out/probe" input BlackHole
echo "== 听到一半声音服务没了"; speak 5 & ( sleep 8; sudo killall coreaudiod ) & run Hear killed --mic 14 --in zh_CN; "$out/probe" input BlackHole
echo "== 听到一半麦克风没了"; speak 5 & ( sleep 8; sudo mv /Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver "$shots/"; sudo killall coreaudiod ) & run Hear gone --mic 14 --in zh_CN
