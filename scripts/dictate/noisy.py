# 给一段声音垫上一直响的底噪，比说话轻几分贝。用法：python3 noisy.py <原来的> <写到哪> <轻几分贝>
import array, math, random, sys, wave
with wave.open(sys.argv[1]) as f: head, a = f.getparams(), array.array("h", f.readframes(f.getnframes()))
random.seed(3); level = sorted(abs(x) for x in a[::50])[int(len(a) / 50 * .85)]; low = 0.0; want = level * 10 ** (-float(sys.argv[3]) / 20); out = array.array("h", bytes(len(a) * 2))
hum = []
for _ in range(160000): low = low * 0.95 + random.gauss(0, 1) * 0.05; hum.append(low)
size = sum(map(abs, hum)) / len(hum)
for i, x in enumerate(a): out[i] = max(-32768, min(32767, int(x + hum[i % 160000] / size * want)))
with wave.open(sys.argv[2], "wb") as f: f.setparams(head); f.writeframes(out.tobytes())
