# 主窗口的草稿：粘贴、菜单会不会过时、带着大图打字

paste_into() { # paste_into <图名>：点进输入框，真的按 ⌘V
  click role:AXTextArea 0.5; echo "$(board types)"; echo "  “编辑”菜单里：$(ax key V)"; hand key 9 cmd; sleep 2; ax chips; echo "  输入框里：「$(ax value role:AXTextArea)」"; shot "$1"
}
for kind in fixed; do
  say "一、按 ⌘V（${kind}）"; use $kind; fresh; start; [ $kind = plain ] && ax tree > "$OUT/tree-empty.txt"
  echo "- 只有图（系统截图到剪贴板）"; screencapture -c -x -R 200,200,400,300; paste_into "paste-$kind-1-screenshot"
  if [ $kind = plain ]; then
    hand click 95 12; sleep 0.8; full paste-$kind-1-editmenu; hand key 53; sleep 0.3
    echo "- 用 System Events 再按一次 ⌘V"; click role:AXTextArea 0.4; sys 'keystroke "v" using command down' > /dev/null; sleep 1.5; ax chips
    echo "- 照菜单里说的做：⌃⇧⌘4 框一块，再 ⌘V"; hand key 21 cmd shift ctrl; sleep 1.5; hand drag 500 300 800 520; sleep 2; to_app; paste_into "paste-$kind-2-region"
  fi
  wipe; echo "- 访达里复制一个文件"; finder_copy "$things/会议记录.txt"; to_app; paste_into "paste-$kind-3-finder"
  wipe; echo "- 访达里复制一张图的文件"; finder_copy "$things/合照.jpg"; to_app; paste_into "paste-$kind-4-finder-image"
  wipe; echo "- 表格里复制几格：文字带着一张图"; board table "$things/clip.png"; paste_into "paste-$kind-5-table"
done
echo; echo "- 同一份 App，图放进剪贴板后点菜单里的“粘贴”（fixed）"; wipe; board image "$things/clip.png"; click role:AXTextArea 0.4; echo "  “编辑”菜单里：$(ax key V)"

menu_of() { # menu_of <图名> <标识>：点开加号菜单，截图、念出每一项，再收起
  click "$2" 1; full "$1"; ax menus; hand key 53; sleep 0.5
}
say "二、加号菜单会不会过时（fixed，新讨论）"; use fixed; fresh; pkill -x Safari; board empty; start
echo "- 剪贴板空着、没开浏览器时打开"; menu_of stale-1-empty shion.desk.composer.attach
echo "- 去访达里复制一个文件，回来再点开"; finder_copy "$things/会议记录.txt"; board types; to_app 1.5; menu_of stale-2-after-copy shion.desk.composer.attach
echo "- 点一下窗口空白处、再点开"; hand click 700 120; sleep 1; menu_of stale-3-after-click shion.desk.composer.attach
echo "- 打一个字再点开"; click role:AXTextArea 0.3; hand key 0; sleep 0.6; menu_of stale-4-after-typing shion.desk.composer.attach
echo "- 剪贴板换成图"; to_finder; board image "$things/clip.png"; to_app 1.5; menu_of stale-5-image shion.desk.composer.attach
echo "- 把 Safari 放到前面，再回来"; (cd "$things" && printf '<!doctype html><meta charset="utf-8"><title>山田的来信</title><h1>试验页</h1><p>第一段，田中さんへ。</p>' > page.html; nohup python3 -m http.server 8123 --bind 127.0.0.1 > /dev/null 2>&1 &); sleep 1
open -a Safari http://127.0.0.1:8123/page.html; sleep 7; to_app 1.5; full stale-6-safari-behind; menu_of stale-6-safari shion.desk.composer.attach
echo "- 再打一个字"; click role:AXTextArea 0.3; hand key 11; sleep 0.6; menu_of stale-7-safari-typed shion.desk.composer.attach
echo "- 退出 Safari，回来再点开"; pkill -x Safari; sleep 2; to_app 1.5; menu_of stale-8-safari-gone shion.desk.composer.attach

say "三、草稿里带着大图，打字跟不跟手"
feel() { # feel <图名> <说明>
  click role:AXTextArea 0.4; echo "- $2"; ax chips | tail -1
  "$tools/typing" "$pid" text 24 120; "$tools/typing" "$pid" text 40 0
  local before after; before=$(ps -o cputime= -p "$pid"); (sleep 0.3; "$tools/typing" "$pid" text 30 100 > /dev/null) & sample "$pid" 3 1 -mayDie -file "$OUT/sample-$1.txt" > /dev/null 2>&1; wait $!; after=$(ps -o cputime= -p "$pid")
  echo "  占内存 $(footprint "$pid" 2>/dev/null | grep -o 'Footprint: [0-9.]* [KMG]B' | head -1)；这 3 秒处理器用时 $before → $after"
  python3 shots/stacks.py "$OUT/sample-$1.txt"
}
for kind in plain fixed; do
echo "##### ${kind}"; use $kind
fresh; start; feel ${kind}-none "什么都没带"
board files "$things/图 1 分组示意.png"; hand key 9 cmd; sleep 1.5; feel ${kind}-small "一张小图（320×200）"
wipe; board files "$things/大图 20MB.png"; hand key 9 cmd; sleep 3; feel ${kind}-png20 "一张 20 MB 的 PNG（2650×2650）"; true
wipe; board files "$things/照片 4000.jpg"; hand key 9 cmd; sleep 3; feel ${kind}-jpg4000 "一张 4000×4000 的照片"; true
wipe; board files "$things/照片 4000.jpg" "$things/大图 20MB.png" "$things/合照.jpg"; hand key 9 cmd; sleep 4; feel ${kind}-three "照片、大图、小图一起"
done
