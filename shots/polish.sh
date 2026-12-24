#!/bin/bash
# 收尾那份 PR：侧栏快捷键、名字、复制整条、窄窗口顶上
app=$1 name=$2 T="$RUNNER_TEMP/samples"; swiftc -O shots/ax.swift -o "$RUNNER_TEMP/ax"
sys() { osascript -e "tell application \"System Events\" to $1" 2>&1; }
in_app() { osascript -e "tell application \"System Events\" to tell process \"$name\" to $1" 2>&1; }
start() { pkill -x "$name"; sleep 1; open -n "$app" --args -ApplePersistenceIgnoreState YES --shion-lang zh-Hans "$@"; for _ in $(seq 40); do [ -n "$(osascript -l JavaScript shots/window.js "$(pgrep -nx "$name" || echo 0)")" ] && break; sleep 0.25; done; sleep 2; }
size() { in_app "set {position of window 1, size of window 1} to {{40, 40}, {$1, $2}}" > /dev/null; sleep 1; }
ax() { "$RUNNER_TEMP/ax" "$1" "$(pgrep -nx "$name")" "${@:2}"; }
shot() { screencapture -x "$OUT/$1.png"; }
echo "=== 复制带缩进的"; start --shion-sample "$T/code.jsonl"; printf '原来的' | pbcopy; ax press shion.talk.copy.a1; sleep 0.5; pbpaste | cat -A | head -20
echo "=== 停在底，缩小窗口"; start --shion-sample "$T/long.jsonl"; shot resize-1-before; size 780 540; shot resize-2-after
echo "=== 往上翻过，再缩小窗口"; start --shion-sample "$T/long.jsonl"; osascript -l JavaScript shots/scroll.js 700 400 5 6 > /dev/null 2>&1; sleep 1; shot resize-3-up; size 780 540; shot resize-4-up-after
echo "=== 再放大"; size 1080 800; shot resize-5-back
pkill -x "$name"
