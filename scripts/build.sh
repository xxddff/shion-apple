#!/bin/bash
# 编出应用、小工具和测试，再把应用装进 .app。各编各的，一个不过不挡别的。
set -u
cd "$(dirname "$0")/.."
mkdir -p "$WORK"
swift build --product RealWindow; app=$?
swift build --product shot; tool=$?
swift build --build-tests; tests=$?

bin=$(swift build --show-bin-path)
cp "$bin/shot" "$WORK/shot"
mkdir -p "$WORK/RealWindow.app/Contents/MacOS"
cp "$bin/RealWindow" "$WORK/RealWindow.app/Contents/MacOS/"
cat > "$WORK/RealWindow.app/Contents/Info.plist" <<'PLIST'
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
codesign --force --sign - "$WORK/RealWindow.app"

# 仓库用 Swift 6 模式，看取图那两个函数在这个模式下过不过；再看去掉 @preconcurrency 行不行。
check() { xcrun swiftc -typecheck -swift-version 6 -target arm64-apple-macos26.0 "$1" && echo "$1 在 Swift 6 模式下通过"; }
check Sources/WindowShot/Picture.swift
sed 's/@preconcurrency //' Sources/WindowShot/Picture.swift > "$WORK/PictureBare.swift"; check "$WORK/PictureBare.swift"
echo "应用 ${app}，小工具 ${tool}，测试 ${tests}（0 是编过了）"
exit $((app + tool))
