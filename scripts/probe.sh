#!/bin/bash
# 布景之后，把还没弄清的几件事逐个试一遍。图、日志、窗口状态都放进 $OUT，下载下来用眼睛看。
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
  for _ in $(seq 1 100); do [ -e "$OUT/state/$name.done" ] && break; sleep 0.25; done
  echo "--- $name"
  cat "$OUT/state/$name.json" "$OUT/state/$name.txt" 2>/dev/null; echo
  [ -e "$OUT/state/$name.done" ] || { echo "$name 没走完"; "$shot" windows; within 10 screencapture -x "$OUT/$name.stuck.png"; }
}
usual=(-ApplePersistenceIgnoreState YES -AppleLanguages '(zh-Hans)')
start() {                                                                       # start 名字 [-键 值]…
  local name=$1; shift
  open -n "$APP" --args -name "$name" -out "$OUT" "${usual[@]}" "$@"
  wait_ready "$name"
}
stop() { pkill -x RealWindow; for _ in $(seq 1 30); do pgrep -qx RealWindow || return 0; sleep 0.1; done; }
outside() {                                                                     # 从外面截：只有窗口的两张，连同周围的两张
  local name=$1 id round; id=$(field "$name" window); [ -n "$id" ] || return 0
  for round in 1 2; do
    timed "$name.window.$round" screencapture -x -o -l "$id" "$OUT/$name.window.$round.png"
    timed "$name.region.$round" screencapture -x -R "$(field "$name" region)" "$OUT/$name.region.$round.png"
  done
}
dark() { osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $1"; sleep 1.5; }
desktop() { "$shot" desktop "$1"; sleep 2; }

section "布景之后"
"$shot" env

section "只差“减弱动态”这一项，玻璃画得一样不一样"
dark false; start m-motion-normal; outside m-motion-normal; stop
defaults write com.apple.universalaccess reduceMotion -bool true
start m-motion-reduced; outside m-motion-reduced; stop
defaults write com.apple.universalaccess reduceMotion -bool false

section "应用没有录屏权限，自己垫一张底，把底、窗口、面板叠在一起截，这回带阴影"
start k-light-backdrop -backdrop YES -panel YES -selfCapture YES; outside k-light-backdrop; stop
dark true; start k-dark-backdrop -backdrop YES -panel YES -selfCapture YES; outside k-dark-backdrop; stop
dark false

section "启动参数怎么写会开不出窗口"
opens() { local label=$1; shift; "$@"; sleep 5; echo "${label}：窗口 [$(osascript -l JavaScript scripts/window.js "$(pgrep -nx RealWindow)")]"; stop; }
opens "成对的参数" open -n "$APP" --args -demo one -ApplePersistenceIgnoreState YES
opens "多一个词" open -n "$APP" --args -ApplePersistenceIgnoreState YES word
opens "开关后面跟着一对" open -n "$APP" --args --flag -ApplePersistenceIgnoreState YES
opens "开关放最后" open -n "$APP" --args -ApplePersistenceIgnoreState YES --flag

section "直接跑可执行文件，不经过 open"
"$APP/Contents/MacOS/RealWindow" -name f-direct -out "$OUT" -selfCapture YES "${usual[@]}" > "$OUT/state/f.log" 2>&1 &
wait_ready f-direct; "$shot" env | sed -n 2p; outside f-direct; stop

section "测试进程里截自己的窗口"
SHOTS=$OUT within 240 swift test --skip-build --filter WindowShotTests 2>&1 | grep -vE '^\s*$' | tail -30

section "不用虚拟显示器：自带的屏幕改成 1920x1080，只有 1 倍"
pkill -x vdisplay; sleep 3
"$shot" set-mode 1920 1080; sleep 2; "$shot" env | tail -1
start j-1x-light -panel YES; outside j-1x-light
timed "j-1x-light.enlarged" "$shot" sck "$(field j-1x-light window)" "$OUT/j-1x-light.enlarged.png" 2; stop
exit 0
