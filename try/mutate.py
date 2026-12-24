"""把要防的错误一处处放回去，看碰真文件夹的那几条测试拦不拦得住。在 Mac 上跑，只改另抄的一份。用法：mutate.py [名字里的几个字…]"""
import os, re, shutil, subprocess, sys, time
from pathlib import Path

HERE, WORK = Path.cwd(), Path(os.environ["RUNNER_TEMP"]) / "mutant"
MUTATIONS = [
    ("文件夹搬走了还听老地方", "if stirrings?.path != root.path {", "if stirrings == nil {"),
    ("搬走以后书签不换新的", "if isStale || url.path != self.url?.path, let fresh", "if false, let fresh"),
    ("废纸篓里的接着看", '$0.hasPrefix(".Trash")', '$0.hasPrefix(".没有")'),
    ("藏着的也收", "options: .skipsHiddenFiles", "options: []"),
    ("临时文件也收", "where !WatchedFolder.skips(item.lastPathComponent, beside: names)", "where names.count >= 0"),
    ("空文件也收", "values.isRegularFile == true, values.fileSize != 0", "values.isRegularFile == true"),
    ("文件包拆开收", "if values.isPackage == true {", "if values.isPackage == nil {"),
    ("打不开的子文件夹当成空的", 'closed.append(path + "/"); ', ""),
    ("停没停笔看改动时间", "touched: values.attributeModificationDate?.micros ?? written", "touched: written"),
    ("分不出换了一份", "placed: values.addedToDirectoryDate?.micros ?? written", "placed: written"),
    ("记不住创建时间", "created: values.creationDate?.micros ?? 0", "created: written"),
    ("不听动静", "        FSEventStreamStart(stream)\n", ""),
    ("读不了的文件夹当成空的", "try look.around(root)", "try? look.around(root)"),
    ("读不了就不再试", "wait: Double? = max(1, quiet / 2)", "wait: Double?"),
    ("等着的不报数", "update.waiting = busy; ", ""),
    ("只算头一块的开头", "hash.update(data: part)", "hash.update(data: part.prefix(4))"),
]
(WORK / "Sources/ShionMacSystem").mkdir(parents=True, exist_ok=True); (WORK / "Tests/T").mkdir(parents=True, exist_ok=True)
(WORK / "Package.swift").write_text(f'''// swift-tools-version: 6.4
import PackageDescription
let package = Package(name: "Mutant", platforms: [.macOS(.v26)], dependencies: [.package(name: "ShionCore", path: "{HERE}/Core")], targets: [
    .target(name: "ShionMacSystem", dependencies: [.product(name: "ShionKit", package: "ShionCore")]), .testTarget(name: "T", dependencies: ["ShionMacSystem"]),
])''')
shutil.copy(HERE / "Sources/ShionMacSystem/WatchedFolder.swift", WORK / "Sources/ShionMacSystem")
shutil.copy(HERE / "Tests/ShionMacSystemTests/FolderWatchTests.swift", WORK / "Tests/T")
text, target, survived = (HERE / "Sources/ShionMacSystem/FolderWatch.swift").read_text(), WORK / "Sources/ShionMacSystem/FolderWatch.swift", []

def test(code):
    time.sleep(1.2); target.write_text(code)
    try: run = subprocess.run(["swift", "test", "--package-path", WORK], capture_output=True, text=True, timeout=300)
    except subprocess.TimeoutExpired: return "卡住了", True
    out = run.stdout + run.stderr
    if "Test run started" not in out: return "编不过：" + out[-400:], None
    return "、".join(sorted(set(re.findall(r"✘ Test (\w+)\(", out)))), run.returncode != 0

print("原样：", test(text), flush=True)
for name, old, new in MUTATIONS:
    if sys.argv[1:] and not any(word in name for word in sys.argv[1:]): continue
    assert text.count(old) == 1, (name, text.count(old))
    words, caught = test(text.replace(old, new))
    if not caught: survived.append(name)
    print("拦住" if caught else "没拦住 ！！", f"{name}：{words}", flush=True)
print("没拦住的：", survived or "没有")
