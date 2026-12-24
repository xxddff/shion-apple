#!/bin/bash
# 服务：没开着时会不会被启动并收到文字、三种语言的菜单名、什么时候登记上、别的 App 里看得到吗。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
swiftc -swift-version 5 "$here/perform.swift" -o "$W/perform"
service() { echo "<key>NSServices</key><array><dict><key>NSMenuItem</key><dict><key>default</key><string>$1</string></dict><key>NSMessage</key><string>askShion</string><key>NSPortName</key><string>$2</string><key>NSSendTypes</key><array><string>public.utf8-plain-text</string></array>$3</dict></array><key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string><string>ja</string></array>"; }
install() { # install <名字> <菜单名> <别的键>
  local app; app=$(make_app "$1" "$(service "$2" "$1" "$3")")
  for l in en zh-Hans ja; do mkdir -p "$app/Contents/Resources/$l.lproj"; done
  printf '"%s" = "Ask Shion (en)";\n' "$2" > "$app/Contents/Resources/en.lproj/ServicesMenu.strings"
  printf '"%s" = "问 Shion（中）";\n' "$2" > "$app/Contents/Resources/zh-Hans.lproj/ServicesMenu.strings"
  printf '"%s" = "Shion に聞く（日）";\n' "$2" > "$app/Contents/Resources/ja.lproj/ServicesMenu.strings"
  codesign --force --sign - "$app" 2>/dev/null; rm -rf "/Applications/$1.app"; cp -R "$app" /Applications/
}
listed() { /System/Library/CoreServices/pbs -dump_pboard 2>/dev/null | grep -c "org.example.capture.$1\"" ; }
log() { cat "${TMPDIR:-/tmp}/org.example.capture.$1.txt" 2>/dev/null || find /var/folders "$HOME/Library/Containers" -name "org.example.capture.$1.txt" -exec cat {} \; 2>/dev/null; }

say "一、装进“应用程序”，不打开，看多久登记上"
install svc "Ask Shion" '<key>NSRequiredContext</key><dict/>'
for i in 1 2 3 4 5 6 7 8 9 10; do echo "第 $i 秒：$(listed svc)"; [ "$(listed svc)" -gt 0 ] && break; sleep 1; done
/System/Library/CoreServices/pbs -dump_pboard 2>/dev/null | python3 -c "import re,sys; s=sys.stdin.read(); [print(b) for b in re.split(r'\n    \},\n', s) if 'org.example.capture.svc' in b]" | tee "$OUT/registered-1.txt"
say "二、App 没开着，直接叫服务"
pgrep -fl svc.app; "$W/perform" "Ask Shion" "选中的一段：山田さん"; sleep 2; pgrep -fl svc.app; log svc; shot perform-cold
say "三、App 开着，再叫一次；用中文名、日文名叫"
"$W/perform" "Ask Shion" "第二次"; "$W/perform" "问 Shion（中）" "用中文名叫"; "$W/perform" "Shion に聞く（日）" "用日文名叫"; sleep 1; log svc
menu() { osascript -l JavaScript -e '
    const p=Application("System Events").processes.byName("'"$1"'"); const app=p.menuBars[0].menuBarItems[1].menus[0];
    const names=app.menuItems.name(); const i=names.findIndex(n=>/^(Services|服务|サービス)$/.test(n||"")); const sub=app.menuItems[i].menus[0];
    names[i]+": "+sub.menuItems().map(m=>{let k="",f=""; try{k=m.attributes.byName("AXMenuItemCmdChar").value()||""; f=m.attributes.byName("AXMenuItemCmdModifiers").value()}catch(e){}; return m.name()+(k?" 键"+k+"/"+f:"")}).join(" / ")' 2>&1 | tee -a "$OUT/menus.txt"; }
say "四、在别的 App 里选一段，看菜单里有没有，再真的点一次（英文界面，App 先关掉）"
serve; printf '要选中的一段：田中さんへ。' > "$W/sel.txt"
try() { # try <进程名> <怎么打开> <选中的动作…>
  local p=$1; shift; pkill -f svc.app; sleep 1; eval "$1" & sleep 9; eval "$2"; sleep 1; shot "in-$(echo "$p" | tr -d ' ')"; echo "[$p]"; menu "$p" | grep -o 'Ask Shion[^/]*' 
  : > "${TMPDIR:-/tmp}/org.example.capture.svc.txt"; osascript -e "tell application \"System Events\" to tell process \"$p\" to click menu item \"Ask Shion (en)\" of menu 1 of menu item \"Services\" of menu 1 of menu bar item 2 of menu bar 1" >/dev/null 2>&1; sleep 4; log svc | grep 服务来了; }
try TextEdit 'open -a TextEdit "$W/sel.txt"' 'hand key 0 cmd'
try Safari 'open -a Safari http://127.0.0.1:8123/page.html' 'hand key 0 cmd'
try "Google Chrome" 'open -a "Google Chrome" http://127.0.0.1:8123/page.html --args --no-first-run --no-default-browser-check --use-mock-keychain' 'hand key 0 cmd'
try firefox 'firefox_open; sleep 5' 'hand key 0 cmd'
cupsfilter "$W/sel.txt" > "$W/sel.pdf" 2>/dev/null; ls -la "$W/sel.pdf"
try Preview 'open -a Preview "$W/sel.pdf"' 'hand key 0 cmd'
try Terminal 'open -a Terminal' 'hand key 0 cmd'
say "五、系统语言换成中文、日文，菜单里叫什么（要重新扫一遍才换）"
for l in zh-Hans-CN ja-JP; do
  defaults write -g AppleLanguages "($l, en)"; killall cfprefsd; sleep 1; /System/Library/CoreServices/pbs -flush; /System/Library/CoreServices/pbs -update; sleep 3
  pkill -x TextEdit; sleep 1; open -n -a TextEdit "$W/sel.txt" --args -ApplePersistenceIgnoreState YES; sleep 4; hand key 0 cmd; sleep 1; menu TextEdit | tr '/' '\n' | grep -i -E 'shion|^ *(服务|サービス)'
  hand rclick 500 300; sleep 1.5; shot "context-$l"; hand key 53; sleep 1
  /System/Library/CoreServices/pbs -dump_pboard 2>/dev/null | python3 -c "import re,sys; s=sys.stdin.read(); [print(re.search(r'NSMenuItem.*?\};', b, re.S)[0]) for b in re.split(r'\n    \},\n', s) if 'org.example.capture.svc' in b]"
done
defaults write -g AppleLanguages "(en)"; killall cfprefsd; /System/Library/CoreServices/pbs -flush; /System/Library/CoreServices/pbs -update
say "六、系统设置里这一项长什么样"
open "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts"; sleep 6; hand click 490 447; sleep 2; shot settings-services
exit 0
