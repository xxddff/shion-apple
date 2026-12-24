#!/bin/bash
# 把几条审阅意见在真 Mac 上走一遍，只打印看到的。前面的编译和布景由 run.sh 做好
app=$1 name=$2 T="$RUNNER_TEMP/samples"
sys() { osascript -e "tell application \"System Events\" to $1" 2>&1; }
in_app() { osascript -e "tell application \"System Events\" to tell process \"$name\" to $1" 2>&1; }
start() { pkill -x "$name"; sleep 1; open -n "$app" --args -ApplePersistenceIgnoreState YES --shion-lang zh-Hans "$@"; for _ in $(seq 40); do [ -n "$(osascript -l JavaScript shots/window.js "$(pgrep -nx "$name" || echo 0)")" ] && break; sleep 0.25; done; sleep 2; }
front() { sys 'get name of first process whose frontmost is true'; }
order() { osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(17, 0))).filter(w => w.kCGWindowLayer == 0 || w.kCGWindowOwnerName == "'"$name"'").map(w => w.kCGWindowOwnerName + " " + w.kCGWindowBounds.Width + "x" + w.kCGWindowBounds.Height + " 层" + w.kCGWindowLayer).join(" | ")'; }
typed() { osascript -l JavaScript -e 'const w = Application("System Events").processes.byName("'"$name"'").windows[0]; w.entireContents().filter(e => { try { return e.role() == "AXTextArea" } catch (e) { return false } }).map(e => e.value()).join(" / ")' 2>&1; }
press() { osascript -l JavaScript -e 'const w = Application("System Events").processes.byName("'"$name"'").windows[0]; const b = w.entireContents().filter(e => { try { return e.role() == "AXButton" && [e.title(), e.description(), e.name()].join(" ").includes("'"$1"'") } catch (e) { return false } }); b.length ? (b[0].actions.byName("AXPress").perform(), "按了") : "没找到按钮"' 2>&1; }
shot() { screencapture -x "$OUT/$1.png"; }

echo "=== 一、关掉主窗，App 还在不在"
start; sys 'keystroke "w" using command down' > /dev/null; sleep 3; pgrep -x "$name" > /dev/null && echo "还在，窗口：$(order)" || echo "App 退出了"

echo "=== 二、别的 App 在前面时呼出随手问，再收起"
echo "随便写点东西" > "$RUNNER_TEMP/note.txt"
start --shion-sample "$T/rich.jsonl"; open -a TextEdit "$RUNNER_TEMP/note.txt"; sleep 3
echo "呼出前，前台：$(front)；从前到后：$(order)"
sys 'keystroke space using option down' > /dev/null; sleep 2; shot verify-quick-over-textedit
echo "呼出后，前台：$(front)；从前到后：$(order)"
sys 'key code 53' > /dev/null; sleep 2
echo "按 Esc 后，前台：$(front)；从前到后：$(order)"
pkill -x TextEdit

echo "=== 三、写了字再点开场建议"
start; sys 'keystroke "my long pasted draft"' > /dev/null; sleep 1; echo "写好：$(typed)"
echo "点“推敲一段草稿”：$(press 推敲一段草稿)"; sleep 1; echo "现在：$(typed)"; shot verify-starter
sys 'keystroke "z" using command down' > /dev/null; sleep 1; echo "按 ⌘Z：$(typed)"

echo "=== 四、没配对时写了字，按 ⌘N"
start; sys 'keystroke "keep these words"' > /dev/null; sleep 1; echo "写好：$(typed)"
sys 'keystroke "n" using command down' > /dev/null; sleep 1; echo "按 ⌘N 后：$(typed)"

echo "=== 五、没配对时写了字，退出再打开"
start; sys 'keystroke "still here after quit"' > /dev/null; sleep 2; echo "写好：$(typed)"
sys 'keystroke "q" using command down' > /dev/null; sleep 3; start; echo "再打开：$(typed)"

echo "=== 六、最小的窗口，正在答，又写了字"
start --shion-sample "$T/running.jsonl"; in_app 'set {position of window 1, size of window 1} to {{40, 40}, {780, 540}}' > /dev/null; sleep 1
sys 'keystroke "one more thing"' > /dev/null; sleep 1; shot verify-narrow; pkill -x "$name"

echo "=== 七、收起侧栏，再放出来"
start --shion-sample "$T/rich.jsonl"; shot verify-sidebar-1
sys 'keystroke "s" using {control down, command down}' > /dev/null; sleep 1.5; shot verify-sidebar-2
sys 'keystroke "s" using {control down, command down}' > /dev/null; sleep 1.5; shot verify-sidebar-3

echo "=== 八、每个按钮对外叫什么"
osascript -l JavaScript shots/buttons.js "$name"

echo "=== 九、没配对时打开配对设置，点完成"
start; osascript -l JavaScript shots/buttons.js "$name"
sys 'keystroke "," using command down' > /dev/null; sleep 2; shot verify-pairing
echo "弹出页：$(in_app 'count sheets of window 1')；窗口：$(in_app 'name of every window')"
echo "点完成：$(osascript -l JavaScript -e 'const p = Application("System Events").processes.byName("'"$name"'"); const all = p.windows().flatMap(w => w.entireContents()); const b = all.filter(e => { try { return e.role() == "AXButton" && [e.title(), e.description(), e.name()].join(" ").includes("完成") } catch (x) { return false } }); b.length ? (b[0].actions.byName("AXPress").perform(), "按了") : "没找到按钮"' 2>&1)"; sleep 1.5; shot verify-pairing-done
echo "弹出页：$(in_app 'count sheets of window 1')；窗口：$(in_app 'name of every window')"
pkill -x "$name"
