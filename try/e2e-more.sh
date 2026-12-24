#!/bin/bash
# 断电、磁盘满、加固过的签名、三种语言的询问、过了一个月。用法：e2e-more.sh <情形…>，环境变量同 e2e.sh，另要 PROBE：Probe.app
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$OUT"; id=org.example.RecordTry
[ -f "$OUT/noise2.wav" ] || python3 "$here/noise.py" "$OUT/noise2.wav" 2 75
prompt() { osascript -l JavaScript "$here/prompt.js" "$1"; }
start() { : > "$OUT/$1.txt"; open -n "${3:-$APP}" --args -log "$OUT/$1.txt" -folder "${FOLDER:-$OUT/$1}" -steps "$2"; }
until_done() { for _ in $(seq "${2:-60}"); do sleep 1; grep -q '  完$' "$OUT/$1.txt" && break; done; cat "$OUT/$1.txt"; }

for scene in "$@"; do
  echo "################ $scene"
  case $scene in
  cut)                                                                  # 录到一半把整块磁盘冻住抄一份，就是断电那一刻盘上有的
    hdiutil create -quiet -size 100m -fs APFS -volname Cut "$OUT/cut.dmg"; hdiutil attach -quiet "$OUT/cut.dmg"
    FOLDER=/Volumes/Cut/drafts start cut "start:microphone+computer,wait:60"
    for i in $(seq 6); do sleep 1; prompt allow; done
    for part in 1 2 3; do sleep 9; cp -c "$OUT/cut.dmg" "$OUT/cut-$part.dmg"; echo "第 $part 次冻住：$(tail -1 "$OUT/cut.txt" | cut -c1-60)"; done
    pkill -9 -x RecordTry; sleep 1; hdiutil detach -quiet -force /Volumes/Cut
    for part in 1 2 3; do
      hdiutil attach -quiet "$OUT/cut-$part.dmg" && ls -l /Volumes/Cut/drafts
      FOLDER=/Volumes/Cut/drafts start cut-find-$part find; until_done cut-find-$part; hdiutil detach -quiet -force /Volumes/Cut
    done;;
  full)                                                                 # 磁盘快满了
    hdiutil create -quiet -size 30m -fs HFS+ -volname Full "$OUT/full.dmg"; hdiutil attach -quiet "$OUT/full.dmg"
    free=$(df -k /Volumes/Full | awk 'END{print $4}'); dd if=/dev/zero of=/Volumes/Full/big bs=1k count=$((free - 260)) 2> /dev/null; df -k /Volumes/Full | tail -1
    afplay "$OUT/noise2.wav" & "$PLAYER" "$OUT/noise2.wav" "BlackHole 2ch" 1 > /dev/null &
    FOLDER=/Volumes/Full/drafts start full "mic:BlackHole 2ch,start:microphone+computer,wait:50,stop,find"
    for i in $(seq 6); do sleep 1; prompt allow; done; until_done full; ls -l /Volumes/Full/drafts; cp -R /Volumes/Full/drafts "$OUT/full"; pkill afplay; pkill -x Player; hdiutil detach -quiet -force /Volumes/Full;;
  runtime)                                                              # 公证要求的加固运行时：没写、写了麦克风那一条
    cat > "$OUT/audio.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
PLIST
    for kind in without with; do
      mkdir -p "$OUT/$kind"; cp -R "$APP" "$OUT/$kind/"; copy=$OUT/$kind/$(basename "$APP")
      if [ $kind = with ]; then codesign --force --options runtime --entitlements "$OUT/audio.entitlements" --sign - "$copy"; else codesign --force --options runtime --sign - "$copy"; fi
      codesign -dv --entitlements - "$copy" 2>&1 | grep -E 'flags|audio-input'
      tccutil reset All $id > /dev/null; afplay "$OUT/noise2.wav" & start runtime-$kind "start:microphone+computer,wait:12,stop" "$copy"
      for i in $(seq 8); do sleep 1; seen=$(prompt look); [ -z "$seen" ] || { echo "弹出：$seen"; prompt allow | tail -1; }; done
      until_done runtime-$kind; pkill afplay
    done;;
  language)                                                             # 三种语言的说明取不取得到。CI 上系统那个框一直是英文，只能问应用自己
    for language in en ja zh-Hans; do
      : > "$OUT/language-$language.txt"; open -n "$APP" --args -log "$OUT/language-$language.txt" -steps words -AppleLanguages "($language)"; until_done language-$language 10 | grep 说明文字
    done;;
  window)                                                               # 给人试的小窗：照人的样子点一遍
    tccutil reset All $id > /dev/null; afplay "$OUT/noise2.wav" & open -n "$APP"; sleep 4; screencapture -x "$OUT/window-1.png"
    press() { osascript -l JavaScript "$here/press.js" RecordTry "$1"; }
    press 0; for i in $(seq 8); do sleep 1; prompt allow; done; screencapture -x "$OUT/window-2.png"; press 0; sleep 2; screencapture -x "$OUT/window-3.png"
    pkill -x RecordTry; pkill afplay; ls -l "$HOME/Movies/Shion 录音试验";;
  steady)                                                               # 同一段声音，几种接法一起收，中间几次把机器压满，看哪一种不坏
    python3 "$here/noise.py" "$OUT/noise-steady.wav" 2 $((${STEADY:-300} + 20)); "$PLAYER" "$OUT/noise-steady.wav" - 1 > /dev/null &
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "create temp table t as select * from access where service='kTCCServiceScreenCapture' and client='/bin/bash'; update t set client='org.example.RecordProbe', client_type=0, csreq=NULL; insert or replace into access select * from t;"; sudo killall tccd; sleep 1
    : > "$OUT/steady.txt"; open -n "$PROBE" --args -log "$OUT/steady.txt" -steps "tap,wait:2,untap,${HOW:-steady}:${STEADY:-300}" -sound "$OUT/noise2.wav"
    for i in 1 2 3 4 5 6 7 8; do sleep 1; prompt allow; done
    for i in $(seq $((${STEADY:-300} / 25))); do for j in $(seq 12); do yes > /dev/null 2>&1 & done; sleep 3; pkill -x yes; sleep 22; done 2> /dev/null; until_done steady 40; pkill -x Player;;
  keep)                                                                 # 坏了以后怎么少丢：同一段声音，几种看护的办法和正式的录音同时跑
    long=${KEEP:-1200}; python3 "$here/noise.py" "$OUT/noise-keep.wav" 2 $((long + 40)); "$PLAYER" "$OUT/noise-keep.wav" - 1 > "$OUT/keep-other.txt" &
    until [ -s "$OUT/keep-other.txt" ]; do sleep 1; done; : > "$OUT/keep-probe.txt"
    start keep "start:computer,wait:$long,stop"; for i in 1 2 3 4 5 6; do sleep 1; prompt allow; done
    open -n "$PROBE" --args -log "$OUT/keep-probe.txt" -steps "tap,wait:2,untap,keep:$((long - 30))" -sound "$OUT/noise2.wav"; for i in 1 2 3 4 5 6; do sleep 1; prompt allow; done
    until_done keep $((long + 60)) > /dev/null; until_done keep-probe 60; pkill -x Player;;
  web)                                                                  # 应用自己的网页里放的声音，算不算自己的
    for kind in tap bundle; do : > "$OUT/web-$kind.txt"; open -n "$PROBE" --args -log "$OUT/web-$kind.txt" -steps "$kind,wait:2,play:webview,wait:5,me" -sound "$OUT/noise2.wav"
      for i in $(seq 5); do sleep 1; prompt allow; done; until_done web-$kind 20; done;;
  settings)                                                             # 没给权限时带用户去哪一页
    for page in Privacy_Microphone Privacy_AudioCapture Privacy_ScreenCapture; do
      open "x-apple.systempreferences:com.apple.preference.security?$page"; sleep 5; screencapture -x "$OUT/settings-$page.png"
      osascript -e 'tell application "System Events" to tell process "System Settings" to get name of window 1'; done; killall "System Settings";;
  sleep)                                                                # 虚拟机肯不肯睡，睡醒了录音接不接得上。最后做，可能就醒不来了
    afplay "$OUT/noise2.wav" & start sleep "start:computer,wait:60,stop"; for i in 1 2 3 4; do sleep 1; prompt allow; done; sleep 6
    date; sudo pmset relative wake 20; sudo pmset sleepnow; for i in $(seq 9); do sleep 5; date; done; pmset -g log | grep -E 'Sleep |Wake ' | tail -5; until_done sleep 30 | cut -c1-200;;
  month)                                                                # 把时钟拨到 40 天以后，谁会再问，谁还录得到。RecordTry 只有“系统音频录制”；Probe 另外还有“屏幕录制”
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "create temp table t as select * from access where service='kTCCServiceScreenCapture' and client='/bin/bash'; update t set client='org.example.RecordProbe', client_type=0, csreq=NULL; insert or replace into access select * from t;"
    sudo killall tccd; killall universalAccessAuthWarn 2> /dev/null; sleep 1
    one() {                                                             # one <名字> <应用> <步骤>
      echo "---- $1"; afplay "$OUT/noise2.wav" & : > "$OUT/$1.txt"; open -n "$2" --args -log "$OUT/$1.txt" -folder "$OUT/$1" -steps "$3" -sound "$OUT/noise2.wav"
      for i in $(seq 9); do sleep 1; seen=$(prompt look); [ -z "$seen" ] || { echo "弹出：$seen"; prompt allow | tail -1; }; done
      pkill -x Probe; pkill -x RecordTry; pkill afplay; killall universalAccessAuthWarn 2> /dev/null; cut -c1-150 "$OUT/$1.txt"
    }
    one 今天-只有声音权限 "$APP" "start:computer,wait:6,stop"; one 今天-两样权限都有 "$PROBE" "tap,wait:6,back,me"; one 今天-录屏 "$PROBE" "screen,wait:6"
    sudo systemsetup -setusingnetworktime off > /dev/null; sudo date "$(date -v+40d +%m%d%H%M%Y)"
    one 四十天后-只有声音权限 "$APP" "start:computer,wait:6,stop"; one 四十天后-两样权限都有 "$PROBE" "tap,wait:6,back,me"; one 四十天后-两样权限都有-再开一次 "$PROBE" "tap,wait:6,back,me"
    one 四十天后-录屏 "$PROBE" "screen,wait:6"; one 四十天后-录屏点过以后 "$PROBE" "tap,wait:6,back,me"
    plutil -p "$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist" | grep -A6 -E 'Probe|RecordTry'
    sudo date "$(date -v-40d +%m%d%H%M%Y)"; date;;
  esac
done
exit 0
