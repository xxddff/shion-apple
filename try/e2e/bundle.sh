#!/bin/bash
# 编出 RecordTry.app 和 Player，放进 $OUT。
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p "$OUT/RecordTry.app/Contents/MacOS"
swift build -c release 2>&1 | grep -E 'error|Build|Compiling' | tail -40
bin=$(swift build -c release --show-bin-path); cp "$bin/RecordTry" "$OUT/RecordTry.app/Contents/MacOS/"; cp "$bin/Player" "$OUT/"
cat > "$OUT/RecordTry.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>RecordTry</string>
  <key>CFBundleIdentifier</key><string>org.example.RecordTry</string>
  <key>CFBundleName</key><string>RecordTry</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string><string>ja</string></array>
</dict></plist>
PLIST
# 说明文字用正式 App 的那几句
real=../../Apps/ShionMac; mkdir -p "$OUT/RecordTry.app/Contents/Resources"; cp -R $real/*.lproj "$OUT/RecordTry.app/Contents/Resources/"
for key in NSAudioCaptureUsageDescription NSMicrophoneUsageDescription; do plutil -insert $key -string "$(plutil -extract $key raw $real/Info.plist)" "$OUT/RecordTry.app/Contents/Info.plist"; done
codesign --force --sign - "$OUT/RecordTry.app"
