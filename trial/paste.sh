#!/bin/bash
# 把一条回答贴进文本编辑和备忘录，看成了什么样。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
swift build --package-path "$here" 2>&1 | tail -1; paste=$(swift build --package-path "$here" --show-bin-path)/Paste
open -a TextEdit; sleep 4; open -a Notes; sleep 10; hand click 932 742; sleep 4; hand key 45 cmd; sleep 3; hand click 756 532; sleep 3
"$paste" "$here/steps.md"
open -a TextEdit; sleep 2; hand key 45 cmd; sleep 2; hand key 9 cmd; sleep 3; shot textedit
open -a Notes; sleep 2; hand key 45 cmd; sleep 3; hand key 9 cmd; sleep 5; shot notes
exit 0
