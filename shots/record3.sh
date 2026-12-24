# 录音第三轮：新版里的 ✕ 先确认、一直没声音、找回来的不再用 ●；改前改后再量一遍打字和窄窗
S="$T/samples"; python3 shots/samples.py "$S" > /dev/null; python3 shots/recsamples.py "$S"
D=org.shion.reborn.mac; own="$HOME/Library/Application Support/ShionReborn"; name_of='录课|录音…|音声を録音|Record Audio'
voice() { defaults write $D try-recording -string "microphone=${1:-voice};computer=${2:-voice}"; }
clean() { fresh; rm -rf "$own"; defaults write $D org.shion.reborn.recordingConsentAcknowledged -bool "${1:-true}"; }
kept() { echo "  录音文件夹里 $(ls "$own/Recordings" 2>/dev/null | grep -c m4a) 段，草稿里 $(ax chips | tail -1 | tr -dc 0-9) 份"; }
pick() { local x y rest; read -r x y rest <<< "$("$tools/ax" itemnamed "$pid" "$1")"; case ${x:-} in ''|*[!0-9]*) echo "  菜单里没有 $1"; hand key 53; return 1;; esac; hand click "$x" "$y"; sleep "${2:-1}"; }
begin() { click shion.desk.composer.attach 0.8; pick "$name_of" "${1:-1.5}"; }
dot() { ax bar | grep '右上角' | grep -E '●|◌' | head -1 | cut -c1-40; }
keys() { sys "keystroke \"$1\"" > /dev/null; }
qx() { WIN=quick ax "$@"; }
qclick() { local x y w h; read -r x y w h <<< "$(qx frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; hand click $((x + w / 2)) $((y + h / 2)); sleep "${2:-0.6}"; }
clear_text() { click role:AXTextArea 0.3; hand key 0 cmd; sleep 0.1; hand key 51; sleep 0.4; }
used() { local a b; a=$(ps -o cputime= -p "$pid"); sleep 8; b=$(ps -o cputime= -p "$pid"); echo "  $1，不碰它，8 秒里处理器：$a → $b"; }
voice; defaults write $D org.shion.reborn.recordingConsentAcknowledged -bool true

use plain; say "✕ 要先问一句"; clean; start; size 1080 735; begin 3; click shion.record.finish 1.5; kept; click shion.desk.composer.removeAttachment.0 0.8; shot cross-1; kept; click shion.desk.composer.discardRecording.cancel 0.6; echo "- 取消以后"; kept; click shion.desk.composer.removeAttachment.0 0.8; click shion.desk.composer.discardRecording.confirm 0.8; echo "- 确认以后"; kept; shot cross-2
echo "- 速问里"; hand key 49 alt; sleep 1.4; qclick shion.quick.attach 0.8; pick "$name_of" 2.5; qclick shion.record.finish 1.6; r=$(qx tree | grep -oE 'shion.quick.removeAttachment[^ ]*|shion.quick.attachment.0.remove' | head -1); echo "  叉是 ${r:-?}"; [ -n "$r" ] && qclick "$r" 0.8; full cross-3-quick; hand key 53; sleep 0.5
say "窄窗、三种语言里问那一句"; for round in "ja light" "en dark"; do read -r TONGUE shade <<< "$round"; look "$shade"; clean; start; size 780 540; begin 2.5; shot "narrow-rec-$TONGUE"; click shion.record.finish 1.5; click shion.desk.composer.removeAttachment.0 0.8; shot "cross-$TONGUE"; done; TONGUE=zh-Hans; look light
say "一直没声音"; voice voice quiet; clean; start; size 1080 735; begin 18; shot quiet-1; dot; voice quiet quiet; clean; start; size 780 540; begin 18; shot quiet-2-narrow; voice
say "强行结束以后找回"; clean; start; size 1080 735; begin 5; dot; pkill -9 -x $name; sleep 1; start; sleep 0.5; dot; shot back-1; kept

for kind in ${KINDS:-plain}; do use $kind; say "【${kind}】聊得很长的一段里，录着打字"
  start --shion-sample "$S/rec-long.jsonl"; size 1080 800; for round in 没在录 正在录 正在录第二遍; do [ $round = 正在录 ] && begin 2; clear_text; echo "- $round"; "$tools/typing" "$pid" text 60 70; done; used 正在录
  TONGUE=ja; start --shion-sample "$S/rec-cards.jsonl"; size 780 700; shot "narrow-$kind-ja"; TONGUE=zh-Hans
done; defaults delete $D try-recording
