#!/bin/bash
# 选窗口：候选里有没有自己、会不会挡住、取消怎么收尾、问不问权限。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
printf '目标窗口里的字。\n第二行：田中さんへの返信、来週の火曜でお願いします。\nThe quick brown fox.\n' > "$W/target.txt"; printf '后面那个窗口\n' > "$W/behind.txt"
open -a TextEdit "$W/behind.txt"; sleep 3; open -a TextEdit "$W/target.txt"; sleep 2
osascript -e 'tell application "System Events" to tell process "TextEdit"
set position of window "behind.txt" to {900, 420}
set size of window "behind.txt" to {560, 420}
set position of window "target.txt" to {180, 160}
set size of window "target.txt" to {900, 560}
end tell'
shot 0-before
one() { # one <名字> <参数…>：开小 App，叫出选取器
  local n=$1; shift; app=$(make_app "picker-$n"); mark; open -n "$app" --args picker --out "$OUT/$n" "$@"; wait_for "$OUT/$n.txt" 叫出了选取器 15; sleep 2.5; shot "$n-1-shown"
}
end() { cutlog "$1.system"; pkill -f "picker-$1" ; sleep 1; cat "$OUT/$1.txt"; echo "—— 权限日志里提到这个 App 的："; grep -i "picker-$1" "$OUT/$1.system.log" | grep -i -E 'kTCC|AUTHREQ|prompt' | cut -c1-300 | head -30; }

say "一、什么都不排除，移到目标窗口上，再移到速问面板上，按 Esc"
one all --exclude none
hand move 300 640; sleep 1.5; shot all-2-over-target
hand move 756 330; sleep 1.5; shot all-3-over-panel
words ControlCenter > "$OUT/all-words-controlcenter.txt"; words "WindowManager" > "$OUT/all-words-windowmanager.txt"
hand key 53; sleep 2; shot all-4-after-esc; end all

say "二、按包名排除自己，再移到面板上，然后点目标窗口"
one bundle --exclude bundle
hand move 756 330; sleep 1.5; shot bundle-2-over-panel
hand move 300 640; sleep 1.5; shot bundle-3-over-target
hand click 300 640; sleep 4; shot bundle-4-after-click; end bundle

say "三、按窗口号排除，直接在面板上点一下，看点到的是谁"
one window --exclude window
hand click 756 330; sleep 4; shot window-2-after-click; end window

say "四、不指定样式，看完整的选取器长什么样"
one plain --exclude bundle --open plain
sleep 1; hand key 53; sleep 2; shot plain-2-after-esc; end plain
