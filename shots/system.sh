# 速问：粘贴、加号菜单、拍窗口、读网页、剪贴板、服务菜单
quick() { hand key 49 alt; sleep "${1:-1.5}"; }
qx() { WIN=quick ax "$@"; }
qclick() { local x y w h; read -r x y w h <<< "$(qx frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; hand click $((x + w / 2)) $((y + h / 2)); sleep "${2:-0.6}"; }
qwipe() { for _ in $(seq 20); do qx frame shion.quick.removeAttachment.0 | grep -q . || break; qx press shion.quick.removeAttachment.0 > /dev/null; sleep 0.2; done; }
qsay() { qx chips; echo "  输入框里：「$(qx value role:AXTextArea)」"; }
qmenu() { qclick shion.quick.attach 1; full "$1"; qx menus; hand key 53; sleep 0.5; }          # 点开加号，截图、念出每一项、收起
pick() { # pick <第几项，从 0 起，不算分隔线>：点开加号，用鼠标点那一项
  qclick shion.quick.attach 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep "${2:-1}"
}
textedit() { open -a TextEdit "$things/会议记录.txt"; sleep 3; in_front=$(front); }
over() { osascript -l JavaScript shots/windows.js | awk -F' \\| ' '$2 !~ /Window Server|Dock/ {print "  层"$1, $2, $5, $6}' | head -"${1:-8}"; }

for kind in plain fixed; do
  say "一、速问里按 ⌘V（${kind}）"; use $kind; fresh; start; textedit; echo "前台 $in_front"; quick; [ $kind = plain ] && { qx tree > "$OUT/tree-quick.txt"; full quick-0-open; }
  echo "- 只有图（系统截图到剪贴板）"; screencapture -c -x -R 200,200,400,300; board types; hand key 9 cmd; sleep 2; qsay; full "quick-paste-$kind-1-screenshot"; qwipe
  echo "- 访达那样放一个文件"; board files "$things/合照.jpg"; hand key 9 cmd; sleep 2; qsay; full "quick-paste-$kind-2-file"; qwipe
  echo "- 表格里几格，文字带图"; board table "$things/clip.png"; hand key 9 cmd; sleep 1.5; qsay; full "quick-paste-$kind-3-table"; hand key 0 cmd; hand key 51; sleep 0.4
done

say "二、速问的加号菜单"; use plain; fresh; pkill -x Safari; board empty; start; textedit
quick; echo "- 剪贴板空着、没有浏览器"; qmenu quick-menu-1-empty
echo "- 面板开着不收，去访达复制一个文件，回来点加号"; finder_copy "$things/会议记录.txt"; board types; over 4; qmenu quick-menu-2-copied-while-open
echo "- 收起来，再呼出"; qclick role:AXTextArea 0.4; hand key 53; sleep 1; quick; qmenu quick-menu-3-reopened
(cd "$things" && printf '<!doctype html><meta charset="utf-8"><title>山田的来信</title><h1>试验页</h1><p>第一段，田中さんへ。</p>' > page.html; nohup python3 -m http.server 8123 --bind 127.0.0.1 > /dev/null 2>&1 &); sleep 1
echo "- 面板开着，把 Safari 放到前面，再点加号"; open -a Safari http://127.0.0.1:8123/page.html; sleep 7; qmenu quick-menu-4-safari-while-open
echo "- 收起来，再呼出，Safari 在最前面"; qclick role:AXTextArea 0.4; hand key 53; sleep 1; open -a Safari; sleep 1; quick; qmenu quick-menu-5-safari
echo "- 剪贴板里是图、是文字"; hand key 53; sleep 0.8; board image "$things/clip.png"; quick; qmenu quick-menu-6-image; hand key 53; sleep 0.8; board text "剪贴板里的一句话"; quick; qmenu quick-menu-7-text; hand key 53; sleep 0.8

say "三、从速问拍一个窗口"; textedit; quick; for k in 4 14 37 37 31; do hand key $k; done; sleep 0.5; qsay
pick 1 4; full quick-window-1-picker; echo "- 选取器出来了："; over 8; hand key 53; sleep 2.5; full quick-window-2-cancelled; echo "- 按 Esc 之后："; over 6; qsay; hand key 0; sleep 0.5; echo "- 接着打一个字："; qsay
pick 1 4; read -r x y w h <<< "$(osascript -l JavaScript shots/windows.js | awk -F' \\| ' '$2=="TextEdit" && $1==0 {split($5,a,","); if (a[3]>300) {print a[1], a[2], a[3], a[4]; exit}}')"; echo "- 文本编辑在 $x $y $w ${h}，点它"; hand click $((x + w / 2)) $((y + h / 2)); sleep 1; full quick-window-3-clicked; sleep 3; full quick-window-4-taken; over 6; qsay; hand key 11; sleep 0.5; echo "- 接着打一个字："; qsay

say "三半、从速问里选文件"; qwipe; pick 0 3; full quick-choose-1-panel; echo "- 选文件的窗口出来了："; over 8
hand key 5 cmd shift; sleep 1.2; board text "$things/会议记录.txt"; hand key 9 cmd; sleep 0.8; hand key 36; sleep 1.5; full quick-choose-2-found; hand key 36; sleep 3; full quick-choose-3-after; over 6; qsay; hand key 2; sleep 0.5; echo "- 接着打一个字："; qsay
echo "- 再开一次，按 Esc 不选了"; pick 0 3; hand key 53; sleep 2; full quick-choose-4-cancelled; over 6; qsay; hand key 14; sleep 0.5; echo "- 接着打一个字："; qsay

say "四、服务菜单（装上去的样子，什么都没改）"; hand key 53; sleep 0.6; quit; swiftc -swift-version 5 -O shots/perform.swift -o "$T/perform" 2>/dev/null
register() { /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"; /System/Library/CoreServices/pbs -flush; /System/Library/CoreServices/pbs -update; sleep 4; }
in_services() { # in_services <图名>：文本编辑里全选，看“服务”里有没有
  pkill -x TextEdit; sleep 1; open -n -a TextEdit "$things/会议记录.txt" --args -ApplePersistenceIgnoreState YES; sleep 3.5; hand key 0 cmd; sleep 0.8
  osascript -l JavaScript -e 'const p=Application("System Events").processes.byName("TextEdit"), app=p.menuBars[0].menuBarItems[1].menus[0]; const names=app.menuItems.name(), i=names.findIndex(n=>/^(Services|服务|サービス)$/.test(n||"")); names[i]+": "+app.menuItems[i].menus[0].menuItems().map(m=>m.name()+(m.enabled()?"":"（灰）")).join(" / ")' 2>&1 | cut -c1-600
  hand rclick 400 300; sleep 1.5; full "$1-context"; hand key 53; sleep 0.5
}
choose() { osascript -e "tell application \"System Events\" to tell process \"TextEdit\" to click menu item \"$1\" of menu 1 of menu item \"${2:-Services}\" of menu 1 of menu bar item 2 of menu bar 1" 2>&1 | cut -c1-200; }
unpair; rm -rf "$data"; register; plutil -extract NSServices json -o - "$app/Contents/Info.plist"; echo; ls "$app/Contents/Resources/zh-Hans.lproj"
/System/Library/CoreServices/pbs -dump_pboard 2>/dev/null | python3 -c "import re,sys; s=sys.stdin.read(); print([b for b in re.split(r'\n    \},\n', s) if 'shion' in b.lower()][:1] or '没登记上')"
in_services services-1-plain; echo "点它：$(choose 'Ask Shion')"; sleep 6; pid=$(pgrep -nx $name || echo 0); full services-2-plain-chosen; echo "开着：$pid"; [ "$pid" != 0 ] && qsay
echo "- App 开着时直接叫一次服务"; start; "$T/perform" "Ask Shion" "选中的一段：山田さん"; sleep 3; full services-3-perform; qsay
say "五、服务菜单（补上 NSRequiredContext 和三种语言的名字）"; quit
plutil -insert NSServices.0.NSRequiredContext -json '{}' "$app/Contents/Info.plist"
for l in "en|Ask Shion" "ja|Shion に聞く" "zh-Hans|问 Shion"; do printf '"Ask Shion" = "%s";\n' "${l#*|}" > "$app/Contents/Resources/${l%%|*}.lproj/ServicesMenu.strings"; done
codesign --force --deep --sign - "$app" 2>/dev/null; register; plutil -extract NSServices json -o - "$app/Contents/Info.plist"; echo
in_services services-4-fixed; echo "点它：$(choose 'Ask Shion')"; sleep 6; pid=$(pgrep -nx $name || echo 0); full services-5-fixed-chosen; echo "开着：$pid"; [ "$pid" != 0 ] && qsay
