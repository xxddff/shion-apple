#!/bin/bash
# 随手问的几种写法，带着输入法在真窗口里走一遍。用法：quick.sh <写法> <App> <进程名>
v=$1 app=$2 name=$3 T="$RUNNER_TEMP/samples"
sys() { osascript -e "tell application \"System Events\" to $1" 2>&1; }
front() { sys 'get name of first process whose frontmost is true'; }
windows() { osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(17, 0))).filter(w => w.kCGWindowLayer < 24 || w.kCGWindowLayer > 26).map(w => w.kCGWindowOwnerName + " " + w.kCGWindowBounds.Width + "x" + w.kCGWindowBounds.Height + " 层" + w.kCGWindowLayer).join(" | ")'; }
text() { osascript -l JavaScript -e 'Application("System Events").processes.byName("'"$name"'").windows().filter(w => { try { return w.size()[1] < 500 } catch (e) { return false } }).flatMap(w => w.entireContents()).filter(e => { try { return e.role() == "AXTextArea" } catch (e) { return false } }).map(e => e.value()).join(" / ")' 2>&1; }
shot() { screencapture -x "$OUT/quick-$v-$1.png"; }
key() { sys "keystroke \"$1\"" > /dev/null; }
echo "随便写点东西" > "$RUNNER_TEMP/note.txt"; [ -x "$RUNNER_TEMP/ime" ] || swiftc -O shots/ime.swift -o "$RUNNER_TEMP/ime"
"$RUNNER_TEMP/ime" com.apple.keylayout.ABC > /dev/null
pkill -x "$name"; sleep 1; open -n "$app" --args -ApplePersistenceIgnoreState YES --shion-lang zh-Hans --shion-sample "$T/rich.jsonl"; sleep 5
open -a TextEdit "$RUNNER_TEMP/note.txt"; sleep 3
echo "=== $v"
echo "呼出前 前台 $(front)；$(windows)"
sys 'keystroke space using option down' > /dev/null; sleep 2; shot open
echo "呼出后 前台 $(front)；$(windows)"
key abc; sleep 0.5; echo "英文 abc：$(text)"
printf 'PASTED' | pbcopy; sys 'keystroke "v" using command down' > /dev/null; sleep 0.5; echo "⌘V：$(text)"
sys 'keystroke "a" using command down' > /dev/null; sys 'key code 51' > /dev/null; sleep 0.5; echo "⌘A 再删：$(text)"
codes() { case $1 in nihao) echo 45 34 4 0 31 ;; nihongo) echo 45 34 4 31 45 5 31 ;; esac; }   # 按键位打，才会经过输入法
note() { osascript -l JavaScript -e 'Application("TextEdit").documents[0].text()' 2>&1 | tr '\n' ' '; }
sys 'key code 53' > /dev/null; sleep 1
for mode in "拼音 com.apple.inputmethod.SCIM com.apple.inputmethod.SCIM.ITABC nihao" "日文 com.apple.inputmethod.Kotoeri.RomajiTyping com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese nihongo"; do
  set -- $mode; "$RUNNER_TEMP/ime" "$2" "$3" | tail -1; sleep 1
  open -a Finder; sleep 1.5; open -a TextEdit; sleep 1.5      # 换一次焦点，输入法才真的换过来
  for c in $(codes "$4"); do sys "key code $c" > /dev/null; sleep 0.2; done; sleep 1.2; shot "$1-文本编辑"
  echo "$1，在文本编辑里打 $4：$(note)；$(windows)"
  sys 'key code 49' > /dev/null; sleep 0.8; sys 'key code 36' > /dev/null; sleep 0.8; echo "  选好：$(note)"
  sys 'keystroke space using option down' > /dev/null; sleep 2
  for c in $(codes "$4"); do sys "key code $c" > /dev/null; sleep 0.2; done; sleep 1.2; shot "$1-面板"
  echo "$1，在面板里打 $4：$(text)；$(windows)"
  sys 'key code 49' > /dev/null; sleep 0.8; shot "$1-面板-空格"; sys 'key code 36' > /dev/null; sleep 0.8; echo "  选好：$(text)；前台 $(front)"
  sys 'keystroke "a" using command down' > /dev/null; sys 'key code 51' > /dev/null; sys 'key code 53' > /dev/null; sleep 1.5
  echo "  收起后前台 $(front)"
done
sys 'keystroke space using option down' > /dev/null; sleep 1
"$RUNNER_TEMP/ime" com.apple.keylayout.ABC | tail -1; sleep 1
sys 'key code 53' > /dev/null; sleep 2; shot closed
echo "收起后 前台 $(front)；$(windows)"
pkill -x TextEdit; pkill -x "$name"
