"""造一段谁也不重样的噪声，按位置对得出是哪一刻。同一个种子每次都一样。用法：noise.py <文件.wav> <种子> <秒数> [响几秒 停几秒 停几秒 …]"""
import array, random, sys, wave

def noise(seed, seconds, rate=48000):
    draw, low, out = random.Random(seed).random, 0.0, array.array("h")
    for _ in range(int(seconds * rate)):
        low += (draw() * 2 - 1 - low) * 0.25            # 去掉高频，像说话
        out.append(int(low * 0.6 * 32767))
    return out

if __name__ == "__main__":
    with wave.open(sys.argv[1], "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(48000)
        sound, at, pauses, i = noise(int(sys.argv[2]), float(sys.argv[3])), 0, [float(x) for x in sys.argv[5:]], 0
        while pauses and at < len(sound):                # 响一阵，停一阵；停的时候是真的零
            at += int(float(sys.argv[4]) * 48000); end = min(at + int(pauses[i % len(pauses)] * 48000), len(sound)); i += 1
            sound[at:end] = array.array("h", bytes(2 * max(end - at, 0))); at = end
        f.writeframes(sound.tobytes())
