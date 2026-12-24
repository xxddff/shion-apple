#!/bin/bash
# 把一条回答贴进文本编辑和备忘录，看成了什么样。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
swift build --package-path "$here" 2>&1 | tail -3; paste=$(swift build --package-path "$here" --show-bin-path)/Paste
"$paste" "$here/answer.md"
say "文本编辑"
osascript -e 'tell application "TextEdit" to activate' -e 'tell application "TextEdit" to make new document' -e 'tell application "TextEdit" to set bounds of window 1 to {60, 60, 900, 960}'; sleep 2
hand key 9 cmd; sleep 3; shot textedit
osascript -e 'tell application "TextEdit" to text of document 1' | head -60
osascript -e 'tell application "TextEdit" to close document 1 saving no'; pkill -x TextEdit
say "备忘录"
open -a Notes; sleep 12; shot notes-1; words Notes | head -40
press Notes Continue; sleep 3; shot notes-2; hand key 45 cmd; sleep 3; hand key 9 cmd; sleep 5; shot notes-3
exit 0
