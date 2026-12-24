#!/bin/bash
# 两版一起听同一长段：三种语言轮着来，一句两三秒，停一秒半到两秒半。看各崩几次、丢几句。
# 用法：duel.sh <小 App 在哪> <日志放哪> <几秒>
set -uo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; shots=$(cd "$2" && pwd); here=$(cd "$(dirname "$0")" && pwd); folder=$(mktemp -d); count=$(($3 * 10 / 45))
for i in $(seq "$count"); do
  case $((i % 3)) in
    1) printf '%s\0' Tingting "$folder/$i.wav" "第${i}件事是订会议室。" ;;
    2) printf '%s\0' Kyoko "$folder/$i.wav" "${i}番目の予定は会議です。" ;;
    0) printf '%s\0' Samantha "$folder/$i.wav" "Item number ${i} is the budget." ;;
  esac
done | xargs -0 -n 3 -P 3 sh -c 'say -v "$0" -o "$1" --data-format=LEI16@16000 "$2"'
python3 -I - "$folder" "$count" > "$folder/long" <<'PY'
import random, sys, wave
folder, count = sys.argv[1], int(sys.argv[2]); random.seed(7)
with wave.open(f"{folder}/all.wav", "wb") as out:
    for i in range(1, count + 1):
        with wave.open(f"{folder}/{i}.wav") as one:
            if i == 1: out.setparams(one.getparams())
            out.writeframes(one.readframes(one.getnframes()) + b"\0\0" * int(16000 * random.choice([1.5, 1.7, 1.9, 2.1, 2.5])))
    print(out.getnframes() // 16000)
PY
long=$(cat "$folder/long")
echo "$count 句，$long 秒"
. "$here/press.sh"; . "$here/together.sh"
press hear & run Hear first --mic 1 --in zh_CN --quiet; press old & run Old first-old --mic 1 --in zh_CN --quiet
together duel "$folder/all.wav" "$long" &
for _ in $(seq $((long / 300))); do sleep 300; echo "$SECONDS 秒：$(ps -Ao pcpu,rss,comm | grep -E 'MacOS/Hear|XPCServices/localspeechrecognition' | awk '{n = split($3, p, "/"); printf "%s %d%% %d MB  ", p[n], $1, $2 / 1024}')"; done
wait
python3 -I - "$shots" "$count" <<'PY'
import glob, re, sys
shots, n = sys.argv[1], int(sys.argv[2])
small = lambda i, words: f"(?:{i}|{words.split()[i - 1]})" if i < 10 else str(i)       # 一位数常写成字
key = {1: lambda i: rf"第{small(i, '一 二 三 四 五 六 七 八 九')}[件届]", 2: lambda i: rf"(?<!\d){i}(?:番|個|回)", 0: lambda i: rf"(?i)number {small(i, 'one two three four five six seven eight nine')}(?!\d)"}
for app in ("Hear", "Old"):
    logs = [open(p, encoding="utf-8").read() for p in sorted(glob.glob(f"{shots}/duel-{app}-*.txt"), key=lambda p: int(p.split("-")[-1][:-4]))]
    said = [s for log in logs for s in re.findall("定了「(.*?)」", log)]; whole = "".join(said)
    lost = [i for i in range(1, n + 1) if not re.search(key[i % 3](i), whole)]
    twice = [i for i in range(1, n + 1) if len(re.findall(key[i % 3](i), whole)) > 1]
    print(f"{app}：开了 {len(logs)} 次，好好收尾的 {sum('连起来 ' in log for log in logs)} 次，定了 {len(said)} 段，一共 {len(whole)} 个字；{n} 句里没对上号的 {len(lost)} 句", lost[:60], "，出现两次以上的", twice)
    # 中文那句的位置上写成了一串英文的
    def slot(i):
        a, b = re.search(key[(i - 1) % 3](i - 1), whole), re.search(key[(i + 1) % 3](i + 1), whole)
        return whole[a.end():b.start()] if a and b and a.end() < b.start() else ""
    made = [(i, slot(i)) for i in range(4, n, 3) if re.search("[A-Za-z]{3,}", re.sub(r"(?i)^[ .?]*(is )?(the )?(budget|button|but)", "", slot(i)))]
    print(f"  中文那句里混进英文的 {len(made)} 句", made[:30])
    print("  中间一段：", "".join(said[len(said) // 2:len(said) // 2 + 30])[:900])
PY
sleep 5; python3 -I "$here/crash.py" "$shots"
