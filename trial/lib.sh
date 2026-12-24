#!/bin/bash
# 正式的接口从头走一遍。用法：lib.sh <lib.tgz>
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage; serve
tar -C /Applications -xzf "$1"; app=/Applications/Lib.app; codesign -dv $app 2>&1 | grep -E 'Identifier|Signature'
take() { local n=$1 what=$2; shift 2; rm -f "$OUT/$n.txt"; open -n "$app" --args --take "$what" --out "$OUT/$n" "$@"; }
who() { wait_for "$OUT/$1.txt" ' 完' "${2:-15}"; echo "—— $1"; cat "$OUT/$1.txt"; grep "org.example.capture.lib" "$OUT/$1.system.log" 2>/dev/null | grep -E 'Handling access request' | grep -o 'request to kTCCService[A-Za-z]*.*' | sed 's/from .*ReqResult/…/' | sort | uniq -c; }
answer() { osascript -e "tell application \"System Events\" to tell process \"UserNotificationCenter\" to click (first button of window 1 whose name starts with \"$1\")" 2>&1; }
open -a Safari http://127.0.0.1:8123/page.html; sleep 8

approvals() { defaults read "$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist" 2>&1 | grep -c "Lib.app"; }
say "一、选窗口：先按 Esc，同一个进程里再来一次，点 Safari 的“共享此窗口”"
mark; take window window,window; sleep 4; shot window-1-picker; hand key 53; sleep 3.5; shot window-2-again
read -r x y w h <<< "$(windows | awk -F' \\| ' '$2=="Safari" && $1==0 {split($5,a,","); if (a[3]>400) {print a[1], a[2], a[3], a[4]; exit}}')"; say "Safari 在 $x $y $w $h"
hand click $((x + w / 2)) $((y + h / 2)); sleep 3; shot window-3-after; cutlog window.system; who window; echo "系统的截屏记录里提到它几次：$(approvals)"
say "一之二、先把面板藏起来再叫选取器，这次点 Chrome 的窗口"
open -a "Google Chrome" http://127.0.0.1:8123/page.html --args --no-first-run --no-default-browser-check --use-mock-keychain & sleep 9
take hidden window --hide 1; sleep 4; shot hidden-1-picker
read -r cx cy cw ch <<< "$(windows | awk -F' \\| ' '$2=="Google Chrome" && $1==0 {split($5,a,","); if (a[3]>400) {print a[1], a[2], a[3], a[4]; exit}}')"          # 选取器会把顶上的窗口往下挪，要等它出来再量
hand click $((cx + cw / 2)) $((cy + ch / 2)); sleep 3; shot hidden-2-after; who hidden; open -a Safari; sleep 1
say "二、选窗口：点右上角的取消"
take cancel window; sleep 4; hand click 1436 31; who cancel
say "三、网页：第一次问，点允许；再选中一段"
mark; take page page; sleep 4; shot page-prompt; answer Allow; cutlog page.system; who page
say "四、剪贴板：文字、图、文件"
osascript -e 'set the clipboard to "剪贴板里的字"'; take text clipboard; who text
screencapture -x -c -R 0,0,200,120; take image clipboard; who image
printf '文件里的字' > "$W/田中.txt"; osascript -e "tell application \"Finder\" to reveal (POSIX file \"$W/田中.txt\" as alias)" -e 'tell application "Finder" to activate' > /dev/null; sleep 1.5; hand key 8 cmd; sleep 1; take file clipboard; who file
osascript -e 'set the clipboard to ""'; take empty clipboard; who empty
say "五、框一块：叫了以后先复制一段字（不该算），再按系统的 ⌃⇧⌘4 拖一块"
mark; take area area; sleep 2.5; osascript -e 'set the clipboard to "顺手复制的字"'; sleep 1; hand key 21 cmd shift ctrl; sleep 1.5; shot area-1-cross; hand drag 300 400 700 600; sleep 2; shot area-2-after; cutlog area.system; who area
say "六、服务：没开着，从 Safari 里选一段点菜单"
pkill -f Lib.app; sleep 1; pkill -x Safari; sleep 1; open -a Safari http://127.0.0.1:8123/page.html; sleep 6; hand triple $((x + 90)) $((y + 230)); sleep 1; shot service-selected
rm -f "$TMPDIR/org.example.capture.lib.txt"
osascript -e 'tell application "System Events" to tell process "Safari" to click menu item "Ask Shion" of menu 1 of menu item "Services" of menu 1 of menu bar item 2 of menu bar 1' 2>&1; sleep 5; cat "$TMPDIR/org.example.capture.lib.txt"
say "六之二、火狐里也选一段"
firefox_open; sleep 14; hand key 0 cmd; sleep 1; shot firefox-selected; rm -f "$TMPDIR/org.example.capture.lib.txt"; pkill -f Lib.app; sleep 1
osascript -e 'tell application "System Events" to tell process "firefox" to click menu item "Ask Shion" of menu 1 of menu item "Services" of menu 1 of menu bar item 2 of menu bar 1' 2>&1; sleep 5; cat "$TMPDIR/org.example.capture.lib.txt"
take fox page; who fox; pkill -x firefox
say "七、从网页里“复制图像”，剪贴板里都有什么"
for b in Safari "Google Chrome"; do
  open -a "$b" http://127.0.0.1:8123/image.html --args --no-first-run --no-default-browser-check --use-mock-keychain & sleep 8; osascript -e 'set the clipboard to "旧的"'
  read -r x y w h <<< "$(windows | awk -F' \\| ' -v n="$b" '$2==n && $1==0 {split($5,a,","); if (a[3]>400) {print a[1], a[2], a[3], a[4]; exit}}')"
  hand rclick $((x + w / 2)) $((y + h / 2)); sleep 1.5; n="copy-$(echo "$b" | tr -d ' ')"; shot "$n-menu"; osascript -e 'tell application "System Events" to keystroke "copy im"'; sleep 0.5; [ "$b" = Safari ] && hand key 125; hand key 36; sleep 2
  echo "[$b] $(osascript -e 'clipboard info')"; take "$n" clipboard; who "$n"
done
say "八、桌面上的文件：没复制过直接读，和复制过再读，问不问"
printf '桌面上的字' > "$HOME/Desktop/山田.txt"
probe=$(make_app desktop-direct); mark; open -n "$probe" --args file --path "$HOME/Desktop/山田.txt" --out "$OUT/direct"; sleep 4; shot direct; words UserNotificationCenter | grep Text; cutlog direct.system; cat "$OUT/direct.txt"; grep "org.example.capture.desktop-direct" "$OUT/direct.system.log" | grep -o 'kTCCServiceSystemPolicy[A-Za-z]*' | sort | uniq -c; answer Don; pkill -f desktop-direct
exit 0
