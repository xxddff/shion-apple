#!/bin/bash
# 打开应用，截两张：<前缀>-window.png 只有窗口，<前缀>-screen.png 连同桌面、阴影和小面板。
# 用法：shoot.sh <应用.app> <前缀> <light|dark> [-键 值 …]     应用参数一定要成对写，多出一个词就开不出窗口
# 环境变量 BEFORE：截图前要做的事，比如按快捷键唤出小面板。
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
app=$1 out=$2 look=$3; shift 3

osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ "$look" = dark ] && echo true || echo false)"
sleep 1
open -n "$app" --args -ApplePersistenceIgnoreState YES "$@"
binary=$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")
for _ in $(seq 60); do
  pid=$(pgrep -nx "$binary" || true)
  [ -n "$pid" ] && read -r id x y w h <<< "$(osascript -l JavaScript "$here/window.js" "$pid")" && [ -n "$id" ] && break
  sleep 0.25
done
[ -n "${id:-}" ] || { echo "$app 没有开出窗口" >&2; exit 1; }
sleep 2                                                                       # 等版面、字体和入场动画落定
[ -z "${BEFORE:-}" ] || { eval "$BEFORE"; sleep 1; }
screencapture -x -o -l "$id" "$out-window.png"
screencapture -x -R "$((x - 40)),$((y - 40)),$((w + 80)),$((h + 80))" "$out-screen.png"
echo "${out##*/}：窗口 ${id}，位置 ${x},${y}，大小 ${w}x${h}"
kill "$pid"
