# 录音第二轮：改前改后各量一遍打字；右上角的 ● 点几下才灵；录着的时候开加号菜单；长稿子滚不滚得动；窄窗撑不撑破
S="$T/samples"; python3 shots/samples.py "$S" > /dev/null; python3 shots/recsamples.py "$S"
D=org.shion.reborn.mac; own="$HOME/Library/Application Support/ShionReborn"; name_of='录课|录音…|音声を録音|Record Audio'
voice() { defaults write $D try-recording -string "microphone=${1:-voice};computer=${2:-voice}"; }
clean() { fresh; rm -rf "$own"; defaults write $D org.shion.reborn.recordingConsentAcknowledged -bool "${1:-true}"; }
kept() { echo "  录音文件夹里 $(ls "$own/Recordings" 2>/dev/null | grep -c m4a) 段，草稿里 $(ax chips | tail -1 | tr -dc 0-9) 份"; }
pick() { local x y rest; read -r x y rest <<< "$("$tools/ax" itemnamed "$pid" "$1")"; case ${x:-} in ''|*[!0-9]*) echo "  菜单里没有 $1"; hand key 53; return 1;; esac; hand click "$x" "$y"; sleep "${2:-1}"; }
begin() { click shion.desk.composer.attach 0.8; pick "$name_of" "${1:-1.5}"; }
choose_model() { click shion.desk.composer.model 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
ext() { WIN=extra ax "$@"; }
eclick() { local x y w h; read -r x y w h <<< "$(ext frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; hand click $((x + w / 2)) $((y + h / 2)); sleep "${2:-0.8}"; }
dot() { ax bar | grep '右上角' | grep '●' | head -1; }
dot_click() { local box x y w h; box=$(dot); [ -n "$box" ] || { echo "  右上角没有 ●"; return 1; }; read -r x y w h <<< "${box##*｜}"; hand click $((x + w / 2)) $((y + h / 2)); sleep "${1:-1}"; }
keys() { sys "keystroke \"$1\"" > /dev/null; }
used() { local a b; a=$(ps -o cputime= -p "$pid"); sleep 8; b=$(ps -o cputime= -p "$pid"); echo "  $1，不碰它，8 秒里处理器：$a → $b"; }
clear_text() { click role:AXTextArea 0.3; hand key 0 cmd; sleep 0.1; hand key 51; sleep 0.4; }
voice; defaults write $D org.shion.reborn.recordingConsentAcknowledged -bool true

for kind in ${KINDS:-plain}; do use $kind; say "【${kind}】聊得很长的一段里，录着打字"
  start --shion-sample "$S/rec-long.jsonl"; size 1080 800; for round in 没在录 正在录 正在录第二遍; do [ $round = 正在录 ] && begin 2; clear_text; echo "- $round"; "$tools/typing" "$pid" text 60 70; done; used 正在录; shot "long-$kind"; click shion.record.discard 0.6; click shion.record.discard.confirm 1; used 没在录
  say "【${kind}】窄窗里的录音卡片"; TONGUE=ja; start --shion-sample "$S/rec-cards.jsonl"; size 780 700; shot "narrow-$kind-ja"; TONGUE=en; start --shion-sample "$S/rec-cards.jsonl"; size 780 700; shot "narrow-$kind-en"; TONGUE=zh-Hans
done

say "右上角的 ●，点几下才灵"
for how in 访达窗口 桌面 自己 关掉再开; do clean; start; size 1080 735; begin 2; case $how in 访达窗口) to_finder;; 桌面) hand click 1300 700; sleep 0.8;; 关掉再开) to_finder; dot_click 1; hand click 1300 700; sleep 1;; esac
  echo "- ${how}（前台 $(front)）"; dot_click 1.2; echo "  “放进草稿”在 $(ext frame shion.record.finish)，浮层 $(ext tree | grep -c 'record.popover') 个"; [ $how = 桌面 ] && full dot-before
  for n in 1 2 3; do eclick shion.record.finish 1.6 || break; if [ -z "$(dot)" ]; then echo "  第 $n 下就好了；前台 $(front)"; break; fi; echo "  第 $n 下没反应；前台 $(front)"; full "dot-$how-$n"; done; full "dot-after-$how"; kept
done

say "录着的时候开加号菜单，开三秒"; clean; start; size 1080 735; begin 3; click shion.desk.composer.attach 0.8; ax menus | head -12; read -r x y _ <<< "$("$tools/ax" item "$pid" 2)"; hand move "$x" "$y"; sleep 0.3; full plus-1; sleep 1.3; full plus-2; sleep 1.3; full plus-3; ax menus | head -8; hand key 53; sleep 0.4

say "很长的稿子"; ctl 'hear=0.1&segs=900&words=4'; clean; start; size 1080 900; choose_model 0; begin 5; click shion.record.finish 1.5; click role:AXTextArea 0.3; keys "long"; hand key 36; sleep 4; t=$(ax tree | grep -o 'shion.talk.transcriptToggle[^ ]*' | head -1); echo "  $t"; click "$t" 1.5; shot script-1; read -r x y w h <<< "$("$tools/ax" find "$pid" "报告分三部分" | head -1 | sed 's/.*@\([-0-9]*\),\([-0-9]*\) \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/')"; echo "  第一段在 ${x:-?},${y:-?}"; [ -n "${x:-}" ] && { osascript -l JavaScript shots/scroll.js $((x + 200)) $((y + 100)) -3 40; sleep 1; shot script-2; osascript -l JavaScript shots/scroll.js $((x + 200)) $((y + 100)) -40 120; sleep 1; shot script-3; osascript -l JavaScript shots/scroll.js $((x + 200)) $((y + 100)) -40 60; sleep 1; shot script-4; }; echo "  内存 $(ps -o rss= -p "$pid" | awk '{print int($1 / 1024)}') MB"
defaults delete $D try-recording
