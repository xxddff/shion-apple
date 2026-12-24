#!/bin/bash
# 真应用的侧栏是空的，找是哪一句引起的：每次只改一处，编一遍，浅色深色各截一张。第一个和最后一个都是原样。
# 在应用的检出目录里跑，改动都不推。用法：sidebar.sh <这个分支的检出目录> <写法…> [-- 应用参数…]
set -euo pipefail
shots=$1; shift
variants=(); while [ $# -gt 0 ] && [ "$1" != -- ]; do variants+=("$1"); shift; done; [ $# -eq 0 ] || shift
view=Sources/ShionUI/ShionRootWorkspaceView.swift
git log -1 --format='应用在 %h：%s'
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen
xcodegen generate --quiet
bash "$shots/scripts/stage.sh"
for variant in "${variants[@]}"; do
  name=${variant%-again}
  git checkout -q -- "$view"; python3 "$shots/scripts/variant.py" "$name"
  git diff -- "$view" > "$OUT/$variant.diff"
  # 没编过就跳过，别拿上一个写法编出来的应用充数。
  if ! xcodebuild -quiet -project ShionApple.xcodeproj -scheme ShionMac -configuration Release -destination 'generic/platform=macOS' \
      -derivedDataPath "$RUNNER_TEMP/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
      build > "$RUNNER_TEMP/build.log" 2>&1; then
    echo "${variant} 没编过"; grep 'error:' "$RUNNER_TEMP/build.log" | head -5; continue
  fi
  app=$(ls -d "$RUNNER_TEMP"/derived/Build/Products/Release/*.app | head -1)
  hash=$(shasum -a 256 "$app/Contents/MacOS/"* | cut -c1-10 | tr '\n' ' ')
  codesign --force --deep --sign - "$app" 2> /dev/null
  BEFORE="osascript -l JavaScript '$shots/scripts/tree.js' \$binary > '$OUT/$variant-tree.txt' 2>&1 || true" \
    bash "$shots/scripts/shoot.sh" "$app" "$OUT/$variant-light" light --shion-lang zh-Hans "$@"
  bash "$shots/scripts/shoot.sh" "$app" "$OUT/$variant-dark" dark --shion-lang zh-Hans "$@"
  sips -c 1350 360 --cropOffset 110 60 "$OUT/$variant-light-window.png" --out "$RUNNER_TEMP/crop.png" > /dev/null
  echo "== ${variant}：程序 ${hash}，侧栏那一块存成图 $(stat -f %z "$RUNNER_TEMP/crop.png") 字节，辅助功能看到 $(grep -c . "$OUT/$variant-tree.txt" || true) 个元素"
done
git checkout -q -- "$view"
