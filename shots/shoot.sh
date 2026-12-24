#!/bin/bash
# 打开应用，截两张：<前缀>-screen.png 是屏幕上看到的样子，连同桌面、阴影和小面板；<前缀>-window.png 只有窗口，背后什么都没有。
# 用法：shoot.sh <应用.app> <前缀> <light|dark> [-键 值 …]     应用参数要成对写，多出一个词，应用会当成要打开的文件，不开窗口
# 环境变量 BEFORE：截图前要做的事，比如按快捷键唤出小面板。
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
app=$1 out=$2 look=$3; shift 3
window() { osascript -l JavaScript "$here/window.js" "$(pgrep -nx "$binary" || echo 0)"; }

osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ "$look" = dark ] && echo true || echo false)"
sleep 1
# 要用 open 打开：直接跑可执行文件到不了前台，窗口会画成没激活的样子。后两个参数让光标不闪。
open -n "$app" --args -ApplePersistenceIgnoreState YES -NSTextInsertionPointBlinkPeriodOn 100000000 -NSTextInsertionPointBlinkPeriodOff 0 "$@"
binary=$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")
for _ in $(seq 60); do [ -n "$(window)" ] && break; sleep 0.25; done
sleep 2                                                                       # 等版面、字体和开窗动画落定，再问窗口在哪
[ -z "${BEFORE:-}" ] || { eval "$BEFORE"; sleep 1; }
read -r id x y w h <<< "$(window)"
[ -n "$id" ] || { echo "$app 没有开出窗口" >&2; exit 1; }
screencapture -x -R "$((x - 40)),$((y - 40)),$((w + 80)),$((h + 80))" "$out-screen.png"
screencapture -x -o -l "$id" "$out-window.png"
echo "${out##*/}：窗口 ${id}，位置 ${x},${y}，大小 ${w}x${h}"
pkill -nx "$binary"
