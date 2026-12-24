"""把要防的错误一处处放回正式代码，看碰真文件夹的那几条测试拦不拦得住。在 Mac 上跑，改完都恢复。"""
import re, subprocess, time
from pathlib import Path

SOURCE = Path("Sources/ShionMacSystem/FolderWatch.swift")
MUTATIONS = [
    ("文件夹搬走了还听老地方", "if stirrings?.path != root.path {", "if stirrings == nil {"),
    ("搬走以后书签不换新的", "if isStale, let fresh", "if false, let fresh"),
    ("废纸篓里的接着看", '$0.hasPrefix(".Trash")', '$0.hasPrefix(".没有")'),
    ("藏着的也收", "options: .skipsHiddenFiles", "options: []"),
    ("临时文件也收", "where !WatchedFolder.skips(item.lastPathComponent, beside: names)", "where names.count >= 0"),
    ("空文件也收", "values.isRegularFile == true, values.fileSize != 0", "values.isRegularFile == true"),
    ("文件包拆开收", "if values.isPackage == true {", "if values.isPackage == nil {"),
    ("打不开的子文件夹当成空的", 'closed.append(path + "/"); ', ""),
    ("停没停笔看改动时间", "touched: values.attributeModificationDate?.micros ?? written", "touched: written"),
    ("分不出换了一份", "placed: values.addedToDirectoryDate?.micros ?? written", "placed: written"),
    ("记不住创建时间", "created: values.creationDate?.micros ?? 0", "created: written"),
    ("不听动静", "FSEventStreamStart(stream)", "_ = stream"),
    ("找不到文件夹当成空的", "try look.around(root)", "try? look.around(root)"),
    ("只算头一块", "hash.update(data: part)", "hash.update(data: part.prefix(4))"),
]
text, survived = SOURCE.read_text(), []
try:
    for name, old, new in MUTATIONS:
        assert text.count(old) == 1, (name, text.count(old))
        time.sleep(1.5); SOURCE.write_text(text.replace(old, new))
        try: run = subprocess.run(["swift", "test", "--filter", "FolderWatchTests"], capture_output=True, text=True, timeout=240); out, code = run.stdout + run.stderr, run.returncode
        except subprocess.TimeoutExpired as late: out, code = (late.stdout or b"").decode() + "Test run started 超时", 1
        failed = sorted(set(re.findall(r"✘ Test (\w+)\(", out)))
        verdict = "编不过 ！！" if "Test run started" not in out else "拦住" if code else "没拦住 ！！"
        if verdict != "拦住": survived.append(name)
        print(f"{verdict}  {name}：{'、'.join(failed) or out[-200:] if code else ''}", flush=True)
finally: SOURCE.write_text(text)
print("没拦住的：", survived or "没有")
