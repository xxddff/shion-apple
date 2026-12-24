#!/bin/bash
# 编两份真的 App 和几个小工具，放进 built/：plain 是原样，fixed 只多一处小改动。用法：build.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "$here/.."; mkdir -p built/tools
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen
xcodegen generate --quiet
build() {
  xcodebuild -quiet -project ShionApple.xcodeproj -scheme ShionMac -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$RUNNER_TEMP/derived" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$RUNNER_TEMP/build.log" 2>&1 || { grep 'error:' "$RUNNER_TEMP/build.log" | head; exit 1; }
  codesign --force --deep --sign - "$RUNNER_TEMP/derived/Build/Products/Release/ShionReborn.app" 2> /dev/null
  tar -C "$RUNNER_TEMP/derived/Build/Products/Release" -czf "built/$1.tgz" ShionReborn.app; echo "$1 编好了 $(date +%T)"
}
kinds=${1:-plain fixed}; echo "开始 $(date +%T)"; python3 shots/nokeys.py
case " $kinds " in *" plain "*) build plain;; esac
case " $kinds " in *" fixed "*) git apply shots/fixed.patch || exit 1; xcodegen generate --quiet; build fixed;; esac
git checkout -q -- Sources Apps; git clean -fdq Apps Sources
clang -fobjc-arc -framework ApplicationServices -framework Foundation shots/hand.m -o built/tools/hand
for t in ax board typing; do swiftc -swift-version 5 -O "shots/$t.swift" -o "built/tools/$t" || exit 1; done
ls -la built built/tools
