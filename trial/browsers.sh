#!/bin/bash
# 别的浏览器：装上，看脚本字典里有没有那几个代码，再真的问一遍。用法：browsers.sh <cask 或者已经装好的 App 名字…>
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage; serve
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
app=$(make_app browser-more '<key>NSAppleEventsUsageDescription</key><string>Shion reads the page you add.</string>')
for cask in "$@"; do
  if [ -d "/Applications/$cask.app" ]; then new="/Applications/$cask.app"; else
  ls -d /Applications/*.app | sort > "$W/before"; brew install --cask -q "$cask" > "$W/brew.log" 2>&1 || { echo "== $cask 装不上"; tail -2 "$W/brew.log"; continue; }
  new=$(ls -d /Applications/*.app | sort | comm -13 "$W/before" - | head -1); [ -n "$new" ] || { echo "== $cask 没有新的 App"; continue; }
  fi
  id=$(defaults read "$new/Contents/Info" CFBundleIdentifier); name=$(basename "$new" .app); xattr -dr com.apple.quarantine "$new"
  echo "== ${cask}：${name} ${id} $(defaults read "$new/Contents/Info" CFBundleShortVersionString)"
  sdef "$new" 2>/dev/null > "$OUT/$cask.sdef"; echo "字典 $(wc -c < "$OUT/$cask.sdef") 字节，$(for c in acTa 'URL ' cTab pURL ctxt CrSuExJa sfridojs; do grep -q "code=\"$c\"" "$OUT/$cask.sdef" && printf '有[%s] ' "$c"; done)"
  if [ "$name" = Firefox ]; then firefox_open; else open -a "$name" http://127.0.0.1:8123/page.html --args --no-first-run --no-default-browser-check --use-mock-keychain --disable-search-engine-choice-screen & fi; sleep 15; shot "$cask-1"
  open -n "$app" --args browser --app "$id" --out "$OUT/$cask"; sleep 5; shot "$cask-2-prompt"
  osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click (first button of window 1 whose name is "Allow")' 2>&1 | tail -1; wait_for "$OUT/$cask.txt" ' 完' 30; cat "$OUT/$cask.txt"; pkill -f browser-more; pkill -x "$name"; sleep 2
done
exit 0
