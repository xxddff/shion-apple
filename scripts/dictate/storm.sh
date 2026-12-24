#!/bin/bash
# 三个程序一起，一句接一句不停地认，崩了就从下一句接着来；完了看是哪种断法、哪种语言崩的，再把崩过的那几句各来几遍。
# 用法：storm.sh <probe 在哪> <日志放哪> <几秒>
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; shots=$(cd "$2" && pwd); seconds=$3; here=$(cd "$(dirname "$0")" && pwd)
export LIMIT=5000
folder=$(mktemp -d)
say_to() { say -v "$2" -o "$folder/$1.wav" --data-format=LEI16@16000 "$3"; }
for i in 1 3 6 8 10 13 17 20 24 38 47 105; do
  say_to "num-zh$i" Tingting "第${i}件事是订会议室。"; say_to "num-ja$i" Kyoko "${i}番目の予定は会議です。"; say_to "num-en$i" Samantha "Item number ${i} is the budget."
done
say_to turn-zh Tingting "明天下午三点和田中开会。"; say_to turn-ja Kyoko "明日の三時に田中さんと会います。"; say_to turn-en Samantha "By the way, what do you think of the last plan?"
while IFS=$'\t' read -r id locale voice text; do say_to "$id" "$voice" "$text"; done < <(cat "$here/short.tsv" "$here/sentences.tsv")
echo "$(ls "$folder" | wc -l) 种声音"

one() {
  local log="$shots/storm$1.txt" end=$((SECONDS + seconds)) seed=$(($1 * 100000)); : > "$log"
  while [ $((end - SECONDS)) -gt 0 ]; do
    "$out/probe" storm "$folder" "$seed" $((end - SECONDS)) 3 >> "$log" 2>&1; code=$?
    [ $code = 0 ] || printf '没了\t%s\n' "$code" >> "$log"
    seed=$(($(awk -F'\t' '$1 == "开始" {s = $2} END {print s}' "$log") + 1))
  done
}
for i in 1 2 3; do one $i & done; wait
sleep 5; python3 -I "$here/storm.py" "$shots"/storm[0-9].txt
for seed in $(cat "$shots"/storm[0-9].txt | awk -F'\t' '$1 == "开始" {s = $2} $1 == "没了" {print s}' | head -5); do
  echo "== 第 $seed 句再来几遍"; for _ in 1 2 3; do "$out/probe" again "$folder" "$seed" 2 3 > "$shots/again-$seed.txt" 2>&1 || echo "  又崩了：$(grep 开始 "$shots/again-$seed.txt" | tail -1)"; done
done
