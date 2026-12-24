# 把几段声音接成一长段，中间各空一会儿。用法：python3 join.py <真人的在哪> <合成的在哪，也放那里>
import sys, wave
human, sound = sys.argv[1:3]
mixed = [f"{human}/mix{i}" for i in ["00193", "00208", "00225", "00228", "00229", "00238", "00243", "00269", "00272", "00297", "00299", "00328", "00332", "00347", "00392"]]
for name, parts, gap in [
    ("human-zh", [f"{human}/{x}" for x in ["zhp1", "zhp7", "zhp5"]], 1.5), ("human-ja", [f"{human}/{x}" for x in ["jap9", "jap6", "jap10"]], 1.5),
    ("human-en", [f"{human}/{x}" for x in ["enp5", "enp7", "enp1"]], 1.5), ("human-all", [f"{human}/{x}" for x in ["zhp1", "jap6", "enp5", "mix00238"]], 1.5),
    ("human-mix", mixed, 2), ("short", [f"{sound}/s{i}" for i in range(1, 13)], 2.5)]:
    with wave.open(f"{sound}/{name}.wav", "wb") as out:
        for i, part in enumerate(parts):
            with wave.open(part + ".wav") as one:
                if i == 0: out.setparams(one.getparams())
                else: out.writeframes(b"\0\0" * int(16000 * gap))
                out.writeframes(one.readframes(one.getnframes()))
