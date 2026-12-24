#!/bin/bash
# 把 probe.swift 编成有自己包名的小应用。用法：app.sh <放哪里>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); app=$1/Probe.app
mkdir -p "$app/Contents/MacOS"
swiftc -target arm64-apple-macosx26.0 -swift-version 5 -O "$here/probe.swift" -o "$app/Contents/MacOS/Probe"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Probe</string>
  <key>CFBundleIdentifier</key><string>org.example.RecordProbe</string>
  <key>CFBundleName</key><string>Probe</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAudioCaptureUsageDescription</key><string>PROBE-SYSTEM-AUDIO</string>
  <key>NSMicrophoneUsageDescription</key><string>PROBE-MICROPHONE</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
