# 草稿条的样子：几份、多长的名字、窗口多小、深色浅色、三种语言；选文件、拖文件、键盘
paste() { hand key 9 cmd; sleep "${1:-2}"; }
long_zh="$things/2026年度冬学期 研究计划书 第三章 方法部分 过去时修改版 山田老师批注 最终版（真的最终版）v12.docx"
long_ja="$things/令和8年度 研究計画書（第三章・方法）山田先生コメント反映済み 最終版の最終版 v12.docx"
long_en="$things/Winter term research plan - chapter 3 methods, past tense, with Prof. Yamada's comments, final FINAL v12.docx"
use plain
for round in "zh-Hans light $long_zh" "zh-Hans dark $long_zh" "ja light $long_ja" "en dark $long_en"; do
  read -r TONGUE shade long <<< "$round"; say "一、草稿条 $TONGUE $shade"; look "$shade"; fresh; start; size 780 540; tag=$TONGUE-$shade; click role:AXTextArea 0.4
  board files "$things/合照.jpg"; paste; shot "strip-$tag-1"
  board files "$long" "$things/成绩 第二批.csv"; paste; shot "strip-$tag-3"
  board files "$things/图 1 分组示意.png" "$things/申请书 签过字的.pdf" "$things/会议记录.txt" "$things/スケジュール.xlsx" "$things/発表スライド.key" "$things/录音 12-24.m4a" "$things/演示.mov" "$things/资料.zip" "$things/note.md"; paste 3; ax chips; shot "strip-$tag-12"
  size 1080 735; shot "strip-$tag-12-wide"
  if [ "$TONGUE" = zh-Hans ] && [ "$shade" = light ]; then
    echo "- 滚到最后面"; read -r x y w h <<< "$(ax frame shion.desk.composer.attachment.1)"; osascript -l JavaScript shots/scroll.js $((x + 40)) $((y + 10)) 0 1; "$tools/hand" scrollx $((x + 40)) $((y + 10)) -60 20; sleep 0.8; shot "strip-$tag-12-scrolled"
    echo "- 换成不读图的模型，再写几行字"; click shion.desk.composer.model 1; full menu-model; "$tools/ax" item "$pid" 1 > "$T/item"; cat "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 1; size 780 540
    click role:AXTextArea 0.3; for _ in 1 2 3 4 5 6; do sys 'keystroke "a few more words here"' > /dev/null; hand key 36 shift; done; board files "$things/一个文件夹"; paste; shot crowded-small; ax tree > "$OUT/tree-crowded.txt"; size 1080 735; shot crowded-wide
  fi
done
look light; TONGUE=zh-Hans; fresh; start
say "二、内容一样、名字不同的两份，拿掉一份；同一份贴两次；空文件；文件夹"
click role:AXTextArea 0.4; board files "$things/同一份 甲.txt" "$things/同一份 乙.txt"; paste; ax chips; click shion.desk.composer.removeAttachment.0 0.8; echo "拿掉第一份："; ax chips; shot twin-removed
board files "$things/同一份 乙.txt"; paste; echo "同一份再贴一次："; ax chips; board files "$things/空文件.txt"; paste; echo "空文件："; ax chips
board files "$things/一个文件夹"; paste; echo "文件夹："; ax chips; ax find 读不了; shot folder-refused; wipe

say "三、选文件"
click shion.desk.composer.attach 1; "$tools/ax" item "$pid" 0 > "$T/item"; cat "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 2.5; shot choose-1-panel
hand key 5 cmd shift; sleep 1.2; board text "$things/"; hand key 9 cmd; sleep 0.8; hand key 36; sleep 1.5; hand key 0 cmd; sleep 0.8; full choose-2-selected; hand key 36; sleep 3.5; full choose-3-after; ax chips
echo "焦点在：$(ax focused)"; hand key 4; hand key 34; sleep 0.6; echo "  马上打字：「$(ax value role:AXTextArea)」"; wipe

say "四、从访达拖进来"; size 780 640; open "$things"; sleep 2.5
osascript -e 'tell application "System Events" to tell process "Finder" to set {position of window 1, size of window 1} to {{860, 60}, {620, 620}}' > /dev/null 2>&1; sleep 1; finder=$(pgrep -x Finder)
at() { "$tools/ax" find "$finder" "$1" | grep -v 'Window' | head -1 | sed 's/.*@\([-0-9]*\),\([-0-9]*\) \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/'; }
drop() { # drop <图名> <文件名> <放到哪：x y>：拖过去，松手前截一张，松手后再截一张
  local x y w h; read -r x y w h <<< "$(at "$2")"; echo "- $2 在 ${x:-?} ${y:-?}，拖到 $3 $4"; [ -n "${x:-}" ] || return
  hand drag $((x + 12)) $((y + h / 2)) "$3" "$4" 2500 & sleep 2.6; full "$1-hover"; wait $!; sleep 2; full "$1-dropped"; ax chips; echo "  焦点在：$(ax focused | cut -c1-120)；前台 $(front)"
}
read -r x y w h <<< "$(ax frame role:AXTextArea)"; drop drag-1-text 会议记录.txt $((x + w / 2)) $((y + h / 2))
read -r x y w h <<< "$(ax frame shion.desk.composer.attach)"; drop drag-2-card note.md $((x + 260)) $((y - 6))
drop drag-3-above 资料.zip 420 150; pkill -x Finder; to_app; wipe

say "五、只用键盘"; board files "$things/会议记录.txt" "$things/note.md"; click role:AXTextArea 0.4; paste
walk() { for i in $(seq "$1"); do hand key 48 ${2:-}; sleep 0.25; echo "  $i $(ax focused | cut -c1-150)"; done; }
echo "- 平常的设置，在输入框里按 Tab"; walk 3; echo "  输入框里：「$(ax value role:AXTextArea | cat -A | head -2)」"; hand key 0 cmd; hand key 51
echo "- 平常的设置，按 ⌃Tab"; walk 4 ctrl
defaults write -g AppleKeyboardUIMode -int 2; start; sleep 1; click role:AXTextArea 0.4; echo "- 打开“键盘导航”以后，按 ⌃Tab"; walk 12 ctrl; shot keyboard-ring
echo "- 转到加号上按空格"; for i in $(seq 25); do ax focused | grep -q 'composer.attach' && break; hand key 48 ctrl; sleep 0.2; done; echo "  $(ax focused | cut -c1-150)"; hand key 49; sleep 1; full keyboard-menu; ax menus; hand key 53; sleep 0.4
echo "- 转到第一份的叉上按空格"; for i in $(seq 25); do ax focused | grep -q 'removeAttachment.0' && break; hand key 48 ctrl; sleep 0.2; done; echo "  $(ax focused | cut -c1-150)"; hand key 49; sleep 0.8; ax chips; echo "  之后焦点在：$(ax focused | cut -c1-150)"; defaults delete -g AppleKeyboardUIMode
