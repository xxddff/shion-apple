#!/bin/bash
# 编真的 App 和几个小工具，放进 built/。用法：build.sh "plain old"，old 多套一份 shots/old.patch
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "$here/.."; mkdir -p built/tools
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen
build() {
  xcodegen generate --quiet
  xcodebuild -quiet -project ShionApple.xcodeproj -scheme ShionMac -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$RUNNER_TEMP/derived" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$RUNNER_TEMP/build.log" 2>&1 || { grep 'error:' "$RUNNER_TEMP/build.log" | head; exit 1; }
  codesign --force --deep --sign - --entitlements Apps/Entitlements/ShionMac.entitlements "$RUNNER_TEMP/derived/Build/Products/Release/ShionReborn.app" 2> /dev/null
  tar -C "$RUNNER_TEMP/derived/Build/Products/Release" -czf "built/$1.tgz" ShionReborn.app; echo "$1 编好了 $(date +%T)"
}
kinds=${1:-plain}; echo "开始 $(date +%T)"; for f in nokeys fakemic fakerec; do python3 shots/$f.py || exit 1; done
for k in $kinds; do                                      # 有 shots/<名字>.patch 的，套上再编，编完退回去
  [ -f "shots/$k.patch" ] && { git apply "shots/$k.patch" || exit 1; }
  build "$k"
  [ -f "shots/$k.patch" ] && git apply -R "shots/$k.patch"
done
git checkout -q -- Sources Apps; git clean -fdq Apps Sources
clang -fobjc-arc -framework ApplicationServices -framework Foundation shots/hand.m -o built/tools/hand
for t in ax board ime typing holdkey; do swiftc -swift-version 5 -O "shots/$t.swift" -o "built/tools/$t" || exit 1; done
