#!/bin/bash
# 用 open 打开小 App，按系统弹出来的“允许”，再往假麦克风里放声音。用法：app.sh <小 App 在哪> <截图和日志放哪>
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; shots=$(cd "$2" && pwd)
sudo log stream --info --debug --style compact --predicate 'subsystem == "com.apple.TCC"' > "$shots/tcc.log" 2>&1 & sleep 2

press() {                                                           # 等系统的询问框，截图，按“允许”。press <截图名>
  for _ in $(seq 60); do
    for process in UserNotificationCenter universalAccessAuthWarn "Notification Center" SystemUIServer; do
      found=$(osascript -e "tell application \"System Events\" to tell process \"$process\" to get {name of every button, value of every static text} of window 1" 2>/dev/null) || continue
      [ -n "$found" ] || continue
      echo "询问框（${process}）：$found"; screencapture -x "$shots/$1.png"
      osascript -e "tell application \"System Events\" to tell process \"$process\" to click button \"Allow\" of window 1" 2>&1 | head -2
      return
    done
    sleep 0.5
  done
  echo "半分钟没见到询问框"; screencapture -x "$shots/$1-none.png"
}
run() {                                                             # run <App> <输出名> <参数…>
  local app=$1 name=$2; shift 2
  open -n -W --stdout "$shots/$name.txt" --stderr "$shots/$name.err" "$out/$app.app" --args "$@"
}
speak() { sleep "$1"; say -v Tingting -a "BlackHole 2ch" "明天下午三点和田中开会。 [[slnc 1200]] 我想先把预算定下来，然后再给山田写邮件。"; }

say -v Tingting -o "$shots/zh.wav" --data-format=LEI16@16000 "明天下午三点和田中开会，讨论一下预算。"

echo "== 只认文件，不碰麦克风"; run Hear file --file "$shots/zh.wav" --in zh_CN; cat "$shots/file.txt"
grep -E 'org.example.hear' "$shots/tcc.log" | grep -oE 'kTCCService[A-Za-z]+' | sort | uniq -c

echo "== 听麦克风，第一次"; press first & run Hear first --mic 3 --in zh_CN; cat "$shots/first.txt"
echo "== 听麦克风，声音放进假麦克风"; speak 6 & run Hear second --mic 16 --in zh_CN; cat "$shots/second.txt"
echo "== 同时有另一路在录"; speak 6 & run Hear both --mic 16 --in zh_CN --record "$shots/record.caf"; cat "$shots/both.txt"
afinfo "$shots/record.caf" | grep -E 'duration|format'

echo "== 强化运行时，没给 entitlement"; press hard & run Hard hard --mic 3 --in zh_CN; cat "$shots/hard.txt"
echo "== 强化运行时，给了"; press hardmic & run HardMic hardmic --mic 3 --in zh_CN; cat "$shots/hardmic.txt"

echo "== TCC 里和这几个 App 有关的"
for id in hear hard hardmic; do echo "-- $id"; grep -E "org.example.$id([^a-z]|$)" "$shots/tcc.log" | grep -oE 'kTCCService[A-Za-z]+' | sort | uniq -c; done
grep -iE 'entitlement|prompting|AUTHREQ_RESULT' "$shots/tcc.log" | grep -iE 'org.example|audio-input' | cut -c1-420 | head -40
