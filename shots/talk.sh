# 发出去以后：样例里的各种样子，再对着顶替的服务端真的发一次
paste() { hand key 9 cmd; sleep "${1:-2}"; }
long_name="$things/2026年度冬学期 研究计划书 第三章 方法部分 过去时修改版 山田老师批注 最终版（真的最终版）v12.docx"
use plain; python3 shots/filesamples.py "$T/samples"
say "一、样例里的各种样子"
for round in "zh-Hans light files-done 1080 900" "zh-Hans dark files-done 1080 900" "zh-Hans light files-phases 1080 900" "zh-Hans dark files-phases 1080 900" "zh-Hans light files-failed 1080 900" "zh-Hans light files-many 1080 900" "ja light files-done 780 700" "ja light files-phases 780 700" "en light files-phases 780 700" "en light files-failed 780 700" "zh-Hans light files-many 780 700"; do
  read -r TONGUE shade sample w h <<< "$round"; look "$shade"; start --shion-sample "$T/samples/$sample.jsonl"; size "$w" "$h"; shot "talk-$sample-$TONGUE-$shade-$w"
  [ "$round" = "zh-Hans light files-phases 1080 900" ] && ax tree > "$OUT/tree-talk-phases.txt"; [ "$round" = "zh-Hans light files-done 1080 900" ] && ax tree > "$OUT/tree-talk-done.txt"
done
echo "- 仓库里那份 08-attachments"; look light; TONGUE=zh-Hans start --shion-sample "$PWD/protocol/fixtures/08-attachments.jsonl"; size 1080 735; shot talk-fixture08

say "二、真的发：慢慢传、撤回、再发"; TONGUE=zh-Hans; fresh; start; size 1080 800; ctl 'speed=2500000&queue=1.5&think=1.5&gap=0.15&unread='
choose_model() { click shion.desk.composer.model 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
choose_model 0; board files "$things/大图 20MB.png" "$things/照片 4000.jpg" "$things/会议记录.txt"; click role:AXTextArea 0.4; paste 4; sys 'keystroke "check these three"' > /dev/null; sleep 0.5; shot send-0-draft; hand key 36
sleep 0.8; shot send-1-start; sleep 2; shot send-2-uploading; ax tree | grep -E 'talk\.|AXProgress' | cut -c1-260; sleep 2.5; shot send-3-uploading
echo "- 传到一半，又写了一句"; click role:AXTextArea 0.3; sys 'keystroke "one more thing"' > /dev/null; sleep 0.6; shot send-4-typing-meanwhile
id=$(ax tree | grep -o 'shion.talk.withdraw.[0-9a-z-]*' | head -1); echo "- 点撤回 $id"; click "$id" 1.2; shot send-5-withdrawn; ax chips; echo "  输入框里：「$(ax value role:AXTextArea)」"
echo "- 再发一次，这回传得快"; ctl 'speed=0'; click role:AXTextArea 0.3; hand key 36; sleep 1; shot send-6-queued; sleep 1.6; shot send-7-running; sleep 5; shot send-8-done; ax tree | grep -E 'talk\.' | cut -c1-260
echo "- 点对话里的图"; id=$(ax tree | grep -o 'shion.talk.file.[0-9a-z-]*\.1' | head -1); [ -n "$id" ] || id=$(ax tree | grep -o 'shion.talk.askedFiles.[0-9a-z-]*' | head -1); click "$id" 4; full send-9-opened; echo "  前台 $(front)"; pkill -x Preview; to_app
say "三、排着队，标了没读"; ctl 'hold=1&unread=true'; board files "$things/会议记录.txt" "$things/录音 12-24.m4a"; click role:AXTextArea 0.4; paste; hand key 36; sleep 2.5; shot unread-1-queued; ctl 'hold=&think=3'; sleep 3; shot unread-2-running; sleep 5; shot unread-3-done
say "四、服务端说太大"; ctl 'refuse=413:file_too_large&unread='; board files "$things/note.md"; click role:AXTextArea 0.4; paste; hand key 36; sleep 2.5; shot refused-1; id=$(ax tree | grep -o 'shion.talk.takeBack.[0-9a-z-]*' | head -1); click "$id" 1; shot refused-2-back; ax chips; ctl 'refuse='; wipe
say "五、她答的时候，提问里带着大图要花多少力气"
busy() { # busy <图名> <说明> <带什么…>
  local n=$1 what=$2; shift 2; fresh; start; size 1080 800; choose_model 0; ctl 'speed=0&queue=0.2&think=0.5&words=260&gap=0.04'; click role:AXTextArea 0.4
  [ $# -gt 0 ] && { board files "$@"; paste 4; }; sys 'keystroke "go"' > /dev/null; hand key 36; sleep 4
  local before after; before=$(ps -o cputime= -p "$pid"); sample "$pid" 4 1 -mayDie -file "$OUT/sample-answer-$n.txt" > /dev/null 2>&1; after=$(ps -o cputime= -p "$pid")
  echo "- ${what}：处理器用时 $before → ${after}；占内存 $(footprint "$pid" 2>/dev/null | grep -o 'Footprint: [0-9.]* [KMG]B' | head -1)"; python3 shots/stacks.py "$OUT/sample-answer-$n.txt"; shot "answer-$n"
}
busy none "什么都没带"; busy photo "一张 4000×4000 的照片" "$things/照片 4000.jpg"; busy three "照片、20 MB 的 PNG、小图" "$things/照片 4000.jpg" "$things/大图 20MB.png" "$things/合照.jpg"
say "六、速问里带着附件发"; fresh; start; ctl 'words=12&gap=0.05&think=0.8&unread=true&speed=2000000'; choose_model 0; hand key 49 alt; sleep 1.5; board files "$things/合照.jpg" "$things/录音 12-24.m4a" "$long_name"; paste 2.5; full quicktalk-1-draft; sys 'keystroke "what is in these"' > /dev/null; hand key 36; sleep 1; full quicktalk-2-sending; sleep 6; full quicktalk-3-done
