# “服务”菜单在中文、日文系统里叫什么。整台机器换语言，让系统重新登记一遍；旁边 Apple 自己的几项当对照
use plain; ls "$app/Contents/Resources/zh-Hans.lproj" "$app/Contents/Resources/ja.lproj"
swiftc -swift-version 5 -O shots/perform.swift -o "$T/perform" 2>/dev/null
names() { osascript -l JavaScript -e 'const p=Application("System Events").processes.byName("TextEdit"), app=p.menuBars[0].menuBarItems[1].menus[0]; const n=app.menuItems.name(), i=n.findIndex(s=>/^(Services|服务|サービス)$/.test(s||"")); n[i]+"： "+app.menuItems[i].menus[0].menuItems().map(m=>m.name()+(m.enabled()?"":"（灰）")).join(" / ")' 2>&1 | cut -c1-900; }
for lang in en zh-Hans ja; do
  say "系统语言 $lang"; pkill -x TextEdit; defaults write -g AppleLanguages -array "$lang"; killall cfprefsd 2>/dev/null; sleep 1
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
  killall pbs 2>/dev/null; rm -f ~/Library/Caches/com.apple.nsservicescache.plist; /System/Library/CoreServices/pbs -flush; /System/Library/CoreServices/pbs -update; sleep 5
  /System/Library/CoreServices/pbs -dump 2>/dev/null | grep -iE -A12 'shion' | grep -iE 'default|askShion|NSMenuItem' | head -5
  open -n -a TextEdit "$things/会议记录.txt" --args -ApplePersistenceIgnoreState YES; sleep 4; hand key 0 cmd; sleep 0.8; names; hand rclick 400 300; sleep 1.5; full "services-$lang"; hand key 53; sleep 0.5
done
say "点中文名那一项"; pkill -x TextEdit; defaults write -g AppleLanguages -array zh-Hans; killall cfprefsd 2>/dev/null; sleep 1; killall pbs 2>/dev/null; rm -f ~/Library/Caches/com.apple.nsservicescache.plist; /System/Library/CoreServices/pbs -flush; /System/Library/CoreServices/pbs -update; sleep 4
open -n -a TextEdit "$things/会议记录.txt" --args -ApplePersistenceIgnoreState YES; sleep 4; hand key 0 cmd; sleep 0.8
osascript -l JavaScript -e 'const p=Application("System Events").processes.byName("TextEdit"), app=p.menuBars[0].menuBarItems[1].menus[0]; const n=app.menuItems.name(), i=n.findIndex(s=>/^(Services|服务|サービス)$/.test(s||"")); const m=app.menuItems[i].menus[0].menuItems().find(m=>/Shion/.test(m.name())); const t=m.name(); m.click(); t' 2>&1 | cut -c1-200; sleep 7; pid=$(pgrep -nx $name || echo 0); full services-chosen; echo "开着：$pid"; WIN=quick ax chips; WIN=quick ax value role:AXTextArea
