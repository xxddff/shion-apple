#!/bin/bash
# #29：同一条测试连跑几十遍。先跑改过的，再换回原来那份比一比；各有一半在机器很忙的时候跑。
set -uo pipefail
mkdir -p "$OUT"; git fetch -q --depth 3 origin pull/29/head && git worktree add -q "$RUNNER_TEMP/pr29" FETCH_HEAD && cd "$RUNNER_TEMP/pr29" || exit 1
git log --oneline -2; bash scripts/stage_mac_display.sh
T=NativeWindowTests/testInteractiveSidebarToggleAndPairingSheetPressInRealWindow
loop() { # loop <说明> <几遍>
  local ok=0 bad=0 began=$SECONDS
  for _ in $(seq "$2"); do
    if swift test --skip-build --filter "$T" > "$RUNNER_TEMP/one.log" 2>&1 && grep -q "Executed 1 test" "$RUNNER_TEMP/one.log"; then ok=$((ok + 1)); else bad=$((bad + 1)); grep -E 'error:|Executed' "$RUNNER_TEMP/one.log" | cut -c1-260 | head -3; fi
  done
  echo "$1：$2 遍，过 ${ok}，没过 ${bad}，用了 $((SECONDS - began)) 秒"
}
both() {
  swift build --build-tests 2>&1 | grep -E 'error:|Compiling|Build complete' | tail -2
  loop "$1，平常" 25
  for _ in $(seq "$(sysctl -n hw.ncpu)"); do yes > /dev/null & done; loop "$1，机器很忙" 25; pkill -x yes
}
{ both 改过的; git show HEAD~1:Tests/ShionUITests/NativeWindowTests.swift > Tests/ShionUITests/NativeWindowTests.swift; both 原来的; } 2>&1 | tee "$OUT/sidebar.txt"
