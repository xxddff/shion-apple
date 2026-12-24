# 把几段声音接成一长段，每段后面空几秒；打印一共多少秒。用法：python3 long.py <写到哪> <空几秒> <声音…>
import sys, wave
target, gap, parts = sys.argv[1], float(sys.argv[2]), sys.argv[3:]
with wave.open(target, "wb") as out:
    for i, part in enumerate(parts):
        with wave.open(part) as one:
            if i == 0: out.setparams(one.getparams())
            out.writeframes(one.readframes(one.getnframes()) + b"\0\0" * int(16000 * gap))
    print(out.getnframes() // 16000)
