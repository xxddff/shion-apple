#!/bin/bash
# 分两半先后跑。first：短词紧接着停、停 0.7 秒换语言连说二十秒马上停、骂人的话、吵的房间；rest：收尾要多久、真人的声音。
# Hear 是现在这版，Mask 只差脏话全部遮住，Old 是改之前主干上的。用法：round.sh <小 App 在哪> <日志放哪> <first|rest>；要先有 human/ 和 mixes/。
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2" clips; shots=$(cd "$2" && pwd); here=$(cd "$(dirname "$0")" && pwd); three=zh_CN,ja_JP,en_US
. "$here/press.sh"; . "$here/together.sh"
heard() { ( sleep 3; afplay "$3" ) & run "$1" "$2" --mic $(($4 + 6)) --in $three "${@:5}" | tail -1 | cut -c1-300; }
list() { printf '%s,' "$@" | sed 's/,$//'; }
join() { python3 -I "$here/long.py" "sound/real-$1.wav" 2.5 $(cut -f1 human/table.tsv | grep "^$1" | sed 's|.*|human/&.wav|'); }
if [ "$3" = first ]; then
for app in Hear Old Mask; do press "$app" & run $app "first-$app" --mic 1 --in zh_CN --quiet | tail -1; done
mk() { say -v "$2" -o "clips/$1.wav" --data-format=LEI16@16000 "$3"; }
mk zh Tingting "我们先说第一件事。"; mk ja Kyoko "まず予算の話をします。"; mk en Samantha "Let's start with the budget."
mk OK Samantha "OK."; mk hai Kyoko "はい。"; mk hao Tingting "好的。"
mk ja20 Kyoko "来週の発表は水曜日の午後に変わりました、資料は前の日までに全員に送ってください、会場は三階の大きい部屋で、椅子は四十脚あります、受付は二人で十分だと思います、終わったら近くの店で食事をする予定なので、参加できる人は金曜日までに名前を書いておいてください。"
mk zh20 Tingting "下周的发表改到星期三下午，资料请在前一天发给所有人，会场在三楼的大房间，椅子有四十把，签到两个人就够了，结束以后打算去附近的店里吃饭，能参加的人请在星期五之前把名字写上，另外请把上次的照片也一起带来。"
python3 -I - <<'PY'
import array, wave
def load(n):
    with wave.open(f"clips/{n}.wav") as f: a = array.array("h", f.readframes(f.getnframes()))
    top = max(map(abs, a)); loud = [i for i in range(0, len(a), 40) if abs(a[i]) > top * 0.02]; return a[loud[0]:loud[-1] + 40]     # 两头的静音切掉，停多久才准
def save(n, *parts):
    with wave.open(f"clips/{n}.wav", "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(16000)
        for p in parts: f.writeframes(p.tobytes() if not isinstance(p, float) else b"\0\0" * int(16000 * p))
for a, b in (("zh", "OK"), ("ja", "OK"), ("zh", "hai"), ("en", "hai"), ("en", "hao"), ("ja", "hao")):
    for gap in (0.65, 0.8): save(f"s-{a}-{b}-{gap}", load(a), gap, load(b))
save("one", load("zh")); save("l-zh-ja", load("zh"), 0.7, load("ja20")); save("l-en-zh", load("en"), 0.7, load("zh20"))
print("二十秒的有", len(load("ja20")) / 16000, len(load("zh20")) / 16000)
PY
echo "== 换语言后的短词，说完马上停"; run Hear short --clips "$(list "$PWD"/clips/s-*.wav)" --times 5 --after 0.1 --in $three | grep 次
echo "== 停 0.7 秒，换一种语言连说二十秒，马上停；每五次里有一次等四秒再停，当对照"; run Hear long --clips "$(list "$PWD"/clips/l-*.wav)" --times 10 --after 0.1,0.1,0.1,0.1,4 --in $three | grep 次
echo "== 骂人的话：两种遮法听同一段，一版听完换另一版"; for i in $(seq 1 132); do case $((i % 3)) in
    1) say -v Tingting -o "clips/n$i.wav" --data-format=LEI16@16000 "第${i}件事是订会议室。" ;;
    2) say -v Kyoko -o "clips/n$i.wav" --data-format=LEI16@16000 "${i}番目の予定は会議です。" ;;
    0) say -v Samantha -o "clips/n$i.wav" --data-format=LEI16@16000 "Item number ${i} is the budget." ;; esac; done
long=$(python3 -I "$here/long.py" sound/swear.wav 1.8 $(seq -f 'clips/n%g.wav' 1 132)); heard Hear swear-Hear sound/swear.wav "$long"; heard Mask swear-Mask sound/swear.wav "$long"
echo "== 吵的房间：三种语言各十句真人的，底噪只比说话轻 10 分贝"; for kind in zhp jap enp; do join $kind > /dev/null; python3 -I "$here/noisy.py" "sound/real-$kind.wav" "sound/noisy-$kind.wav" 10; done
for kind in zhp jap enp; do long=$(python3 -I "$here/long.py" sound/none.wav 0 "sound/noisy-$kind.wav"); for app in Hear Old; do heard $app "noisy-$kind-$app" "sound/noisy-$kind.wav" "$long" --quiet; done; done
else
echo "== 收尾要多久"; run Hear stop --clips "$PWD/clips/one.wav" --times 20 --after 0.1,0.3,0.6,1,2 --in $three | grep 次
echo "== 真人的，走麦克风"
long=$(python3 -I "$here/long.py" sound/turns.wav 3 $(cut -f1 mixes.tsv | grep '^real' | sed 's|.*|mixes/&.wav|')); heard Hear turns-new sound/turns.wav "$long"
for kind in zhp jap enp mix; do heard Hear "real-$kind" "sound/real-$kind.wav" "$(join $kind)"; done
fi
sleep 5; python3 -I "$here/crash.py" "$shots"
