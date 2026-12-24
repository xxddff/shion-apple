# 几句不同语言的话挤在同一段里（停得不够久，或者机器忙不过来没切开），接成一段段的来试。
# 用法：python3 mixes.py <真人的在哪> <放哪里>；要在 Mac 上跑（用 say）。原句写在 <放哪里>.tsv。
import random, subprocess, sys, wave
from pathlib import Path
human, out = Path(sys.argv[1]), Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True); random.seed(3); work = Path(str(out) + "-parts"); work.mkdir(exist_ok=True)
voices = {"zh": ("Tingting", "第{}件事是订会议室。"), "ja": ("Kyoko", "{}番目の予定は会議です。"), "en": ("Samantha", " Item number {} is the budget.")}
def say(kind, i):
    voice, text = voices[kind]; path = work / f"{kind}{i}.wav"
    subprocess.run(["say", "-v", voice, "-o", str(path), "--data-format=LEI16@16000", text.format(i)], check=True); return path, text.format(i)
def join(name, parts, gaps):
    with wave.open(str(out / f"{name}.wav"), "wb") as w:
        for (path, _), gap in zip(parts, gaps + [0]):
            with wave.open(str(path)) as one:
                if w.getnframes() == 0 and path == parts[0][0]: w.setparams(one.getparams())
                w.writeframes(one.readframes(one.getnframes()) + b"\0\0" * int(16000 * gap))
    rows.append(f"{name}\t{''.join(text for _, text in parts)}\n")
rows = []
for k in range(40):                                                 # 数字句：日、英、中、日，照半小时那段并在一起时的样子
    i = 3 * k + 2
    join(f"num{i}", [say("ja", i), say("en", i + 1), say("zh", i + 2), say("ja", i + 3)], [random.choice([1.5, 1.7, 1.9, 2.1, 2.5]) for _ in range(3)])
text = {c[0]: c[3] for c in (l.rstrip("\n").split("\t") for l in open(human / "table.tsv", encoding="utf-8"))}
pick = {k: random.sample(range(1, 11), 10) for k in ("zhp", "jap", "enp")}
for n, (a, b) in enumerate([("enp", "zhp")] * 8 + [("zhp", "enp")] * 5 + [("jap", "zhp")] * 4 + [("enp", "jap")] * 4 + [("zhp", "jap")] * 3):
    x, y = f"{a}{pick[a][n % 10]}", f"{b}{pick[b][(n * 3) % 10]}"
    join(f"real{n}", [(human / f"{x}.wav", " " + text[x]), (human / f"{y}.wav", " " + text[y])], [random.choice([0.8, 1.0, 1.2])])
Path(str(out) + ".tsv").write_text("".join(rows), encoding="utf-8")
print(len(rows), "段")
