#!/bin/bash
# 剪贴板：默认问不问；打开苹果给的预览开关之后，哪些调用会问、问的是什么、按粘贴和点普通按钮有没有区别。
# 只在 macOS 26 上跑：27.0.1 打开这个开关，App 连问一句 accessBehavior 都不回来。26.7.3 上看到的（运行 51503378990 的截屏）：
# 开关没开，什么都不问。开了以后，只看种类不问，按 ⌘V 不问；程序自己读、点系统的粘贴按钮都会问：
# “X” is trying to access the pasteboard. [Allow Paste] [Don’t Allow Paste]，读的那一句一直等到用户答了才回来。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
text() { osascript -e "set the clipboard to \"剪贴板里的字 $RANDOM https://example.org/a\""; }
image() { screencapture -x -R 0,0,200,120 "$W/pic.png"; osascript -e "set the clipboard to (read (POSIX file \"$W/pic.png\") as «class PNGf»)"; }
# 提示由我们自己的进程画，层级 8。上面那次运行是按“别人的窗口”找的，所以日志里写着没有弹窗；改成这样以后还没再跑过
owner() { windows | awk -F' \\| ' '$1==8 {print $2; exit}'; }
alert() { local who; who=$(owner); [ -n "$who" ] || { echo "  没有弹窗"; return; }; echo "  弹窗是 ${who} 画的："; words "$who" | grep -E 'Text|Button' | cut -d'|' -f1,2; }
# 点弹窗里名字符合的第一个按钮；没有弹窗就算了
tap() { local who; who=$(owner); [ -z "$who" ] || osascript -e "tell application \"System Events\" to tell process \"$who\" to click (first button of window 1 whose name $1)" 2>&1 | cut -c1-120; }
allow() { tap 'starts with "Allow"' || tap 'does not start with "Don"'; }
quit() { pkill -9 -f "clip-$1.app/Contents/MacOS"; sleep 1; }
go() { local n=$1; shift; open -n "$app" --args clipboard --out "$OUT/$n" "$@"; wait_for "$OUT/$n.txt" 到前面来了 10; sleep 3; }

for mode in off on; do
  app=$(make_app "clip-$mode"); [ $mode = on ] && defaults write org.example.capture.clip-on EnablePasteboardPrivacyDeveloperPreview -bool yes
  say "== 预览开关 ${mode}：只看种类"
  for kind in text image; do $kind; go "$mode-$kind-peek" --how peek; shot "$mode-$kind-peek"; alert; cat "$OUT/$mode-$kind-peek.txt"; quit $mode; done
  say "== 预览开关 ${mode}：直接读内容，点允许，再复制新的读一次"
  text; go "$mode-read" --how read; shot "$mode-read"; alert; allow; sleep 2; cat "$OUT/$mode-read.txt"; quit $mode
  text; go "$mode-again" --how read; shot "$mode-again"; alert; allow; sleep 2; cat "$OUT/$mode-again.txt"; quit $mode
  say "== 预览开关 ${mode}：按 ⌘V、点系统的粘贴按钮、点普通按钮"
  text; go "$mode-hand"
  hand key 9 cmd; sleep 3; shot "$mode-hand-cmdv"; echo "按 ⌘V 之后"; alert; allow; sleep 1
  read -r px py pw ph <<< "$(windows | awk -F' \\| ' -v n="clip-$mode" '$2==n && $1==3 {gsub(",", " ", $5); print $5; exit}')"; echo "面板在 $px $py $pw $ph"
  text; hand click $((px + 270)) $((py + 34)); sleep 3; shot "$mode-hand-system"; echo "点系统的粘贴按钮之后"; alert; allow; sleep 1
  text; hand click $((px + 80)) $((py + 34)); sleep 3; shot "$mode-hand-plain"; echo "点普通按钮之后"; alert; allow; sleep 1
  cat "$OUT/$mode-hand.txt"; quit $mode
done
say "== 系统设置里那一页"
open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard"; sleep 6; shot settings
exit 0
