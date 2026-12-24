# 把几段真人的声音接成一长段，中间各空一秒半。用法：python3 join.py <单段在哪> <放哪里>
import sys, wave
source, target = sys.argv[1:3]
for name, parts in {"zh": ["zhp1", "zhp7", "zhp5"], "ja": ["jap9", "jap6", "jap10"], "en": ["enp5", "enp7", "enp1"], "all": ["zhp1", "jap6", "enp5", "mix00238"]}.items():
    with wave.open(f"{target}/human-{name}.wav", "wb") as out:
        for i, part in enumerate(parts):
            with wave.open(f"{source}/{part}.wav") as one:
                if i == 0: out.setparams(one.getparams())
                else: out.writeframes(b"\0\0" * 24000)
                out.writeframes(one.readframes(one.getnframes()))
