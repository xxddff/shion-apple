# 点正文里的小标，说明弹在哪；窗口小的时候撑不撑得出去；速问里。KIND=plain 是原样，fixed 是打了补丁的
S="$T/samples"; python3 shots/samples.py "$S" > /dev/null; python3 shots/citesamples.py "$S"; use "$KIND"; TONGUE=zh-Hans; look light
sample() { start --shion-sample "$S/$1.jsonl"; size "$2" "$3"; }
boxes() { sed 's/.*@\([-0-9]*\),\([-0-9]*\) \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/'; }
detail() { local x y w h; read -r x y w h <<< "$(ax tree | grep 'sourceDetail' | head -1 | boxes)"; [ -n "${x:-}" ] && echo "  说明在 $x,$y ${w}x$h" || echo "  没有说明"; }
fits() { # 发送按钮、侧栏在不在窗口里
  local n x y w h a b c d; read -r n x y w h <<< "$(osascript -l JavaScript shots/window.js "$pid")"; read -r a b c d <<< "$(ax frame shion.desk.composer.send)"
  echo "  窗口 ${x}..$((x + w))，发送按钮 ${a:-0}..$((${a:-0} + ${c:-0}))$([ $((${a:-0} + ${c:-0})) -gt $((x + w)) ] && echo '  ← 在窗外')"
}
spot() { # spot <图名> <段落开头的字> [离左边多远，不写就是末尾]：点那个小标，看说明弹在哪
  local x y w h; read -r x y w h <<< "$("$tools/ax" find "$pid" "$2" | grep StaticText | head -1 | boxes)"; [ -n "${x:-}" ] || { echo "  没找到 $2"; return; }
  local cx=$((x + ${3:-$((w - 9))})) cy=$((y + h / 2)); hand click $cx $cy; sleep 1.2; full "$1"; echo "  点在 $cx,$cy"; detail
}
top() { for _ in 1 2 3; do osascript -l JavaScript shots/scroll.js 700 400 60 40; done; sleep 1; }

say "一、窗口小的时候（${KIND}）"
for at in "780 540" "803 760" "1080 930"; do read -r w h <<< "$at"; echo "- $w x $h"; sample cites-short "$w" "$h"; shot "size-$w"; fits; done
if true; then
  for round in "ja light 803 760" "en dark 803 760" "zh-Hans dark 1080 930"; do read -r TONGUE shade w h <<< "$round"; look "$shade"; sample cites-short "$w" "$h"; shot "look-$TONGUE-$shade-$w"; fits; done
  TONGUE=zh-Hans; look light; sample cites-long 1080 930; shot look-long; sample cites-long 803 760; shot look-long-803; fits
fi

say "二、短回答"; sample cites-short 1080 930; echo "- 第一段的 [1]"; spot short-1 人数 41
echo "- 开着的时候打两个字"; echo "  焦点 $(ax focused | cut -c1-120)"; hand key 0; hand key 11; sleep 0.5; echo "  输入框里：「$(ax value role:AXTextArea)」"; detail
echo "- 按 Esc"; hand key 53; sleep 0.8; detail
echo "- 表格里的 [7] 开着，直接点列表里的 [3]"; spot short-7 三楼; spot short-3 两组随机分配; echo "- 点别处"; hand click 1000 800; sleep 0.8; detail
echo "- 表格里的 [6]"; spot short-6 不大; hand key 53; sleep 0.6
echo "- 底下那排点一条，再按 Esc"; ax press shion.talk.source.a1.3; sleep 1; full pill-3; detail; hand key 53; sleep 0.8; detail
echo "- 窗口矮"; size 1080 560; top; spot low-1 人数 41; hand key 53; sleep 0.5

sample cites-short 803 760; echo "- 窄窗口里点 [2?]"; spot narrow-2 计划招 193; hand key 53; sleep 0.5

say "三、长回答"; sample cites-long 1080 930; top; shot long-0; echo "- 最上面的 [1]"; spot long-1 人数 41
echo "- 开着的时候往下滚一点"; osascript -l JavaScript shots/scroll.js 700 400 -2 6; sleep 0.8; full long-2-scrolled; detail; hand key 53; sleep 0.6; detail

say "四、真的问一句，从小标打开原件"; id=$(shasum -a 256 "$things/会议记录.txt" | cut -d' ' -f1); n=$(stat -f %z "$things/会议记录.txt"); curl -s -X POST --data-binary "@$things/会议记录.txt" "http://127.0.0.1:8790/api/v1/files/$id?from=0&size=$n" > /dev/null; ctl "cite=$id&words=6"
fresh; start; size 1080 800; click shion.desk.composer.model 1; "$tools/ax" item "$pid" 0 > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8
click role:AXTextArea 0.4; sys 'keystroke "how many"' > /dev/null; hand key 36; sleep 5; shot real-0; spot real-1 人数 41; a=$(ax tree | grep -o 'shion.talk.sourceOpen.[^ ]*' | head -1); click "$a" 4; full real-2-opened; echo "  前台 $(front)"; pkill -x TextEdit; to_app

say "五、速问里"; hand key 53; sleep 0.4; hand key 49 alt; sleep 1.5; sys 'keystroke "how many"' > /dev/null; hand key 36; sleep 5; full quick-0
export WIN=quick; spot quick-1 人数 41; echo "- 按 Esc"; hand key 53; sleep 0.8; detail; full quick-2-esc; unset WIN
echo "- 长一点的，滚到上面再点"; ctl 'words=60&gap=0.02'; hand key 49 alt; sleep 0.8; pgrep -x $name > /dev/null; WIN=quick ax frame role:AXTextArea > "$T/box"; [ -s "$T/box" ] || { hand key 49 alt; sleep 1.2; WIN=quick ax frame role:AXTextArea > "$T/box"; }
read -r x y w h < "$T/box"; hand click $((x + 40)) $((y + h / 2)); sys 'keystroke "again"' > /dev/null; hand key 36; sleep 7; full quick-3-long; osascript -l JavaScript shots/scroll.js $((x + 100)) $((y + 160)) 30 40; sleep 0.8; full quick-4-top
export WIN=quick; spot quick-5 人数 41; hand key 53; sleep 0.5; unset WIN
