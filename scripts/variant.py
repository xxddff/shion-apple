"""按名字改一处写法，用来找侧栏空白是哪一句引起的。只改机器上的检出目录，不推。用法：variant.py <名字>；不给名字就列出全部。"""
import sys
from pathlib import Path

VIEW = "Sources/ShionUI/ShionRootWorkspaceView.swift"
APP = "Apps/ShionMac/ShionMacApp.swift"
RIGID = "                        .fixedSize(horizontal: false, vertical: true)\n"
HEADING = """                        .foregroundStyle(p.inkPrimary)
                        .multilineTextAlignment(.center)
"""
SUBTITLE = """                        .foregroundStyle(p.inkSecondary)
                        .multilineTextAlignment(.center)
"""
FILL = """            Spacer(minLength: 78)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
"""
DETAIL = "            deskDetailCanvas(palette: p, includeSnapshotChromeBar: false)\n"

heading = (VIEW, HEADING + RIGID, HEADING)
subtitle = (VIEW, SUBTITLE + RIGID, SUBTITLE)
VARIANTS = {
    "asis": [],
    "loose-heading": [heading],                                                        # 空白页的标题不再硬要高度
    "loose-subtitle": [subtitle],                                                      # 副标题不再硬要高度
    "loose-both": [heading, subtitle],
    "min-height": [(VIEW, FILL, FILL.replace("maxWidth: .infinity, maxHeight", "maxWidth: .infinity, minHeight: 0, maxHeight"))],
    "detail-min-height": [(VIEW, DETAIL, DETAIL + "                .frame(minHeight: 0)\n")],
    "turn": [(APP, "                shion: shion,\n                newDiscussionTrigger",                # 代码不动，只给一段示例对话，右边就是能滚动的页面
              "                shion: shion,\n                previewTurns: [RebornPreviewTurn.editorialSample(in: .zhHans)],\n                newDiscussionTrigger")],
}

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(" ".join(VARIANTS))
        raise SystemExit
    for path, old, new in VARIANTS[sys.argv[1]]:
        text = Path(path).read_text()
        assert text.count(old) == 1, (sys.argv[1], path, text.count(old))
        Path(path).write_text(text.replace(old, new))
