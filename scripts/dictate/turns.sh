#!/bin/bash
# 说完一句停一下就换语言：真人的两句两句挤在一起，走麦克风，现在这版和上一版各听一遍；再听真人单句的英文和夹英文的。
# 用法：turns.sh <小 App 在哪> <日志放哪>；要先有 human/ 和 mixes/。
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; shots=$(cd "$2" && pwd); here=$(cd "$(dirname "$0")" && pwd); three=zh_CN,ja_JP,en_US
. "$here/press.sh"
press hear & run Hear first --mic 1 --in zh_CN --quiet; press old & run Old first-old --mic 1 --in zh_CN --quiet
heard() {                                                           # heard <App> <名字> <wav> <几秒>
  ( sleep 3; afplay "$3" ) & run "$1" "$2" --mic $(($4 + 6)) --in $three --quiet | tail -4 | cut -c1-600
}
long=$(python3 -I "$here/long.py" sound/turns.wav 3 $(cut -f1 mixes.tsv | grep '^real' | sed 's|.*|mixes/&.wav|')); echo "两句两句挤在一起的，$long 秒"
heard Hear turns-new sound/turns.wav "$long"
for kind in zhp jap enp mix; do
  long=$(python3 -I "$here/long.py" "sound/real-$kind.wav" 2.5 $(cut -f1 human/table.tsv | grep "^$kind" | sed 's|.*|human/&.wav|')); echo "$kind $long 秒"
  heard Hear "real-$kind" "sound/real-$kind.wav" "$long"
done
echo "== 屋里吵：底噪只比说话轻 10 分贝，听不出停没停"
python3 -I "$here/noisy.py" sound/real-zhp.wav sound/noisy.wav 10; heard Hear noisy sound/noisy.wav "$(python3 -I "$here/long.py" sound/none.wav 0 sound/noisy.wav)"
echo "== 刚开就停，来回四十次"; run Hear toggle --toggle 40 --in $three | tail -9
echo "== 说完就停，收尾要多久"; for wait in 0.3 1 1.5 3; do ( sleep 2; say -v Tingting "明天下午三点和田中开会。"; ) & run Hear "stop$wait" --mic "$(python3 -c "print(4.6 + $wait)")" --in $three --quiet | grep -E "点了停|定了| off "; sleep 1; done
sleep 5; python3 -I "$here/crash.py" "$shots"
