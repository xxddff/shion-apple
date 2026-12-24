#!/bin/bash
# 缩在程序坞里的窗口，在选取器里选不选得到；选到了，流里来不来画面。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
printf '缩起来的窗口里的字。\n' > "$W/target.txt"; printf '露着的窗口。\n' > "$W/behind.txt"
open -a TextEdit "$W/behind.txt"; sleep 3; open -a TextEdit "$W/target.txt"; sleep 2
osascript -e 'tell application "System Events" to tell process "TextEdit" to set value of attribute "AXMinimized" of window "target.txt" to true'; sleep 2; shot 0-minimized
app=$(make_app picker-min); mark; open -n "$app" --args picker --exclude bundle --shoot stream --out "$OUT/min"; wait_for "$OUT/min.txt" 叫出了选取器 15; sleep 3; shot 1-picker
hand click 1333 30; sleep 3; shot 2-all; words ControlCenter > "$OUT/controlcenter.txt"; grep -v '| *$' "$OUT/controlcenter.txt" | cut -c1-200 | head -60
at=$(grep -i 'target' "$OUT/controlcenter.txt" | head -1 | awk -F' \\| ' '{split($4,p,","); split($5,s,","); print p[1]+s[1]/2, p[2]+s[2]/2}'); echo "缩起来的那个在 [$at]"
[ -n "$at" ] && { hand click $at; sleep 9; shot 3-clicked; }
cutlog min.system; cat "$OUT/min.txt"; exit 0
