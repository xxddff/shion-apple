#!/bin/bash
# 带文件、带眼前的东西，在真 App 里走一遍。用法：attach.sh "<组名> <组名>…"
set -uo pipefail
source "$(dirname "$0")/lib.sh"; stage_all; pair
for group in $1; do source "shots/$group.sh" 2>&1 | tee "$OUT/$group.txt"; done
log show --last 25m --style compact --predicate "process == \"$name\" AND (messageType == error OR messageType == fault)" 2>/dev/null | sed 's/^[0-9: .-]*//' | cut -c1-260 | sort | uniq -c | sort -rn | head -60 > "$OUT/$group-errors.txt"
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i shion && cp ~/Library/Logs/DiagnosticReports/*hion* "$OUT/"
exit 0
