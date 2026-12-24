#!/bin/bash
# 把 tool 装进一个有自己包名的小 App，好问权限。用法：bundle.sh <tool> <App 放哪里>
set -euo pipefail
app="$2/Class.app"; mkdir -p "$app/Contents/MacOS"; cp "$1" "$app/Contents/MacOS/Class"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Class</string>
  <key>CFBundleIdentifier</key><string>org.example.class</string>
  <key>CFBundleName</key><string>Class</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSMicrophoneUsageDescription</key><string>录下来，再转成字。</string>
  <key>NSAudioCaptureUsageDescription</key><string>录下电脑里放的声音。</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
