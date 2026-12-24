# 录音：各种样子、菜单栏、边录边问、菜单开着时、✕、退出和找回、没给权限、长录音稿。声音是造出来的，不碰设备
use "${KIND:-plain}"; S="$T/samples"; python3 shots/samples.py "$S" > /dev/null; python3 shots/recsamples.py "$S"
D=org.shion.reborn.mac; own="$HOME/Library/Application Support/ShionReborn"
voice() { defaults write $D try-recording -string "microphone=${1:-voice};computer=${2:-voice}"; }
clean() { fresh; rm -rf "$own"; defaults write $D org.shion.reborn.recordingConsentAcknowledged -bool "${1:-true}"; }
kept() { local n; n=$(ls "$own/Recordings" 2>/dev/null | grep -c m4a); echo "  录音文件夹里 $n 段，草稿里 $(ax chips | tail -1 | tr -dc 0-9) 份"; }
rows() { ax tree | grep -oE '#shion\.record\.[A-Za-z.]*' | sort -u | tr '\n' ' '; echo; }
name_of='录课|录音|録音|Record'
pick() { local x y rest; read -r x y rest <<< "$("$tools/ax" itemnamed "$pid" "$1")"; case ${x:-} in ''|*[!0-9]*) echo "  菜单里没有 $1"; hand key 53; return 1;; esac; hand click "$x" "$y"; sleep "${2:-1}"; }
plus() { click shion.desk.composer.attach 0.8; }
choose_model() { click shion.desk.composer.model 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
ext() { WIN=extra ax "$@"; }
eclick() { local x y w h; read -r x y w h <<< "$(ext frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; hand click $((x + w / 2)) $((y + h / 2)); sleep "${2:-0.8}"; }
dot() { ax bar | grep '右上角' | grep '●' | head -1; }                      # 右上角那个录音计时
dot_click() { local box x y w h; box=$(dot); [ -n "$box" ] || { echo "  右上角没有 ●"; return 1; }; read -r x y w h <<< "${box##*｜}"; hand click $((x + w / 2)) $((y + h / 2)); sleep "${1:-1}"; }
begin() { plus; pick "$name_of" "${1:-1.5}"; }                             # 从加号菜单开始录
keys() { sys "keystroke \"$1\"" > /dev/null; }
qx() { WIN=quick ax "$@"; }
qclick() { local x y w h; read -r x y w h <<< "$(qx frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; hand click $((x + w / 2)) $((y + h / 2)); sleep "${2:-0.6}"; }
voice; ctl 'hear=1.2&queue=0.4&think=0.4&words=12'

say "一、样子"
for round in "zh-Hans light 1080 735" "zh-Hans dark 780 540" "ja light 780 540" "en dark 780 540"; do
  read -r TONGUE shade w h <<< "$round"; look "$shade"; tag=$TONGUE-$shade
  clean false; start; size "$w" "$h"; plus; shot "look-$tag-0-menu"; pick "$name_of" 1; shot "look-$tag-1-ask-first"; click shion.record.consent.confirm 2.6; shot "look-$tag-2-recording"; rows
  click shion.record.toggle.computer 1; shot "look-$tag-3-mic-only"; click shion.record.toggle.computer 0.5; click shion.record.discard 0.8; shot "look-$tag-4-discard"; click shion.record.discard.cancel 0.5
  click shion.record.finish 1.5; shot "look-$tag-5-draft"; kept
done
TONGUE=zh-Hans; look light

say "二、发出去，转写，看稿子"; clean; start; size 1080 800; choose_model 0; begin 9; click shion.record.finish 1.5; click role:AXTextArea 0.3; keys "summary"; hand key 36; sleep 1.2; shot send-1-queued; sleep 2.5; shot send-2-running; echo "- 没转完就打开"; t=$(ax tree | grep -o 'shion.talk.transcriptToggle[^ ]*' | head -1); [ -n "$t" ] && click "$t" 1; shot send-3-running-open; sleep 7; shot send-4-done; [ -n "$t" ] || { t=$(ax tree | grep -o 'shion.talk.transcriptToggle[^ ]*' | head -1); click "$t" 1; shot send-5-open; }; grep 取稿子 "$OUT/standin.log" | tail -4
for sample in "rec-cards zh-Hans light 1080 930" "rec-cards ja dark 780 900" "rec-cards en light 780 900"; do read -r file TONGUE shade w h <<< "$sample"; look "$shade"; start --shion-sample "$S/$file.jsonl"; size "$w" "$h"; shot "cards-$TONGUE-1"; osascript -l JavaScript shots/scroll.js 500 400 40 40; sleep 0.8; shot "cards-$TONGUE-0-top"; done; TONGUE=zh-Hans; look light

say "三、人在别的 App 里，用右上角的 ●"; clean; start; size 1080 735; begin 2; to_finder; ax bar | grep 右上角; full bar-1-recording; dot_click 1; full bar-2-popover; ext tree | grep -oE '#shion\.record\.[A-Za-z.]*' | sort -u | tr '\n' ' '; echo; echo "  前台 $(front)"
echo "- 关掉电脑声音（一下就该管用）"; eclick shion.record.toggle.computer 1; full bar-3-toggled; echo "- 点别处收起"; hand click 200 900; sleep 1; echo "  浮层 $(ext tree | grep -c 'record.popover') 个"
dot_click 1; echo "- 点一下放进草稿"; eclick shion.record.finish 2.5; full bar-4-finished; echo "  前台 $(front)；●：$(dot)"; kept
echo "- 从右上角丢弃"; begin 2; to_finder; dot_click 1; eclick shion.record.discard 0.8; full bar-5-discard; eclick shion.record.discard.confirm 1.5; full bar-6-discarded; echo "  ●：$(dot)"; kept

say "四、菜单开着的时候，每秒都在变"; to_app; begin 2
echo "- 加号菜单开三秒，指着第三项"; plus; read -r x y _ <<< "$("$tools/ax" item "$pid" 2)"; hand move "$x" "$y"; sleep 0.4; full hold-1; sleep 1.2; full hold-2; sleep 1.2; full hold-3; ax menus | head -12; hand key 53; sleep 0.6
echo "- 顶上的 Shion 菜单开三秒"; ax bar | grep 左边 | cut -c1-90; b=$(ax bar | grep 左边 | grep -v Apple | grep 'Shion' | tail -1); read -r x y w h <<< "${b##*｜}"; hand click $((x + w / 2)) $((y + h / 2)); sleep 0.6; hand move $((x + 60)) $((y + h + 16)); sleep 0.4; full hold-4; sleep 1.4; full hold-5; sleep 1.2; full hold-6; hand key 53; sleep 0.5

say "五、录着的时候打字、耗电"; work() { local a b; a=$(ps -o cputime= -p "$pid"); sleep 8; b=$(ps -o cputime= -p "$pid"); echo "  $1：8 秒前后用掉的处理器时间 $a → $b"; }
start --shion-sample "$S/rec-long.jsonl"; size 1080 800; click role:AXTextArea 0.5; echo "- 没在录"; "$tools/typing" "$pid" text 60 70; work 没在录; begin 2; click role:AXTextArea 0.5; echo "- 正在录"; "$tools/typing" "$pid" text 60 70; work 正在录; shot long-recording; click shion.record.discard 0.6; click shion.record.discard.confirm 1

say "六、录完马上换讨论"; clean; start; size 1080 735; choose_model 0; click role:AXTextArea 0.3; keys "one"; hand key 36; sleep 3; hand key 45 cmd; sleep 0.8; begin 4; click shion.record.finish 0; side=$(ax tree | grep -o 'shion.sidebar.talk.[0-9a-z-]*' | head -1); click "$side" 1.5; shot leave-1; kept; hand key 45 cmd; sleep 1.2; shot leave-2; kept; start; hand key 45 cmd; sleep 1; echo "  重开以后"; kept; rows

say "七、草稿里的录音点 ✕"; clean; start; size 1080 735; begin 3; click shion.record.finish 1.5; kept; click shion.desk.composer.removeAttachment.0 1; full cross-1; rows; kept; ax tree | grep -iE 'sheet|dialog|alert' | head -5 | cut -c1-160

say "八、退出和找回"; clean; start; size 1080 735; begin 6; echo "- ⌘Q"; hand key 12 cmd; for i in $(seq 40); do pgrep -xq $name || break; sleep 0.1; done; echo "  $((i * 100)) 毫秒后退了"; start; sleep 0.5; full back-1-after-quit; rows; dot; kept
echo "- 放进草稿"; click shion.record.recovered.attach 1.5; shot back-2-attached; kept; rows; begin 6; echo "- 强行结束"; pkill -9 -x $name; sleep 1; start; sleep 0.5; full back-3-after-kill; rows; dot; kept; click shion.record.recovered.discard 0.8; shot back-4-discard; click shion.record.discard.confirm 1; rows; kept

say "九、没给权限、没有麦克风、写不进去"; for how in "denied voice" "voice denied" "denied denied" "missing voice"; do read -r m c <<< "$how"; voice "$m" "$c"; clean; start; size 1080 735; begin 2.5; shot "refused-$m-$c"; rows; hand key 53; done
voice; clean; mkdir -p "$own/Recordings"; chmod 500 "$own/Recordings"; start; size 1080 735; begin 2; shot refused-unwritable; rows; chmod 700 "$own/Recordings"

say "十、一直没声音"; voice quiet quiet; clean; start; size 1080 735; begin 19; shot quiet-19s; click shion.record.discard 0.6; click shion.record.discard.confirm 1; voice

say "十一、速问"; clean; start; size 1080 735; hand key 49 alt; sleep 1.5; qclick shion.quick.attach 0.8; pick "$name_of" 2.5; full quick-1-recording; qclick role:AXTextArea 0.3; keys "hi"; sleep 0.4; full quick-2-typing; qclick shion.record.finish 1.8; full quick-3-draft; hand key 53; sleep 0.8; hand key 49 alt; sleep 1.2; full quick-4-again; hand key 53

say "十二、很长的稿子"; ctl 'hear=0.1&segs=900&words=4'; clean; start; size 1080 900; choose_model 0; begin 5; click shion.record.finish 1.5; click role:AXTextArea 0.3; keys "long"; hand key 36; sleep 4; t=$(ax tree | grep -o 'shion.talk.transcriptToggle[^ ]*' | head -1); a=$(date +%s%N); click "$t" 0; ax find "报告分三部分" > /dev/null; b=$(date +%s%N); echo "  点开到看见 $(((b - a) / 1000000)) 毫秒（含移动鼠标）"; sleep 1; shot script-1; d=$(ax tree | grep -o 'shion.talk.transcriptDrawer[^ ]*' | head -1); read -r x y w h <<< "$(ax frame "$d")"; [ -n "${x:-}" ] && osascript -l JavaScript shots/scroll.js $((x + w / 2)) $((y + h / 2)) -30 30; sleep 1; shot script-2-scrolled; echo "  内存 $(ps -o rss= -p "$pid" | awk '{print int($1 / 1024)}') MB"
defaults delete $D try-recording
