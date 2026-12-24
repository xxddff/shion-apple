"""按名字改一处侧栏写法，用来找侧栏空白是哪一句引起的。只改机器上的检出目录，不推。用法：variant.py <名字>；不给名字就列出全部。"""
import re
import sys
from pathlib import Path

VIEW = Path("Sources/ShionUI/ShionRootWorkspaceView.swift")
WIDTH = "            .navigationSplitViewColumnWidth(min: 206, ideal: 228, max: 264)\n"
BAR = """            .safeAreaBar(edge: .bottom) {
                pairingStatusCapsuleButton(palette: p, useGlassInLiveMode: false)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
"""
ROWS = re.compile(r"            List \{\n.*?\n            \}\n(?=            \.listStyle\(\.sidebar\)\n)", re.S)
PLAIN = '            List {\n                Text("甲")\n                Text("乙")\n            }\n'
SPLIT = "NavigationSplitView(columnVisibility: $columnVisibility) {"
GROUP = """        Group {
            if isSnapshot {
                snapshotSplitWorkspace(palette: p)
            } else {
                liveSystemSplitWorkspace(palette: p)
            }
        }
"""

VARIANTS = {
    "asis": [],
    "no-bar": [(WIDTH + BAR, WIDTH)],                                                  # 去掉列表底下那条
    "bar-before-width": [(WIDTH + BAR, BAR + WIDTH)],                                  # 只换先后
    "inset": [(WIDTH + BAR, WIDTH + BAR.replace(".safeAreaBar(", ".safeAreaInset("))], # 换成老的 safeAreaInset
    "no-width": [(WIDTH + BAR, BAR)],
    "paper-stays": [("            p.paper.ignoresSafeArea()\n", "            p.paper\n")],  # 右边纸面不伸到侧栏底下
    "no-visibility": [(SPLIT, "NavigationSplitView {")],
    "selection": [("            List {\n                Section {\n", "            List(selection: .constant(String?.none)) {\n                Section {\n")],
    "plain-rows": [(ROWS, PLAIN)],                                                     # 行换成两句字，别的不动
    "no-group": [(GROUP, "        liveSystemSplitWorkspace(palette: p)\n")],
    "bare": [(ROWS, PLAIN), (WIDTH + BAR, ""), (SPLIT, "NavigationSplitView {")],
}

if len(sys.argv) < 2:
    print(" ".join(VARIANTS))
    raise SystemExit
text = VIEW.read_text()
for old, new in VARIANTS[sys.argv[1]]:
    found = old.findall(text) if isinstance(old, re.Pattern) else [old] * text.count(old)
    assert len(found) == 1, (sys.argv[1], len(found))
    text = text.replace(found[0], new)
VIEW.write_text(text)
