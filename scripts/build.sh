#!/bin/bash
# 编出试验用的应用，装进 $APP。
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --build-tests
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build --show-bin-path)/RealWindow" "$APP/Contents/MacOS/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>RealWindow</string>
  <key>CFBundleIdentifier</key><string>org.example.RealWindow</string>
  <key>CFBundleName</key><string>RealWindow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
