#!/bin/bash
# 真的 ShionReborn.app：装好之后没打开过，从别的 App 点“问 Shion”，看它能不能自己起来、把那段文字放进速问。
# 界面还没接，这里临时在 App 开场时接一行，不推。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage; cd "$here/.."
python3 - <<'PY'
p='Apps/ShionMac/ShionMacApp.swift'; s=open(p).read(); old='''        _shion = State(initialValue: rootShion)
'''
assert s.count(old)==1
open(p,'w').write(s.replace(old, '''        ThisMac.onSelection { got in
            panelController.state.promptText = "\\(got.app ?? "?")｜\\(got.content)"
            panelController.showPanel()
        }
'''+old))
PY
git diff -- Apps | head -20
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen > /dev/null 2>&1; xcodegen generate --quiet
xcodebuild -quiet -project ShionApple.xcodeproj -scheme ShionMac -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$W/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$W/build.log" 2>&1 || { grep 'error:' "$W/build.log" | head; exit 1; }
pkill -f Lib.app; rm -rf /Applications/Lib.app      # 两个 App 的服务同名，系统会在名字后面加上 App 名
app=/Applications/ShionReborn.app; cp -R "$W/derived/Build/Products/Release/ShionReborn.app" /Applications/; codesign --force --deep --sign - $app 2>/dev/null
plutil -extract NSServices json -o - $app/Contents/Info.plist; echo; for l in en zh-Hans ja; do echo "$l $(plutil -p $app/Contents/Resources/$l.lproj/ServicesMenu.strings | tr -d '\n') $(plutil -extract NSAppleEventsUsageDescription raw $app/Contents/Resources/$l.lproj/InfoPlist.strings)"; done
git checkout -q -- Apps; /System/Library/CoreServices/pbs -update; sleep 5
printf '要选中的一段：田中さんへ、来週の火曜でお願いします。' > "$W/sel.txt"; open -a TextEdit "$W/sel.txt"; sleep 4; hand key 0 cmd; sleep 1; pgrep -lx ShionReborn; shot app-1-before
osascript -e 'tell application "System Events" to tell process "TextEdit" to click menu item "Ask Shion" of menu 1 of menu item "Services" of menu 1 of menu bar item 2 of menu bar 1' 2>&1; sleep 6; pgrep -lx ShionReborn; shot app-2-cold
osascript -e 'tell application "TextEdit" to activate' 2>/dev/null || open -a TextEdit; sleep 2; hand key 0 cmd; sleep 1
osascript -e 'tell application "System Events" to tell process "TextEdit" to click menu item "Ask Shion" of menu 1 of menu item "Services" of menu 1 of menu bar item 2 of menu bar 1' 2>&1; sleep 3; shot app-3-warm; head -20 "$OUT/app-2-cold.windows.txt"
pkill -x ShionReborn; exit 0
