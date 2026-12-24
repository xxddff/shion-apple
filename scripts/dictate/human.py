# 取几段真人说的话来试：FLEURS（念书面句子，中日英）、ASCEND（香港学生聊天，一句里夹着中文和英文）。
# 只在 CI 里现取现用，不放进仓库。用法：python3 human.py <放哪里>
import json, sys, tarfile, time, urllib.request
from pathlib import Path

out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
def again(work):                                                    # 网偶尔会断，断了从头再来，别白占一台 Mac
    for _ in range(4):
        try: return work()
        except Exception as e: print("再试一次：", e, flush=True); time.sleep(5)
    return work()
def get(url): return urllib.request.urlopen(url, timeout=60)
rows = []
fleurs = "https://huggingface.co/datasets/google/fleurs/resolve/main/data/"
def ten(config, locale, name):
    text, found = {cells[1]: cells[2] for cells in (line.split("\t") for line in get(fleurs + config + "/test.tsv").read().decode().split("\n") if line)}, []
    with tarfile.open(fileobj=get(fleurs + config + "/audio/test.tar.gz"), mode="r|gz") as sounds:
        for item in sounds:
            key = item.name.split("/")[-1]
            if not item.isfile() or key not in text: continue
            found.append([f"{name}{len(found) + 1}", locale, "-", text[key]])
            (out / f"{found[-1][0]}.raw.wav").write_bytes(sounds.extractfile(item).read())
            if len(found) == 10: return found
for one in [("cmn_hans_cn", "zh_CN", "zhp"), ("ja_jp", "ja_JP", "jap"), ("en_us", "en_US", "enp")]: rows += again(lambda: ten(*one))
# 夹着英文的多取一些：前 15 段拿来定规矩，后面的拿来验
wanted = {"00193", "00208", "00225", "00228", "00229", "00238", "00243", "00269", "00272", "00297", "00299", "00328", "00332", "00347", "00392",
          "00009", "00138", "00188", "00211", "00215", "00227", "00233", "00240", "00248", "00251", "00259", "00264", "00276", "00295", "00304", "00311", "00317", "00329", "00346", "00352", "00389", "00391", "00394"}
for offset in range(0, 400, 100):
    page = again(lambda: json.load(get(f"https://datasets-server.huggingface.co/rows?dataset=CAiRE/ASCEND&config=main&split=test&offset={offset}&length=100")))
    for row in (r["row"] for r in page["rows"]):
        if row["id"] in wanted:
            (out / f"mix{row['id']}.raw.wav").write_bytes(again(lambda: get(row["audio"][0]["src"]).read()))
            rows.append([f"mix{row['id']}", "zh_CN", "-", row["transcription"]])
(out / "table.tsv").write_text("".join("\t".join(r) + "\n" for r in rows))
print(len(rows), "段")
