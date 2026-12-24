#!/bin/bash
# 改过选取器和读网页以后再走一遍。用法：again.sh <lib.tgz>
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage; serve
tar -C /Applications -xzf "$1"; app=/Applications/Lib.app
take() { local n=$1 what=$2; shift 2; rm -f "$OUT/$n.txt"; open -n "$app" --args --take "$what" --out "$OUT/$n" "$@"; }
who() { wait_for "$OUT/$1.txt" ' 完' "${2:-15}"; echo "—— $1"; cat "$OUT/$1.txt"; }
open -a Safari http://127.0.0.1:8123/page.html; sleep 8
safari() { read -r x y w h <<< "$(windows | awk -F' \\| ' '$2=="Safari" && $1==0 {split($5,a,","); if (a[3]>400) {print a[1], a[2], a[3], a[4]; exit}}')"; }
say "一、先按 Esc，再来一次，点 Safari"
take window window,window; sleep 4; hand key 53; sleep 3.5; safari; hand click $((x + w / 2)) $((y + h / 2)); sleep 3; who window
say "二、两边都点了选窗口，再点 Safari"
take both both; sleep 8; shot both-picker; safari; hand click $((x + w / 2)) $((y + h / 2)); sleep 3; who both
say "三、选到一半不要了"
take late late; sleep 3; shot late-before; sleep 4.5; shot late-after; who late
say "四、正在看的网页"
take page page; sleep 4; osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click (first button of window 1 whose name starts with "Allow")' 2>&1; who page
exit 0
