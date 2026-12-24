# 查网页、开网页、引用网页：各种样子，快照和原网址真的打得开，取不回来怎么说，复制出去是什么样
use "${KIND:-plain}"; S="$T/samples"; python3 shots/samples.py "$S" > /dev/null; python3 shots/websamples.py "$S"
sample() { start --shion-sample "$S/$1.jsonl"; size "$2" "$3"; }
keys() { sys "keystroke \"$1\"" > /dev/null; }
choose_model() { click shion.desk.composer.model 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
nth() { ax tree | grep -o "$1[0-9A-Za-z._-]*" | awk '!seen[$0]++' | sed -n "$2p"; }       # 第几个带这种标识的
where_now() { echo "  前台 $(front)；窗口 $(osascript -l JavaScript shots/windows.js | grep -iE 'textedit|safari|chrome|firefox' | head -2 | cut -c1-90 | tr '\n' ';')"; }

say "一、样子"
for round in "web-short zh-Hans light 1080 735" "web-running zh-Hans dark 780 640" "web-running en light 780 640" "web-many ja light 780 640" "web-many en dark 1080 735"; do read -r file TONGUE shade w h <<< "$round"; look "$shade"; sample "$file" "$w" "$h"; shot "web-$file-$TONGUE-$shade"
  if [ $file = web-many ]; then g=$(nth shion.talk.searchGroup 1); echo "  收起来的那组：$g"; [ -n "$g" ] && click "$g" 0.8; for _ in 1 2 3; do osascript -l JavaScript shots/scroll.js 560 300 60 20; done; sleep 0.6; shot "web-$file-$TONGUE-open"; fi
done
say "二、出处的浮层"; for round in "zh-Hans light 1080 735" "ja dark 780 640" "en light 780 640"; do read -r TONGUE shade w h <<< "$round"; look "$shade"; sample web-short "$w" "$h"; click shion.talk.source.a1.1 1; shot "cite-$TONGUE-1"; hand key 53; sleep 0.6; click shion.talk.source.a1.2 1; shot "cite-$TONGUE-2"; hand key 53; sleep 0.4; done; TONGUE=zh-Hans; look light

say "三、真的打开"; ctl 'web=1&words=2&think=0.5&queue=0.1'; fresh; start; size 1080 735; choose_model 0; click role:AXTextArea 0.3; keys "opening hours"; hand key 36; sleep 1.2; shot real-1-running; sleep 5; shot real-2-done
echo "- 查看快照"; click "$(nth shion.talk.searchSnapshot 1)" 4; full real-3-snapshot; where_now; pkill -x TextEdit; to_app
echo "- 原网址"; click "$(nth shion.talk.searchLink 1)" 5; full real-4-link; where_now; grep 打开了原网址 "$OUT/standin.log" | tail -1; pkill -x Safari; to_app
echo "- 取不回来的快照"; click "$(nth shion.talk.searchSnapshot 2)" 2; shot real-5-missing; ax tree | grep -o 'searchError.*' | head -1 | cut -c1-160
echo "- 正文里的小标"; read -r x y w h <<< "$("$tools/ax" find "$pid" "这家图书馆" | grep StaticText | head -1 | sed 's/.*@\([-0-9]*\),\([-0-9]*\) \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/')"; echo "  那一段在 ${x:-?},${y:-?} ${w:-?} 宽"; [ -n "${x:-}" ] && { hand click $((x + w - 23)) $((y + h / 2)); sleep 1.2; full real-6-badge; }
o=$(nth shion.talk.sourceOpen 1); l=$(nth shion.talk.sourceLink 1); echo "  浮层里：$o $l"; [ -n "$o" ] && { click "$o" 3; where_now; pkill -x TextEdit; to_app; }; [ -n "$l" ] && { [ -n "$(nth shion.talk.sourceLink 1)" ] || { hand click $((x + w - 23)) $((y + h / 2)); sleep 1.2; }; click "$l" 4; where_now; pkill -x Safari; to_app; }
echo "- 复制"; c=$(nth shion.talk.copy 1); ax press "$c" > /dev/null; sleep 0.8; pbpaste; echo; echo "--- 带格式"; osascript -e 'get the clipboard as «class HTML»' | sed 's/^«data HTML//; s/»$//' | xxd -r -p | cut -c1-1500; echo

say "四、速问里"; hand key 53; hand key 49 alt; sleep 1.5; keys "opening hours"; hand key 36; sleep 7; full quick-1; export WIN=quick; click "$(nth shion.talk.searchSnapshot 1)" 3; unset WIN; where_now; full quick-2; pkill -x TextEdit; ctl 'web='
