"""把要防的错误一个个放回去，看测试拦不拦得住。在机器上的检出目录里改，改完还原。用法：python3 trial/mutate.py"""
import pathlib, re, subprocess, sys, time

CODE, APP = "Sources/ShionMacSystem/", "Apps/ShionMac/"
FILE, TEXT = "        if board.types?.contains(.fileURL) == true { return .files }\n", "if board.types?.contains(.string) == true {"
CASES = [
    ("复制的文件当成文件名", CODE + "Clipboard.swift", FILE, "", "aCopiedFileIsNeitherItsNameNorItsIcon"),
    ("复制的几格当成图", CODE + "Clipboard.swift", TEXT, "if board.types?.contains(.string) == true, !board.canReadObject(forClasses: [NSImage.self]) {", "copiedCellsAreTextNotAPicture"),
    ("现成的 PNG 又转一遍", CODE + "Clipboard.swift", "board.data(forType: .png) ?? ", "", "aPictureComesBackAsPNGAtItsOwnSize"),
    ("没有能带的也给一个", CODE + "Clipboard.swift", "guard let content else { throw AttachError(.clipboardEmpty) }", 'guard let content = content ?? Attached.Content.text("") as Attached.Content? else { throw AttachError(.clipboardEmpty) }', "nothingToBringIsAProblem"),
    ("空的文字也算一样", CODE + "Clipboard.swift", ".flatMap { $0.isEmpty ? nil : .text($0) }", ".map { .text($0) }", "nothingToBringIsAProblem"),
    ("拿了剪贴板里原来的图", CODE + "Screen.swift", "var seen = board.changeCount\n", "var seen = -1\n", "waitsForANewPicture"),
    ("复制了字也当成框好了", CODE + "Screen.swift", "if Clipboard.kind(board) == .image { return", "if Clipboard.kind(board) != nil { return", "waitsForANewPicture"),
    ("不想等了还报错", CODE + "Screen.swift", "        return nil\n    }\n}\n", "        throw AttachError(.clipboardEmpty)\n    }\n}\n", "givingUpGivesNothing"),
    ("服务的方法名对不上", APP + "Info.plist", "<string>askShion</string>", "<string>askShionNow</string>", "namesInTheAppMatchTheCode"),
    ("漏了 NSRequiredContext", APP + "Info.plist", "\t\t\t<key>NSRequiredContext</key>\n\t\t\t<dict/>\n", "", "namesInTheAppMatchTheCode"),
    ("日文菜单没有名字", APP + "ja.lproj/ServicesMenu.strings", '"Ask Shion" = ', '"Ask" = ', "namesInTheAppMatchTheCode"),
    ("中文没写为什么要问浏览器", APP + "zh-Hans.lproj/InfoPlist.strings", '"NSAppleEventsUsageDescription" = ', '"Other" = ', "namesInTheAppMatchTheCode"),
    ("选中的文字当成剪贴板的", CODE + "SelectionService.swift", ".selection(text)", ".text(text)", "handsOverTheSelection"),
    ("空的选区也送过来", CODE + "SelectionService.swift", ", !text.isEmpty else", " else", "handsOverTheSelection"),
]

bad = 0
for name, path, old, new, expected in CASES:
    path = pathlib.Path(path); good = path.read_text()
    assert good.count(old) == 1, (name, good.count(old))
    time.sleep(1.5); path.write_text(good.replace(old, new))
    run = subprocess.run(["swift", "test", "--filter", "ClipboardTests|SelectionServiceTests|AreaTests"], capture_output=True, text=True)
    path.write_text(good)
    failed = sorted(set(re.findall(r"✘ Test (\w+)\(", run.stdout + run.stderr)))
    ok = expected in failed; bad += not ok
    print("拦住了" if ok else "没拦住！", name, "→", failed or (run.stdout + run.stderr)[-400:], flush=True)
sys.exit(bad)
