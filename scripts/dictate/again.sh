#!/bin/bash
# 改过以后再拿真声音跑一遍：刚开就停、真人的声音走麦克风、不是说话的声音、中途出事。用法：again.sh <小 App 在哪> <日志放哪> [last]
# 要先有 human/、noise/（取来转好了的）和 sound/。last：最后才跑的几样，会把假麦克风拆掉。
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; shots=$(cd "$2" && pwd); here=$(cd "$(dirname "$0")" && pwd); three=zh_CN,ja_JP,en_US
. "$here/press.sh"; . "$here/together.sh"
speak() { sleep "$1"; say -v Tingting "明天下午三点和田中开会。 [[slnc 1800]] 我想先把预算定下来，然后再给山田写邮件。"; }
if [ "${3:-}" = last ]; then
  echo "== 说完就忘了关"; speak 4 & run Hear forgot --mic 70 --in $three --quiet
  echo "== 一直没人说话"; run Hear silent --mic 70 --in $three
  echo "== 听到一半麦克风没了"; speak 4 & ( sleep 8; sudo mv /Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver "$shots/"; sudo killall coreaudiod ) & run Hear gone --mic 14 --in $three --quiet
  sleep 3; python3 -I "$here/crash.py" "$shots"; exit 0
fi
press hear & run Hear first --mic 1 --in zh_CN --quiet; press old & run Old first-old --mic 1 --in zh_CN --quiet

echo "== 刚开就停，来回四十次"
run Hear toggle3 --toggle 40 --in $three; run Hear toggle1 --toggle 40 --in zh_CN

echo "== 停一秒到两秒就接着说，每句开头的字还在不在"; ( sleep 3; afplay sound/gaps.wav ) & run Hear gaps --mic 24 --in $three --quiet
echo "== 听到一半，系统那边干活的进程没了"; speak 4 & ( sleep 8; sudo pkill -9 -x localspeechrecognition ) & run Hear killed --mic 14 --in $three --quiet

echo "== 真人的，走麦克风"
for kind in zhp jap enp mix; do
  parts=(); while read -r id; do parts+=("human/$id.wav"); done < <(cut -f1 human/table.tsv | grep "^$kind")
  long=$(python3 -I "$here/long.py" "sound/real-$kind.wav" 2.5 "${parts[@]}"); echo "$kind ${#parts[@]} 段，$long 秒：${parts[*]}"
  ( sleep 3; afplay "sound/real-$kind.wav" ) & run Hear "real-$kind" --mic $((long + 6)) --in $three --quiet
done

echo "== 不是说话的声音，两版一起听"
long=$(python3 -I "$here/long.py" sound/noise.wav 1.5 noise/{coughing-{1,2,3,4},sneezing-{1,2},breathing-{1,2},laughing-{1,2},snoring-1,drinking_sipping-{1,2},keyboard_typing-{1,2},mouse_click-{1,2},door_wood_knock-{1,2},footsteps-{1,2},clapping-1,vacuum_cleaner-1,siren-1,dog-1,crying_baby-1}.wav)
echo "$long 秒"; together noise sound/noise.wav "$long"
for app in Hear Old; do echo "$app 留下的：$(cat "$shots"/noise-$app-*.txt | grep -o '定了「[^」]*」' | tr '\n' ' ')"; done
sleep 5; python3 -I "$here/crash.py" "$shots"
