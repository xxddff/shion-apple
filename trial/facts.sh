#!/bin/bash
# 收集这台机器上的事实：版本、给过的权限、头文件、脚本字典、系统弹窗的原文。用法：facts.sh <放哪里>
set -uo pipefail
out=$1; mkdir -p "$out/headers" "$out/sdef" "$out/strings"; cd "$out"
[ -d /Applications/Xcode_27.2.app ] && export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
{ sw_vers; csrutil status; xcodebuild -version; xcrun --show-sdk-path; ls /Applications; id; launchctl managername; } | tee system.txt

echo "== 权限库里的截屏、自动化、辅助功能、剪贴板"
sys="/Library/Application Support/com.apple.TCC/TCC.db"
for db in "$sys" "$HOME/Library/Application Support/com.apple.TCC/TCC.db" $(sudo find /private/var/containers/Data/ProtectedSystem -path '*com.apple.TCC/TCC.db' 2>/dev/null | tr ' ' '?'); do
  echo "-- $db"; sudo sqlite3 "$db" "select service,client,client_type,auth_value,auth_reason,indirect_object_identifier from access where service in ('kTCCServiceScreenCapture','kTCCServiceAppleEvents','kTCCServiceAccessibility','kTCCServicePasteboard','kTCCServicePostEvent') order by 1,2" 2>&1
done > tcc.txt; wc -l tcc.txt
sudo sqlite3 "$sys" .schema > tcc-schema.txt 2>&1
T=/System/Library/PrivateFrameworks/TCC.framework
strings -a "$T/Support/tccd" "$T/Versions/A/Resources/tccd" 2>/dev/null | grep -E '^kTCCService' | sort -u > tcc-services.txt
find "$T/" -name '*.loctable' -o -name '*.strings' > "strings/tcc-files.txt"
for f in $(find "$T/" -name '*.loctable'); do plutil -convert json -o "strings/tcc-$(basename "$f").json" "$f"; done
for l in en zh_CN zh-Hans ja; do for f in $(find "$T/" -path "*$l.lproj/*.strings"); do plutil -convert json -o "strings/tcc-$l-$(basename "$f").json" "$f"; done; done

echo "== 头文件"
sdk=$(xcrun --show-sdk-path)
cp "$sdk/System/Library/Frameworks/ScreenCaptureKit.framework/Headers/"*.h headers/
for h in NSPasteboard NSPasteboardItem NSPasteControl NSApplication NSServicesMenuRequestor NSWorkspace NSRunningApplication NSAppleScript; do
  find "$sdk/System/Library/Frameworks" -name "$h*.h" -exec cp {} headers/ \; 2>/dev/null
done
cp "$sdk/System/Library/Frameworks/Foundation.framework/Headers/NSAppleEventDescriptor.h" "$sdk/System/Library/Frameworks/Foundation.framework/Headers/NSAppleScript.h" headers/
find "$sdk/System/Library/Frameworks/CoreServices.framework" -name 'AppleEvents.h' -exec cp {} headers/ \;
find "$sdk/System/Library/Frameworks/AppKit.framework" -name '*arm64e-apple-macos.swiftinterface' -exec sh -c 'grep -n -i pasteboard "$1" > headers/AppKit-pasteboard.swiftinterface.txt' _ {} \;
ls headers | wc -l

echo "== 脚本字典"
for a in /Applications/Safari.app /System/Cryptexes/App/System/Applications/Safari.app "/Applications/Google Chrome.app" "/Applications/Microsoft Edge.app" /Applications/Firefox.app "/System/Library/CoreServices/System Events.app"; do
  [ -d "$a" ] && { sdef "$a" > "sdef/$(basename "$a" .app).sdef" 2> "sdef/$(basename "$a" .app).err"; echo "$a $(defaults read "$a/Contents/Info" CFBundleIdentifier) $(wc -c < "sdef/$(basename "$a" .app).sdef")"; }
done

echo "== 截图工具"
man screencapture | col -bx > screencapture-man.txt; /usr/sbin/screencapture -h > screencapture-help.txt 2>&1
codesign -d --entitlements - --xml /usr/sbin/screencapture 2>/dev/null | plutil -convert xml1 -o screencapture-entitlements.plist - ; codesign -dv /usr/sbin/screencapture 2>&1 | head -5
strings -a /usr/sbin/screencapture > screencapture-strings.txt
for b in /usr/libexec/replayd /System/Library/CoreServices/screencaptureui.app/Contents/MacOS/screencaptureui /System/Library/CoreServices/pbs /usr/libexec/pboard; do
  [ -e "$b" ] && { strings -a "$b" > "strings/$(basename "$b").txt"; codesign -d --entitlements - --xml "$b" 2>/dev/null | plutil -convert xml1 -o "strings/$(basename "$b").entitlements.plist" -; echo "$b"; }
done
ls -R /System/Library/PrivateFrameworks | grep -i -E 'screencapture|replay|pasteboard' | sort -u > private-frameworks.txt
find /System/Library -iname '*ScreenCapture*' -maxdepth 4 2>/dev/null > screencapture-files.txt
defaults read com.apple.symbolichotkeys > hotkeys.txt 2>&1
defaults read "$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist" > replayd-approvals.txt 2>&1
/System/Library/CoreServices/pbs -dump_pboard > pbs-dump.txt 2>&1
ls -la
