#!/bin/bash
# 选取器选好以后，三种拍法哪种不要“屏幕录制”权限。每种用一个没用过的包名，点同一个窗口。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
printf '目标窗口里的字。\n第二行：田中さんへの返信、来週の火曜でお願いします。\nThe quick brown fox.\n' > "$W/target.txt"; open -a TextEdit "$W/target.txt"; sleep 3
osascript -e 'tell application "System Events" to tell process "TextEdit" to set position of window 1 to {180, 160}' -e 'tell application "System Events" to tell process "TextEdit" to set size of window 1 to {900, 560}'
warn=universalAccessAuthWarn
for how in stream image screenshot; do
  say "== $how"
  app=$(make_app "shot-$how"); mark; open -n "$app" --args picker --exclude bundle --shoot $how --out "$OUT/$how"; wait_for "$OUT/$how.txt" 叫出了选取器 15; sleep 3; shot "$how-1-picker"
  hand click 630 440; sleep 1; shot "$how-2-soon"; sleep 3; shot "$how-3-after"; cutlog "$how.system"; cat "$OUT/$how.txt"
  echo "—— 弹窗：$(words $warn 2>/dev/null | grep -E 'Text' | head -1 | cut -d'|' -f2)"; osascript -e "tell application \"System Events\" to tell process \"$warn\" to click button \"Deny\" of window 1" 2>/dev/null
  echo "—— 权限日志"; grep "org.example.capture.shot-$how" "$OUT/$how.system.log" | grep 'Handling access request to kTCCServiceScreenCapture' | cut -c1-24,60-420 | sed 's/binary_path=[^}]*//'
  grep -E 'replayd.*(hasScreenCaptureAccess|ContentPickerFilter|skip alert|requireAlert|TCC (Allow|Disallow)|pickerDidEnd|createAndStartStream)' "$OUT/$how.system.log" | cut -c1-24,50-260 | tail -14
  echo "—— 系统的截屏记录里有没有它：$(defaults read "$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist" 2>/dev/null | grep -c "shot-$how")"
  pkill -f "shot-$how.app"; sleep 1
done
exit 0
