#!/bin/bash
# 用正式的 Recorder 在真 Mac 上录，一种情形一段。用法：e2e.sh <情形…>        环境变量 APP：RecordTry.app，PLAYER：放声音的小程序，OUT：结果放哪
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$OUT"; id=org.example.RecordTry
[ -x "$APP/Contents/MacOS/RecordTry" ] || { echo "没有 $APP"; exit 1; }
for n in 1 2 3; do [ -f "$OUT/noise$n.wav" ] || python3 "$here/noise.py" "$OUT/noise$n.wav" $n 75; done

run() {                                                                 # run <名字> <步骤>：打开应用，有询问就答应，直到走完
  local name=$1; log=$OUT/$name.txt; folder=${FOLDER:-$OUT/$name}; : > "$log"; seen=
  open -n "$APP" --args -log "$log" -folder "$folder" -steps "$2"
  for i in $(seq "${LIMIT:-150}"); do
    sleep 1; grep -q '  完$' "$log" && break
    [ $i -lt 5 ] || pgrep -x RecordTry > /dev/null || { echo "应用自己没了"; break; }
    [ $i -gt 12 ] || { new=$(osascript -l JavaScript "$here/prompt.js" look 2>&1); [ -z "$new" ] || [ "$new" = "$seen" ] || { seen=$new; echo "弹出：$new"; screencapture -x "$OUT/$name-$i.png"; osascript -l JavaScript "$here/prompt.js" allow | tail -1; }; }
    [ -z "${AT:-}" ] || [ $i -ne "$AT" ] || eval "$DO"
  done
  cat "$log"
}
other() { "$PLAYER" "$OUT/noise2.wav" - "${1:-1}" > "$OUT/$2-other.txt" & }        # 别的程序放的声音

for scene in "$@"; do
  echo "################ $scene"
  case $scene in
  both)       other 6 both
              run both "mic:BlackHole 2ch,start:microphone+computer,wait:2,play:$OUT/noise1.wav:BlackHole 2ch,wait:20,off:microphone,wait:5,on:microphone,wait:15,off:computer,wait:4,on:computer,wait:15,stop,find";;
  drift)      other 8 drift                                            # 麦克风的时钟快百分之一，60 秒差出 0.6 秒
              run drift "clock:BlackHole 2ch:1,mic:BlackHole 2ch,start:microphone+computer,wait:2,play:$OUT/noise1.wav:BlackHole 2ch,wait:62,stop,clock:BlackHole 2ch:0.5";;
  screen)     afplay "$OUT/noise2.wav" &                                # 屏幕黑了还录不录
              AT=8 DO='sudo pmset displaysleepnow; echo 屏幕关了' run screen "start:computer,wait:25,stop"; caffeinate -u -t 1;;
  speech)     say -o "$OUT/me.wav" --data-format=LEI16@48000 "I think we should move the meeting to Friday, because the room is taken on Thursday afternoon."
              say -o "$OUT/them.wav" --data-format=LEI16@48000 "That works for me. Please send the slides to everyone before Thursday, and bring two printed copies."
              { sleep 9; "$PLAYER" "$OUT/them.wav" - 0.5; } > "$OUT/speech-other.txt" &
              run speech "mic:BlackHole 2ch,start:microphone+computer,wait:1,play:$OUT/me.wav:BlackHole 2ch,wait:16,play:$OUT/me.wav:BlackHole 2ch,wait:8,stop";;
  rate)       SwitchAudioSource -s "BlackHole 2ch" > /dev/null; afplay "$OUT/noise2.wav" &                        # 麦克风录着录着换采样率
              run rate "mic:BlackHole 2ch,start:microphone,wait:9,rate:BlackHole 2ch:44100,wait:9,rate:BlackHole 2ch:96000,wait:9,rate:BlackHole 2ch:48000,wait:6,stop"
              SwitchAudioSource -s "Apple Virtual Sound Device" > /dev/null;;
  quiet)      ffmpeg -v error -f lavfi -i anullsrc=r=48000:cl=stereo -t 60 "$OUT/zero.wav" -y 2> /dev/null || python3 -c "import wave;f=wave.open('$OUT/zero.wav','wb');f.setnchannels(2);f.setsampwidth(2);f.setframerate(48000);f.writeframes(bytes(48000*4*60))"
              afplay "$OUT/zero.wav" & { sleep 32; "$PLAYER" "$OUT/noise2.wav" - 0.5; } > "$OUT/quiet-other.txt" &      # 有程序在放，放的是死静：该自己重开几次，之后有声音了照样录到
              run quiet "start:computer,wait:45,stop";;
  switch)     # 换麦克风。两个假麦克风里各有各的声音，都由别的程序放，换来换去它们不停
              "$PLAYER" "$OUT/noise1.wav" "BlackHole 2ch" 1 > "$OUT/switch-2ch.txt" & "$PLAYER" "$OUT/noise3.wav" "BlackHole 16ch" 1 > "$OUT/switch-16ch.txt" &
              run switch "mic:BlackHole 2ch,start:microphone,wait:8,mic:BlackHole 16ch,wait:8,mic:BlackHole 2ch,wait:8,stop";;
  ask)        # 麦克风录着，中途第一次开电脑的声音，权限的询问晾 8 秒：麦克风不能断，文件要照样长
              tccutil reset AudioCapture $id > /dev/null; "$PLAYER" "$OUT/noise1.wav" "BlackHole 2ch" 1 > "$OUT/ask-mic.txt" &
              log=$OUT/ask.txt; : > "$log"; seen=; open -n "$APP" --args -log "$log" -folder "$OUT/ask" -steps "mic:BlackHole 2ch,start:microphone,wait:4,on:computer,wait:20,stop"
              for i in $(seq 40); do sleep 1; grep -q '  完$' "$log" && break
                [ -n "$seen" ] || { seen=$(osascript -l JavaScript "$here/prompt.js" look); [ -z "$seen" ] || { echo "弹出：$seen"; ls -l "$OUT/ask" | grep m4a; sleep 8; ls -l "$OUT/ask" | grep m4a; osascript -l JavaScript "$here/prompt.js" allow | tail -1; }; }
              done; cat "$log";;
  unplug)     # 正在用的麦克风整个没了：拔掉驱动，系统的声音服务也跟着重启
              "$PLAYER" "$OUT/noise1.wav" "BlackHole 2ch" 1 > "$OUT/unplug-2ch.txt" &
              AT=10 DO='sudo mv /Library/Audio/Plug-Ins/HAL/BlackHole16ch.driver /tmp/; sudo killall coreaudiod; echo 拔掉了; sleep 3; SwitchAudioSource -t input -s "BlackHole 2ch"; "$PLAYER" "$OUT/noise3.wav" "BlackHole 2ch" 0.5 > "$OUT/unplug-after.txt" &' run unplug "mic:BlackHole 16ch,start:microphone,wait:28,stop";;
  speaker)    # 换喇叭。换过去的那个是回环的，左边听得到喇叭里真放出来的，右边是我们从系统里收到的，正好对照
              afplay "$OUT/noise2.wav" &
              run speaker "mic:BlackHole 2ch,start:microphone+computer,wait:8,speaker:BlackHole 2ch,wait:8,speaker:Apple Virtual,wait:8,stop";;
  kill)       other 3 kill
              LIMIT=22 run kill "mic:BlackHole 2ch,play:$OUT/noise1.wav:BlackHole 2ch,start:microphone+computer,wait:90"
              python3 -c 'import time; print("强行结束的时刻 %.3f" % time.clock_gettime(time.CLOCK_UPTIME_RAW))'; pkill -9 -x RecordTry; sleep 1
              ls -l "$OUT/kill"; FOLDER=$OUT/kill run kill-after "find,find";;
  coreaudiod) other 3 coreaudiod
              AT=12 DO='sudo killall coreaudiod; echo 重启了系统的声音服务; sleep 5; "$PLAYER" "$OUT/noise3.wav" - 0.5 > "$OUT/coreaudiod-after.txt" &' run coreaudiod "mic:BlackHole 2ch,start:microphone+computer,wait:35,stop";;
  pauses)     # 响一秒停两秒多，停的长短正好撞上重新接的那一下：每次响都要完整的一秒
              python3 "$here/noise.py" "$OUT/noise-pauses.wav" 2 75 1 2.05 2.15 2.25 2.35 2.45; "$PLAYER" "$OUT/noise-pauses.wav" - 2 > "$OUT/pauses-other.txt" &
              run pauses "start:computer,wait:76,stop";;
  steady)     # 两路一起录 40 秒，中间什么都不动：声音的位置跳不跳
              other 1 steady; run steady "mic:BlackHole 2ch,start:microphone+computer,wait:2,play:$OUT/noise1.wav:BlackHole 2ch,wait:38,stop" | grep -v ' 静了 0 秒 ｜麦克风的时钟';;
  long)       # 录久一点，中间几次把机器压满（EASY=1 不压），看会不会突然全是死静，自己好不好得了。别的程序一直在放
              python3 "$here/noise.py" "$OUT/noise-long.wav" 2 "${LONG:-480}"; "$PLAYER" "$OUT/noise-long.wav" - 1 > "$OUT/long-other.txt" &
              { [ -n "${EASY:-}" ] || while sleep 25; do for i in $(seq 12); do yes > /dev/null & done; sleep 3; pkill -x yes; done; } & busy=$!
              LIMIT=$((${LONG:-480} + 30)) run long "start:computer,wait:${LONG:-480},stop" | grep -v ' 静了 0 秒 ｜麦克风的时钟'; kill $busy 2> /dev/null; pkill -x yes;;
  many)       other 1 many                                              # 一直有声音在放，反复开关
              run many "start,wait:2,many:55,wait:1,stop";;
  load)       other 2 load
              run load "mic:BlackHole 2ch,play:$OUT/noise1.wav:BlackHole 2ch,start:microphone+computer,wait:70,stop" &
              sleep 15; screencapture -x "$OUT/recording.png"; pid=$(pgrep -nx RecordTry); for i in 1 2 3 4 5; do ps -o %cpu=,rss=,time= -p "$pid"; footprint -p "$pid" 2> /dev/null | grep -m1 -i footprint; sleep 10; done; wait %2 2> /dev/null; wait;;
  esac
  pkill -x Player; pkill afplay; sleep 1
done
exit 0
