"""只在试的分支里改：剪贴板里只有图的时候，让“粘贴”也能点。"""
from pathlib import Path
p = Path("Sources/ShionUI/MacMessageInput.swift"); s = p.read_text()
old = "        override func paste(_ sender: Any?) {\n"
assert s.count(old) == 1
p.write_text(s.replace(old, """        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(paste(_:)), canAcceptAttachmentDrop(from: .general) { return true }
            return super.validateUserInterfaceItem(item)
        }

""" + old))
