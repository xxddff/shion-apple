#!/bin/bash
# 编出应用、小工具和测试，再把应用装进 .app。各编各的，一个不过不挡别的。
set -u
cd "$(dirname "$0")/.."
mkdir -p "$WORK"
swift build --product RealWindow; app=$?
swift build --product shot; tool=$?
swift build --build-tests; tests=$?
clang -fobjc-arc -framework AppKit scripts/vdisplay.m -o "$WORK/vdisplay"; display=$?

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
echo "应用 $app，小工具 $tool，测试 $tests，虚拟显示器 $display（0 是编过了）"
exit $((app + tool))
