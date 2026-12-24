#!/bin/bash
# 编译、跑单元测试，再把用正式接口的小 App 装好，打成包给别的机器用。用法：build.sh <放哪里>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); out=$1; mkdir -p "$out"; cd "$here/.."
[ -d /Applications/Xcode_27.2.app ] && export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
swift test --filter ShionMacSystemTests 2>&1 | tee "$out/tests.txt"
swift build -c release --package-path trial/lib 2>&1 | grep -E 'error|warning|Compiling|Build' | tail -20
app=$out/Lib.app; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --package-path trial/lib --show-bin-path)/Lib" "$app/Contents/MacOS/Lib"
# 用的就是正式 App 的 Info.plist 和三种语言的说明，只换名字
sed -e 's/$(PRODUCT_NAME)/Lib/; s/$(EXECUTABLE_NAME)/Lib/; s/$(PRODUCT_BUNDLE_IDENTIFIER)/org.example.capture.lib/; s/$(MARKETING_VERSION)/1.0/; s/$(CURRENT_PROJECT_VERSION)/1/; s/$(MACOSX_DEPLOYMENT_TARGET)/26.0/; s/$(DEVELOPMENT_LANGUAGE)/en/; s/<string>Shion Reborn</<string>Lib</' Apps/ShionMac/Info.plist > "$app/Contents/Info.plist"
cp -R Apps/ShionMac/*.lproj "$app/Contents/Resources/"; plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"; tar -C "$out" -czf "$out/lib.tgz" Lib.app; rm -rf "$app"; ls -la "$out"
