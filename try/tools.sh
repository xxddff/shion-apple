# 几个题目共用的：做小应用、打开它、看系统问了什么、收日志。先设 OUT，再 source 进来。
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); W=${RUNNER_TEMP:?}/folder; mkdir -p "$W/apps" "$W/state" "$OUT"
say() { echo; echo "######## $(date +%T) $*"; }

build() {
  swift build --package-path "$here/probe" -c release 2>&1 | grep -E 'error|warning: (var|unused)|Build' | tail -15
  binary=$(swift build --package-path "$here/probe" -c release --show-bin-path)/FolderProbe; [ -x "$binary" ] || exit 1
}
# 每个题目一个包名，免得前一题给过的权限算到后一题
make_app() {
  local app="$W/apps/Probe-$1.app"; [ -d "$app" ] && { echo "$app"; return; }
  mkdir -p "$app/Contents/MacOS"; cp "$binary" "$app/Contents/MacOS/Probe-$1"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Probe-$1</string>
  <key>CFBundleIdentifier</key><string>org.example.folder.$1</string>
  <key>CFBundleName</key><string>Probe-$1</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSDocumentsFolderUsageDescription</key><string>PROBE-DOCUMENTS</string>
  <key>NSDesktopFolderUsageDescription</key><string>PROBE-DESKTOP</string>
  <key>NSDownloadsFolderUsageDescription</key><string>PROBE-DOWNLOADS</string>
  <key>NSRemovableVolumesUsageDescription</key><string>PROBE-REMOVABLE</string>
  <key>NSNetworkVolumesUsageDescription</key><string>PROBE-NETWORK</string>
</dict></plist>
PLIST
  codesign --force --sign - "$app" 2>/dev/null; echo "$app"
}
# launch <名字> [应用参数…]：换一份空日志再打开。同一个名字用同一份清单
launch() { local n=$1 app; shift; app=$(make_app "$n"); : > "$W/$n.log"; open -n "$app" --args --log "$W/$n.log" --state "$W/state/$n.json" "$@"; }
quit() { pkill -x "Probe-$1"; sleep 0.5; }
# prompts <allow|deny> <秒>：这几秒里系统弹了什么，按要求点一个
prompts() {
  local seen answered= i; for i in $(seq "$2"); do
    seen=$(osascript -l JavaScript "$here/prompt.js" look 2>&1)
    if [ -n "$seen" ] && [ "$seen" != "$answered" ]; then echo "  [第 $i 秒] 系统问：$seen"; screencapture -x "$OUT/ask-$(date +%s).png"; osascript -l JavaScript "$here/prompt.js" "$1" 2>&1 | grep 点了 | sed 's/^/  /'; answered=$seen; fi
    sleep 1; done; [ -n "$answered" ] || echo "  $2 秒里系统什么都没问"
}
show() { if [ -s "$W/$1.log" ]; then sed 's/^/  日志 /' "$W/$1.log"; else echo "  没有日志"; fi; }
watch_tcc() { /usr/bin/log stream --style compact --info --debug --predicate 'subsystem == "com.apple.TCC" OR (process == "kernel" AND eventMessage CONTAINS "Probe-")' > "$W/tcc.log" 2>&1 & sleep 2; }
# 权限日志里，这个包名被问过哪几项、结果怎样
tcc() { sleep 1; echo "  权限日志：$(grep "org.example.folder.$1\b" "$W/tcc.log" | grep -oE 'kTCCService[A-Za-z]+|AUTHREQ_PROMPTING|authValue=[0-9]+' | sort | uniq -c | tr '\n' ';')"; grep -E "Probe-$1\b.*deny" "$W/tcc.log" | cut -c1-200 | tail -2; }
