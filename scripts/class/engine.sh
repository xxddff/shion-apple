#!/bin/bash
# 三种语言、两种材料、清楚的和教室里的，各从头到尾听一遍，看错多少、时刻准不准、多快、用多少处理器和内存。
# 用法：engine.sh <tool 在哪> <结果放哪>；要先有 material/。
set -uo pipefail
tool=$1; out=$2; mkdir -p "$out"
locale() { case $1 in zh) echo zh_CN ;; ja) echo ja_JP ;; en) echo en_US ;; esac; }
for l in zh ja en; do                                               # 教室里的：后面小声说话的是另一种语言的人
  other=$(case $l in zh) echo en ;; ja) echo zh ;; en) echo ja ;; esac)
  for m in fleurs book; do "$tool" classroom material/$m-$l.wav material/raw/other-$other.wav material/$m-$l-class.wav; done
done
hear() { "$tool" batch "$2" "$3" "$4" "${@:5}" > "$out/$1.txt" 2>&1; echo "$1：$(grep -c '^段' "$out/$1.txt") 段 $(grep -E '^(完了|出错)' "$out/$1.txt" | tail -1)"; }
for l in zh ja en; do for m in fleurs book; do
  hear $m-$l material/$m-$l.wav $(locale $l) 30
  hear $m-$l-class material/$m-$l-class.wav $(locale $l) 30
  hear $m-$l-class-far material/$m-$l-class.wav $(locale $l) 30 far
done; done
for l in zh ja en; do for s in 15 60; do hear fleurs-$l-class-$s material/fleurs-$l-class.wav $(locale $l) $s; done; done
for l in zh ja en; do
  python3 -I - material/fleurs-$l-class.wav material/three-$l.wav <<'PY'
import sys, wave
with wave.open(sys.argv[1]) as a, wave.open(sys.argv[2], "wb") as b: b.setparams(a.getparams()); b.writeframes(a.readframes(180 * 16000))
PY
  hear three-$l material/three-$l.wav zh_CN,ja_JP,en_US 30
done
cp material/*.tsv "$out/"; python3 -I scripts/class/texts.py "$out"
# 换成读音再比，写法不同读法一样的就算对。先把每份听到的字连成一行
for f in "$out"/*ja*.txt; do case $f in *book-ja.txt|*read*) continue ;; esac; grep '^字' "$f" | cut -f4- | sed -E 's/\|[^\t]*//g; s/\t//g' > "$f.heard"; "$tool" read "$f.heard" ja > "$f.read"; done
cut -f3 "$out/fleurs-ja.tsv" > "$out/truth-ja.heard"; "$tool" read "$out/truth-ja.heard" ja > "$out/truth-ja.read"; "$tool" read "$out/book-ja.txt" ja > "$out/book-ja.read"; "$tool" read "$out/book-zh.txt" zh > "$out/book-zh.hans"
