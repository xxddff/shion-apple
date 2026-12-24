#!/bin/bash
# 连着说很久，三种语言轮着来，停的长短不一：看崩不崩、丢不丢句子、内存涨不涨。用法：soak.sh <小 App 在哪> <日志放哪> <几秒>
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; shots=$(cd "$2" && pwd); seconds=$3; here=$(cd "$(dirname "$0")" && pwd)
listen() { open -n -W --stdout "$shots/$1.txt" --stderr "$shots/$1.err" "$out/Hear.app" --args --mic "$seconds" --quiet --in "$2"; }
listen soak3 zh_CN,ja_JP,en_US & listen soak1 zh_CN & sleep 3
end=$((SECONDS + seconds - 8)); i=0
while [ $SECONDS -lt $end ]; do
  i=$((i + 1))
  case $((i % 3)) in
    1) say -v Tingting "第${i}件事是订会议室。" ;;
    2) say -v Kyoko "${i}番目の予定は会議です。" ;;
    0) say -v Samantha "Item number ${i} is the budget." ;;
  esac
  sleep "$(python3 -c 'import random; print(random.choice([0.6, 0.9, 1.1, 1.3, 1.5, 1.7, 2.0, 2.5]))')"
  [ $((i % 25)) = 0 ] && echo "说到第 $i 句：$(ps -Ao rss,comm | grep -E 'MacOS/Hear|XPCServices/localspeechrecognition' | awk '$1 > 40000 {n = split($2, p, "/"); printf "%s %d MB  ", p[n], $1 / 1024}')"
done
wait
echo "一共说了 $i 句"
python3 -I - "$shots" "$i" <<'PY'
import re, sys
shots, n = sys.argv[1], int(sys.argv[2])
for name, turns in (("soak3", (1, 2, 0)), ("soak1", (1,))):
    log = open(f"{shots}/{name}.txt", encoding="utf-8").read(); whole = "".join(re.findall("定了「(.*?)」", log))
    said = [i for i in range(1, n + 1) if i % 3 in turns]
    small = lambda i, words: f"(?:{i}|{words.split()[i - 1]})" if i < 10 else str(i)       # 一位数常写成字
    key = {1: lambda i: rf"第{small(i, '一 二 三 四 五 六 七 八 九')}[件届]", 2: lambda i: rf"(?<!\d){i}(?:番|個|回)", 0: lambda i: rf"(?i)number {small(i, 'one two three four five six seven eight nine')}(?!\d)"}
    lost = [i for i in said if not re.search(key[i % 3](i), whole)]
    print(name, "跑完了" if "连起来 " in log else "没跑完", "定了", log.count("定了「"), "段；该听到", len(said), "句，没对上号的", len(lost), lost[:30])
    print("  开头", whole[:300]); print("  结尾", whole[-200:])
PY
sleep 5; python3 -I "$here/crash.py" "$shots"
