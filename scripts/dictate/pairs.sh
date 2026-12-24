#!/bin/bash
# 换语言换得快，中间停不到一秒半，两句就算一句。看三种语言各听到什么、各有几分把握。用法：pairs.sh <probe 在哪> <放哪里>
set -euo pipefail
out=$(cd "$1" && pwd); mkdir -p "$2"; folder=$(cd "$2" && pwd)
say_to() { say -v "$2" -o "$folder/$1.wav" --data-format=LEI16@16000 "$3"; }
say_to zh1 Tingting "第67件事是订会议室。"; say_to zh2 Tingting "我觉得这个方案可以。"; say_to zh3 Tingting "明天下午三点和田中开会。"
say_to ja1 Kyoko "26番目の予定は会議です。"; say_to ja2 Kyoko "資料は明日送ります。"
say_to en1 Samantha "Item number 66 is the budget."; say_to en2 Samantha "I think we should wait until Friday."
python3 -I - "$folder" <<'PY'
import sys, wave
folder = sys.argv[1]
def frames(name):
    with wave.open(f"{folder}/{name}.wav") as one: return one.getparams(), one.readframes(one.getnframes())
rows = []
for a, b in (p.split() for p in "en1 zh1,en1 zh2,en2 zh1,en2 zh3,zh2 en2,zh3 en1,ja1 zh1,ja2 zh2,zh1 ja1,zh2 ja2,en1 ja1,en2 ja2,ja1 en1,ja2 en2".split(",")):
    for gap in ((0.6, 0.9, 1.2) if a[:2] == "en" and b[:2] == "zh" else (0.9,)):
        name = f"{a}+{b}@{gap}"
        with wave.open(f"{folder}/{name}.wav", "wb") as out:
            out.setparams(frames(a)[0]); out.writeframes(frames(a)[1] + b"\0\0" * int(16000 * gap) + frames(b)[1])
        rows.append(f"{name}\t-\t-\t{a} {b}\n")
open(f"{folder}/pairs.tsv", "w").write("".join(rows))
PY
"$out/probe" mix "$folder" "$folder/pairs.tsv" dictation zh_CN,ja_JP,en_US live
