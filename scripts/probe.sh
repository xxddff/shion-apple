#!/bin/bash
# 把几种截图办法在托管的 Mac 机器上各跑一遍。图、日志、窗口状态都放进 $OUT，下载下来用眼睛看。
set -u
cd "$(dirname "$0")/.."
mkdir -p "$OUT/state"
APP=$WORK/RealWindow.app
shot=$WORK/shot

section() { printf '\n======== %s\n' "$*"; }
within() { perl -e 'alarm shift; exec @ARGV or die "起不来：$!"' "$@"; }      # within 秒数 命令…，超时就杀掉
timed() {                                                                       # timed 名字 命令…，打印用时
  local name=$1 spent status; shift
  TIMEFORMAT=%R
  spent=$( { time within 20 "$@" > "$OUT/state/$name.out" 2>&1; } 2>&1 ); status=$?
  printf '%-44s %s 秒，退出码 %s %s\n' "$name" "$spent" "$status" "$(head -c 300 "$OUT/state/$name.out" | tr '\n' ' ')"
}
field() { plutil -extract "$2" raw -o - "$OUT/state/$1.json" 2>/dev/null; }

wait_ready() {
  local name=$1
  for _ in $(seq 1 120); do [ -e "$OUT/state/$name.done" ] && break; sleep 0.25; done
  echo "--- $name"
  cat "$OUT/state/$name.json" "$OUT/state/$name.txt" 2>/dev/null
  [ -e "$OUT/state/$name.done" ] || { echo "$name 没走完"; "$shot" windows; within 10 screencapture -x "$OUT/$name.stuck.png"; }
}
start() {                                                                       # start 名字 应用参数…
  local name=$1; shift
  open -n "$APP" --args --name "$name" --out "$OUT" -ApplePersistenceIgnoreState YES -AppleLanguages '(zh-Hans)' "$@"
  wait_ready "$name"
}
stop() { pkill -x RealWindow; for _ in $(seq 1 30); do pgrep -qx RealWindow || return 0; sleep 0.1; done; }
outside() {                                                                     # 从外面用两种办法各截两次
  local name=$1 id round; id=$(field "$name" window); [ -n "$id" ] || return 0
  for round in 1 2; do
    timed "$name.screencapture.$round" screencapture -x -o -l "$id" "$OUT/$name.screencapture.$round.png"
    timed "$name.sck.$round" "$shot" sck "$id" "$OUT/$name.sck.$round.png"
  done
}
panel() {                                                                       # 面板单独截一张，再连着周围的屏幕截一张
  local name=$1 id; id=$(field "$name" panel); [ -n "$id" ] || return 0
  timed "$name.panel-alone" screencapture -x -o -l "$id" "$OUT/$name.panel-alone.png"
  timed "$name.region" screencapture -x -R "$(field "$name" region)" "$OUT/$name.region.png"
}
dark() { osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $1"; sleep 1.5; }
desktop() { "$shot" desktop "$1"; sleep 2; }

section "机器和显示器"
sw_vers; sysctl -n hw.model; csrutil status
system_profiler SPDisplaysDataType
"$shot" env; "$shot" modes
echo "屏幕上的窗口："; "$shot" windows
ls -l "/Library/Application Support/Veertu/Anka/addons/"
screencapture -x "$OUT/0-desktop-asis.png"

section "权限和系统设置"
defaults read com.apple.universalaccess
defaults read -g | grep -E 'Apple(Interface|Accent|Highlight|Reduce|Show|Icon)'
for db in "/Library/Application Support/com.apple.TCC/TCC.db"; do
  sudo sqlite3 "$db" "select client, auth_value from access where service = 'kTCCServiceScreenCapture'"
done
approvals="$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
defaults read "$approvals"
grep -n -B 9 'getCurrentProcessShareableContent' "$(xcrun --show-sdk-path)/System/Library/Frameworks/ScreenCaptureKit.framework/Headers/SCShareableContent.h" | head -30
man screencapture | col -b | grep -E '^ +-[a-zA-Z]' | head -40

section "甲 什么都不动"
start a-asis-light --self-capture --panel
pid=$(field a-asis-light pid)
timed "窗口号-小工具" "$shot" window-id "$pid"
timed "窗口号-osascript" osascript -l JavaScript scripts/window-id.js "$pid"
outside a-asis-light; panel a-asis-light; stop

section "调成用户平常的样子"
defaults write com.apple.universalaccess reduceTransparency -bool false; echo "写降低透明度：$?"
defaults write com.apple.universalaccess reduceMotion -bool false; echo "写减弱动态：$?"
defaults write -g AppleShowScrollBars -string WhenScrolling
"$shot" env | head -1
if "$shot" env | grep -q '降低透明度 true'; then
  echo "没有马上生效，让设置服务重读"; killall cfprefsd; sleep 1; "$shot" env | head -1
  killall universalaccessd; sleep 1; "$shot" env | head -1
fi
"$shot" paint "$WORK/gray.png" 8E8E93
"$shot" paint "$WORK/loud.png" FF0000 00B000 0000FF FFD000 FF00C0
desktop "$WORK/gray.png"

section "乙 1 倍，灰桌面，浅色和深色"
start b-1x-light --self-capture; outside b-1x-light; stop
dark true
start b-1x-dark --self-capture; outside b-1x-dark; stop
dark false

section "丙 2 倍虚拟显示器"
"$WORK/vdisplay" 1440 900 > "$OUT/state/vdisplay.txt" 2>&1 &
for _ in $(seq 1 40); do grep -q 好了 "$OUT/state/vdisplay.txt" && break; sleep 0.25; done
cat "$OUT/state/vdisplay.txt"; sleep 2
"$shot" env; "$shot" modes | head -20
screencapture -x "$OUT/c-desktop.png"
start c0-2x-light-stockwall --panel; outside c0-2x-light-stockwall; panel c0-2x-light-stockwall; stop
desktop "$WORK/gray.png"
start c1-2x-light --self-capture --panel; outside c1-2x-light; panel c1-2x-light; stop
start c2-2x-light-again; outside c2-2x-light-again; stop
dark true
start c3-2x-dark --self-capture --panel; outside c3-2x-dark; panel c3-2x-dark; stop
start c4-2x-dark-again; outside c4-2x-dark-again; stop

section "丁 花桌面，看桌面透不透得过来"
desktop "$WORK/loud.png"
start d1-2x-dark-loud --panel; outside d1-2x-dark-loud; panel d1-2x-dark-loud; stop
dark false
start d2-2x-light-loud --panel; outside d2-2x-light-loud; panel d2-2x-light-loud; stop
desktop "$WORK/gray.png"

section "戊 只在应用里设深色，系统还是浅色"
start e-2x-dark-override --appearance dark; outside e-2x-dark-override; stop

section "己 直接跑可执行文件，不经过 open"
"$APP/Contents/MacOS/RealWindow" --name f-2x-light-direct --out "$OUT" --self-capture -ApplePersistenceIgnoreState YES -AppleLanguages '(zh-Hans)' > "$OUT/state/f.log" 2>&1 &
wait_ready f-2x-light-direct; outside f-2x-light-direct; stop

section "庚 应用不在前台"
start g-2x-light-inactive
osascript -e 'tell application "Finder" to activate'; sleep 1; "$shot" env | sed -n 2p
outside g-2x-light-inactive; stop

section "辛 输入框里有光标，隔 0.3 秒一张"
start i-2x-light-caret --focus
for round in 1 2 3 4; do timed "i-2x-light-caret.$round" screencapture -x -o -l "$(field i-2x-light-caret window)" "$OUT/i-2x-light-caret.$round.png"; sleep 0.3; done
stop
start i-2x-light-caret-steady --focus -NSTextInsertionPointBlinkPeriodOn 100000000 -NSTextInsertionPointBlinkPeriodOff 0
for round in 1 2 3 4; do timed "i-2x-light-caret-steady.$round" screencapture -x -o -l "$(field i-2x-light-caret-steady window)" "$OUT/i-2x-light-caret-steady.$round.png"; sleep 0.3; done
stop

section "壬 测试进程里截自己的窗口"
SHOTS=$OUT within 240 swift test --skip-build --filter WindowShotTests 2>&1 | tail -40

section "收尾"
defaults read "$approvals"
"$shot" windows
kill %1 2>/dev/null; sleep 2; "$shot" env
du -sh "$OUT"; ls "$OUT" | wc -l
exit 0
