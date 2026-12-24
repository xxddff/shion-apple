#!/bin/bash
# 剪贴板：访达里复制文件，网页里复制图（单独的、在链接里的）。用法：again.sh <lib.tgz>
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage; serve
tar -C /Applications -xzf "$1"; app=/Applications/Lib.app
take() { local n=$1 what=$2; shift 2; rm -f "$OUT/$n.txt"; open -n "$app" --args --take "$what" --out "$OUT/$n" "$@"; }
who() { wait_for "$OUT/$1.txt" ' 完' "${2:-15}"; echo "—— $1"; grep -E "剪贴板里|拿到|没带成" "$OUT/$1.txt"; }
say "一、访达里按 ⌘C 复制两个文件"
mkdir -p "$W/两份"; printf '甲' > "$W/两份/田中 1.txt"; printf '乙' > "$W/两份/山田 2.txt"; open "$W/两份"; sleep 3; hand key 0 cmd; sleep 0.5; hand key 8 cmd; sleep 1; shot finder; take file clipboard; who file
say "二、复制以后扔掉再带"
rm -rf "$W/两份"; take gone clipboard; who gone
printf '<!doctype html><meta charset="utf-8"><title>图在链接里</title><body style="margin:0"><a href="https://example.org/x"><img src="pic.png" alt="山田的照片" style="width:100vw;height:100vh"></a>' > "$W/site/link.html"
for page in image link; do for b in Safari "Google Chrome"; do
  open -a "$b" http://127.0.0.1:8123/$page.html --args --no-first-run --no-default-browser-check --use-mock-keychain & sleep 8; osascript -e 'set the clipboard to "旧的"'
  read -r x y w h <<< "$(windows | awk -F' \\| ' -v n="$b" '$2==n && $1==0 {split($5,a,","); if (a[3]>400) {print a[1], a[2], a[3], a[4]; exit}}')"
  hand rclick $((x + w / 2)) $((y + h / 2)); sleep 1.5; n="$page-$(echo "$b" | tr -d ' ')"; shot "$n-menu"; osascript -e 'tell application "System Events" to keystroke "copy im"'; sleep 0.5; [ "$b" = Safari ] && hand key 125; hand key 36; sleep 2
  take "$n" clipboard; who "$n"
done; done
exit 0
