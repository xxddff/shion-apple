#!/bin/bash
# 正在看的网页：问的是哪句话、拒绝之后是什么、没窗口和空白页是什么样。用法：browser.sh <名字> <包名> [first]
set -uo pipefail; name=$1 bundle=$2; source "$(dirname "$0")/tools.sh"; stage; serve
why='<key>NSAppleEventsUsageDescription</key><string>Shion reads the address and text of the page you are looking at, only when you add it.</string>'
case $bundle in com.apple.Safari|org.mozilla.firefox) extra=();; *) extra=(--args --no-first-run --no-default-browser-check --disable-search-engine-choice-screen --use-mock-keychain);; esac
go() { open -a "$name" "$1" "${extra[@]+"${extra[@]}"}" & sleep "${2:-4}"; }
ask() { local app=$1 n=$2; shift 2; open -n "$app" --args browser --app "$bundle" --out "$OUT/$n" "$@"; }
who() { echo "—— $1"; cat "$OUT/$1.txt"; }
answer() { osascript -e "tell application \"System Events\" to tell process \"UserNotificationCenter\" to click (first button of window 1 whose name starts with \"$1\")" 2>&1; }

go http://127.0.0.1:8123/page.html 10; shot 0-page
app=$(make_app browser-allow "$why")
say "一、第一次问，看弹窗，点允许"
ask "$app" allow1; sleep 4; shot allow1-prompt; words UserNotificationCenter | tee "$OUT/allow1-words.txt"
answer Allow; wait_for "$OUT/allow1.txt" ' 完' 30; who allow1
say "二、只选中第二段，再问一次"
read -r wx wy <<< "$(windows | awk -F' \\| ' -v n="$name" '$2==n && $1==0 {split($5,a,","); if (a[3]>400) {print a[1], a[2]; exit}}')"; say "窗口在 $wx $wy"
open -a "$name"; sleep 2; hand triple $((wx + 90)) $((wy + 230)); sleep 1; shot allow2-selected; ask "$app" allow2 --copy 1; wait_for "$OUT/allow2.txt" ' 完' 30; who allow2
say "三、另一个包名，点不允许，再问一次"
no=$(make_app browser-deny "$why"); ask "$no" deny1; sleep 4; answer Don; wait_for "$OUT/deny1.txt" ' 完' 30; who deny1
say "四、没写说明文字的包；加固过、没给和给了 Apple 事件权利的包"
none=$(make_app browser-nokey); ask "$none" nokey; sleep 4; shot nokey; wait_for "$OUT/nokey.txt" ' 完' 10; who nokey; answer Don; pkill -f browser-nokey
hard=$(make_app browser-hard "$why"); codesign --force --options runtime --sign - "$hard" 2>/dev/null; ask "$hard" hard; sleep 4; shot hard; wait_for "$OUT/hard.txt" ' 完' 10; who hard; answer Don; pkill -f browser-hard
printf '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>com.apple.security.automation.apple-events</key><true/></dict></plist>' > "$W/events.entitlements"
soft=$(make_app browser-entitled "$why"); codesign --force --options runtime --entitlements "$W/events.entitlements" --sign - "$soft" 2>/dev/null; ask "$soft" entitled; sleep 4; shot entitled; answer Allow; wait_for "$OUT/entitled.txt" ' 完' 20; who entitled; pkill -f browser-entitled
say "五、空白页"
open -a "$name"; sleep 1; hand key 17 cmd; sleep 3; shot blank; ask "$app" blank; wait_for "$OUT/blank.txt" ' 完' 30; who blank
say "六、一个窗口都没有"
for _ in 1 2 3 4; do open -a "$name"; sleep 0.5; hand key 13 cmd shift; sleep 1; done; shot nowindow; ask "$app" nowindow; wait_for "$OUT/nowindow.txt" ' 完' 30; who nowindow
say "七、没开着"
pkill -x "$name"; sleep 4; ask "$app" closed; wait_for "$OUT/closed.txt" ' 完' 30; who closed; pgrep -lx "$name"
say "八、打开“允许 Apple 事件里的 JavaScript”，再选中一段"
prefs="$HOME/Library/Application Support/Google/Chrome/Default/Preferences"; [ $bundle = com.microsoft.edgemac ] && prefs="$HOME/Library/Application Support/Microsoft Edge/Default/Preferences"
if [ $bundle = com.apple.Safari ]; then
  defaults write com.apple.Safari IncludeDevelopMenu -bool true; defaults write com.apple.Safari AllowJavaScriptFromAppleEvents -bool true
else
  python3 -c "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d.setdefault('browser',{})['allow_javascript_apple_events']=True; json.dump(d,open(p,'w')); print('改好了')" "$prefs"
fi
go http://127.0.0.1:8123/page.html 8; hand triple $((wx + 90)) $((wy + 230)); sleep 1; shot js-selected; ask "$app" js; wait_for "$OUT/js.txt" ' 完' 30; who js
ask "$app" js2 --js 'document.body.innerText'; wait_for "$OUT/js2.txt" ' 完' 30; who js2
exit 0
