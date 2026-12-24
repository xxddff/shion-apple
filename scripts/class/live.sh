#!/bin/bash
# 照一堂课的样子走四十分钟：正式的录音在录，一边从它的文件里转，中间听写几次、问几次。用法：live.sh <tool> <结果放哪>；要先有 material/。
set -uo pipefail
out=$(mkdir -p "$2" && cd "$2" && pwd); tool=$1; here=$(cd "$(dirname "$0")" && pwd); m=$PWD/material
HOMEBREW_NO_AUTO_UPDATE=1 brew install --cask blackhole-2ch blackhole-16ch > /dev/null 2>&1; HOMEBREW_NO_AUTO_UPDATE=1 brew install -q switchaudio-osx > /dev/null 2>&1
sudo killall coreaudiod || true; sleep 4
SwitchAudioSource -t input -s "BlackHole 2ch"; SwitchAudioSource -t output -s "BlackHole 16ch"        # 别的程序放的声音进不了麦克风，只有“电脑的声音”那路听得到
bash "$here/bundle.sh" "$tool" "$out/.."
say -v Tingting -o "$m/ask1.wav" --data-format=LEI16@48000 "刚才说的那个公式是什么意思？"
say -v Kyoko -o "$m/ask2.wav" --data-format=LEI16@48000 "さっきの話をもう一度まとめてください。"
python3 -I - "$m" <<'PY'
import random, struct, sys, wave
# 没人说话的教室：只有很轻的底噪
random.seed(2); low = 0.0; data = bytearray()
for _ in range(16000 * 30): low = low * .97 + random.uniform(-1, 1) * .03; data += struct.pack("<h", int(low * 1500))
with wave.open(sys.argv[1] + "/quiet.wav", "wb") as f: f.setnchannels(1); f.setsampwidth(2); f.setframerate(16000); f.writeframes(bytes(data) * 22)
with wave.open(sys.argv[1] + "/fleurs-en.wav") as a, wave.open(sys.argv[1] + "/web.wav", "wb") as b: b.setparams(a.getparams()); b.writeframes(a.readframes(16000 * 200))
PY
cat > "$out/steps.txt" <<STEPS
2 play $m/fleurs-ja-class.wav
180 ask
300 dictate $m/ask1.wav 7
420 pausedictate $m/ask2.wav 7
600 ask
760 other $m/web.wav
980 play $m/quiet.wav
1300 ask
1600 play $m/fleurs-zh-class.wav
1720 ask
1860 dictate $m/ask1.wav 7
1980 pausedictate $m/ask2.wav 7
2100 dictate $m/ask1.wav 7
2280 ask
2420 end
STEPS
press() { for _ in $(seq 120); do found=$(osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to get {name of every button, value of every static text} of window 1' 2>/dev/null)
  if [ -n "$found" ]; then echo "询问框：$found"; screencapture -x "$out/ask-$SECONDS.png"; osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' > /dev/null 2>&1; fi; sleep 1; done; }
press & asking=$!
open -n -W --stdout "$out/live.txt" --stderr "$out/live.err" "$out/../Class.app" --args live "$out/recording" "$out/steps.txt"
kill $asking 2> /dev/null; ls -la "$out/recording"; grep -vE '^(稿|段)' "$out/live.txt"; head -5 "$out/live.err"
ls ~/Library/Logs/DiagnosticReports/ | grep -E "Class|localspeech" && cp ~/Library/Logs/DiagnosticReports/{Class,localspeech}* "$out/" 2> /dev/null; true
