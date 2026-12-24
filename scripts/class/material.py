# 备好听课用的声音：每种语言两样，都在十分钟以上。
# fleurs-*：很多人念的书面句子（FLEURS，CC BY 4.0），一句接一句，每句从几秒到几秒、说的什么都知道。
# book-*：一个人一直念下去（LibriVox，公有领域），原文在 *.txt。
# 只在 CI 里现取现用，不放进仓库。用法：python3 material.py <放哪里> [每种 FLEURS 取几秒]；要在 Mac 上跑（用 afconvert）。
import html, json, random, re, subprocess, sys, tarfile, urllib.parse, urllib.request, wave
from pathlib import Path
out = Path(sys.argv[1]); raw = out / "raw"; raw.mkdir(parents=True, exist_ok=True); want = float(sys.argv[2]) if len(sys.argv) > 2 else 720
def get(url): return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"}), timeout=120)
def convert(a, b): subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", str(a), str(b)], check=True)
def frames(path):
    with wave.open(str(path)) as one: return one.readframes(one.getnframes())
def save(path, data):
    with wave.open(str(path), "wb") as w: w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(data)
random.seed(5)
base = "https://huggingface.co/datasets/google/fleurs/resolve/main/data/"
for config, name in [("cmn_hans_cn", "zh"), ("ja_jp", "ja"), ("en_us", "en")]:
    text = {c[1]: c[2] for c in (l.split("\t") for l in get(base + config + "/test.tsv").read().decode().split("\n") if l)}
    data, rows, other = bytearray(), [], bytearray()
    with tarfile.open(fileobj=get(base + config + "/audio/test.tar.gz"), mode="r|gz") as sounds:
        for item in sounds:
            key = item.name.split("/")[-1]
            if not item.isfile() or key not in text: continue
            (raw / "one.wav").write_bytes(sounds.extractfile(item).read()); convert(raw / "one.wav", raw / "two.wav"); sound = frames(raw / "two.wav")
            if len(data) < want * 32000:
                rows.append(f"{len(data) / 32000:.2f}\t{(len(data) + len(sound)) / 32000:.2f}\t{text[key]}\n")
                data += sound + b"\0\0" * int(16000 * random.choice([0.3, 0.5, 0.7, 1.0]))
            elif len(other) < 120 * 32000: other += sound
            else: break
    save(out / f"fleurs-{name}.wav", bytes(data)); save(raw / f"other-{name}.wav", bytes(other)); (out / f"fleurs-{name}.tsv").write_text("".join(rows), encoding="utf-8")
    print(f"fleurs-{name}", len(rows), "句", f"{len(data) / 32000:.0f} 秒", flush=True)
books = {"zh": ("chao_hua_si_she_jl_librivox", ["chaohuasishe_02_lu_64kb.mp3"]), "ja": ("garasudonouchi_1208_librivox", [f"garasudonouchi_0{i}_natsume_64kb.mp3" for i in (1, 2, 3)]),
         "en": ("throughmagicglasses_1503_librivox", ["throughmagicglasses_02_buckley_64kb.mp3"])}
for name, (item, files) in books.items():
    data = bytearray()
    for f in files:
        (raw / "one.mp3").write_bytes(get(f"https://archive.org/download/{item}/{f}").read()); convert(raw / "one.mp3", raw / "two.wav"); data += frames(raw / "two.wav") + b"\0\0" * 16000
    save(out / f"book-{name}.wav", bytes(data)); print(f"book-{name}", f"{len(data) / 32000:.0f} 秒", flush=True)
