#!/bin/bash
# 一样一样地问：电脑的声音、麦克风、屏幕录制，各拒绝一次、答应一次。
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); export OUT=${OUT:?} APP; mkdir -p "$OUT"
python3 - "$OUT" <<'PY'
import math, struct, sys, wave
for name, pitch, seconds in (("tone", 440, 60), ("voice", 880, 3)):
    with wave.open(f"{sys.argv[1]}/{name}.wav", "wb") as f:
        f.setnchannels(2); f.setsampwidth(2); f.setframerate(48000)
        f.writeframes(b"".join(struct.pack("<hh", v, v) for i in range(48000 * seconds) for v in [int(9830 * math.sin(2 * math.pi * pitch * i / 48000))]))
PY
bash "$here/app.sh" "$OUT"; APP=$OUT/Probe.app
swift "$here/devices.swift"
reset() { tccutil reset All org.example.RecordProbe > /dev/null 2>&1; sleep 1; }
osascript -l JavaScript "$here/prompt.js" look

reset; bash "$here/ask.sh" tap-deny deny me,tap,wait:8,back,me,wait:3
bash "$here/ask.sh" tap-denied-again deny tap,wait:4                                      # 拒绝过一次，再打开还问不问
reset; bash "$here/ask.sh" tap-allow allow me,tap,wait:8,back,me,wait:3
bash "$here/ask.sh" tap-allowed-again allow tap,wait:4
bash "$here/ask.sh" own-sound allow tap,wait:2,play:avaudioplayer,wait:4,play:engine,wait:4,play:avplayer,wait:4,play:nssound,wait:4,play:speech,wait:7,me 0
bash "$here/ask.sh" own-sound-bundle allow bundle,wait:2,play:avaudioplayer,wait:4,play:avplayer,wait:4,play:speech,wait:7 0
bash "$here/ask.sh" own-sound-kept allow tap:none,wait:2,play:avaudioplayer,wait:4,play:avplayer,wait:4,play:speech,wait:7,me 0
reset; bash "$here/ask.sh" mic-deny deny ask,wait:5,mic,wait:5
reset; bash "$here/ask.sh" mic-allow allow ask,wait:5,mic,wait:5
reset; bash "$here/ask.sh" screen-ask look preflight,screen,wait:8,preflight
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "create temp table t as select * from access where service='kTCCServiceScreenCapture' and client='/bin/bash'; update t set client='org.example.RecordProbe', client_type=0, csreq=NULL; insert or replace into access select * from t; select service, client, auth_value from access where client like '%Probe%';"
sudo killall tccd; sleep 1
bash "$here/ask.sh" screen-granted allow preflight,screen,wait:8,preflight
echo "######## 屏幕录制多久再问一次，系统记在哪"; for f in "$HOME/Library/Group Containers/group.com.apple.replayd/"*.plist; do echo "$f"; plutil -p "$f"; done
exit 0
