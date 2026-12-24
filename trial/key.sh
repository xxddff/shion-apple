#!/bin/bash
# 服务的默认快捷键能写成什么：⌃⇧⌘A、⌃⌥Space、⌥⇧Space。没带 ⌘ 的会不会把选中的文字打掉。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
try() { # try <名字> <写法> <按键码> <修饰…>
  local n=$1 k=$2 code=$3; shift 3
  local app; app=$(make_app "$n" "<key>NSServices</key><array><dict><key>NSMenuItem</key><dict><key>default</key><string>Key $n</string></dict><key>NSKeyEquivalent</key><dict><key>default</key><string>$k</string></dict><key>NSMessage</key><string>askShion</string><key>NSPortName</key><string>$n</string><key>NSSendTypes</key><array><string>public.utf8-plain-text</string></array><key>NSRequiredContext</key><dict/></dict></array>")
  cp -R "$app" /Applications/; /System/Library/CoreServices/pbs -update; sleep 3; rm -f "$TMPDIR/org.example.capture.$n.txt"
  printf '要选中的一段：田中さんへ。' > "$W/key-$n.txt"; open -a TextEdit "$W/key-$n.txt"; sleep 3; hand key 0 cmd; sleep 1
  osascript -l JavaScript -e "const sub=Application('System Events').processes.byName('TextEdit').menuBars[0].menuBarItems[1].menus[0].menuItems.byName('Services').menus[0]; const m=sub.menuItems.byName('Key $n'); [m.name(), m.attributes.byName('AXMenuItemCmdChar').value(), m.attributes.byName('AXMenuItemCmdModifiers').value(), m.attributes.byName('AXMenuItemCmdVirtualKey').value()].join(' | ')" 2>&1
  hand key "$code" "$@"; sleep 5; shot "key-$n"; echo "== $n [$k] $*：$(grep -c 服务来了 "$TMPDIR/org.example.capture.$n.txt" 2>/dev/null) 次；窗口里现在的字：$(osascript -e 'tell application "System Events" to tell process "TextEdit" to value of text area 1 of scroll area 1 of window 1' 2>&1)"
  pkill -f "$n.app"; pkill -x TextEdit; rm -rf "/Applications/$n.app"; sleep 1
}
try keya '$^@A' 0 ctrl shift cmd
try keyb '^~ ' 49 ctrl alt
try keyc '$~ ' 49 alt shift
exit 0
