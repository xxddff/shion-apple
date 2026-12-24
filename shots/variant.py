"""把随手问面板改成几种写法之一：variant.py <now|quiet|return>"""
import sys
from pathlib import Path
p = Path("Sources/ShionUI/QuickAskPanelController.swift"); s = p.read_text()
def sub(a, b, n=1):
    global s
    assert s.count(a) >= 1, a
    s = s.replace(a, b, n)
show = "        NSApp.activate(ignoringOtherApps: true)\n        p.makeKeyAndOrderFront(nil)\n"
if sys.argv[1] == "quiet":      # 不激活自己
    sub("styleMask: [.titled, .closable, .fullSizeContentView],", "styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],")
    sub(show, "        p.makeKeyAndOrderFront(nil)\n")
if sys.argv[1] == "return":     # 照旧激活，但只让面板出来，收起时还回去
    sub("override var canBecomeMain: Bool { false }", "override var canBecomeMain: Bool { true }")
    sub("    private(set) var panel: QuickAskVibrancyPanel?\n", "    private(set) var panel: QuickAskVibrancyPanel?\n    private var before: NSRunningApplication?\n")
    sub(show, "        before = NSWorkspace.shared.frontmostApplication\n        p.makeKeyAndOrderFront(nil); p.makeMain()\n        NSApp.activate(ignoringOtherApps: true)\n")
    sub("        panel?.orderOut(nil)\n        isVisible = false\n", "        panel?.orderOut(nil)\n        isVisible = false\n        if let before, before != .current { before.activate() }\n        before = nil\n")
p.write_text(s)
