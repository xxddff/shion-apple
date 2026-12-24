#!/bin/bash
# 拿真应用原样试一遍。在应用的检出目录里跑，改动只留在这台机器上。用法：real-app.sh <这个分支的检出目录>
set -euo pipefail
shots=$1
git log -1 --format='应用在 %h：%s'
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen
xcodegen generate --quiet
xcodebuild -quiet -project ShionApple.xcodeproj -scheme ShionMac -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$RUNNER_TEMP/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
app=$(ls -d "$RUNNER_TEMP"/derived/Build/Products/Release/*.app | head -1)
codesign --force --deep --sign - "$app"

bash "$shots/scripts/stage.sh"
bash "$shots/scripts/shoot.sh" "$app" "$OUT/real-light-1" light --shion-lang zh-Hans
bash "$shots/scripts/shoot.sh" "$app" "$OUT/real-dark-1" dark --shion-lang zh-Hans
bash "$shots/scripts/shoot.sh" "$app" "$OUT/real-light-2" light --shion-lang zh-Hans
export BEFORE='osascript -e "tell application \"System Events\" to keystroke space using option down"'
bash "$shots/scripts/shoot.sh" "$app" "$OUT/real-light-quickask" light --shion-lang zh-Hans
bash "$shots/scripts/shoot.sh" "$app" "$OUT/real-dark-quickask" dark --shion-lang zh-Hans

# 仓库自己的窗口测试，只换取图那两行，别的一个字不动。
cp "$shots/Sources/WindowShot/Picture.swift" Tests/ShionUITests/
python3 - <<'PY'
from pathlib import Path
path = Path("Tests/ShionUITests/NativeWindowTests.swift")
old = """        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
"""
text = path.read_text()
assert text.count(old) == 1
path.write_text(text.replace(old, "        let bitmap = NSBitmapImageRep(cgImage: try await picture(of: window))\n"))
PY
git diff -- Tests
SHION_RENDER_SNAPSHOTS_DIR=$OUT swift test --filter NativeWindowTests 2>&1 | grep -vE '^\[[0-9]+ */|^\s*$' | tail -25
