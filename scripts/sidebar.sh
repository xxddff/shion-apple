#!/bin/bash
# 真应用的侧栏是空的，找是哪一句引起的：每次只改一处，编一遍，截图，再问分栏有多高（和窗口一样高才对）。改动都不推。
# 在应用的检出目录里跑。用法：sidebar.sh <这个分支的检出目录> <写法…> [-- 应用参数…]
# 环境变量 MORE=1：每种写法再试英文、日文、最小的窗口，和 $SAMPLES 里的每个样例文件。
set -euo pipefail
shots=$1; shift
variants=(); while [ $# -gt 0 ] && [ "$1" != -- ]; do variants+=("$1"); shift; done; [ $# -eq 0 ] || shift

shot() {                                                                         # shot <前缀> <light|dark> <语言> [应用参数…]
  local name=$1 look=$2 language=$3; shift 3
  BEFORE="${FIRST:-true}; osascript -l JavaScript '$shots/scripts/tree.js' \$binary > '$OUT/$name-tree.txt' 2>&1 || true" \
    bash "$shots/scripts/shoot.sh" "$app" "$OUT/$name" "$look" --shion-lang "$language" "$@"
  echo "== ${name}：分栏 $(grep -m1 AXSplitGroup "$OUT/$name-tree.txt" | cut -d'|' -f2,3)，第一行 $(grep -m1 AXCell "$OUT/$name-tree.txt" | cut -d'|' -f2,3)"
}

git log -1 --format='应用在 %h：%s'
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen
xcodegen generate --quiet
bash "$shots/scripts/stage.sh"
for variant in "${variants[@]}"; do
  git checkout -q -- Sources Apps; python3 "$shots/scripts/variant.py" "${variant%-again}"
  git diff -- Sources Apps > "$OUT/$variant.diff"
  # 没编过就跳过，别拿上一个写法编出来的应用充数。
  if ! xcodebuild -quiet -project ShionApple.xcodeproj -scheme ShionMac -configuration Release -destination 'generic/platform=macOS' \
      -derivedDataPath "$RUNNER_TEMP/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
      build > "$RUNNER_TEMP/build.log" 2>&1; then
    echo "${variant} 没编过"; grep 'error:' "$RUNNER_TEMP/build.log" | head -5; continue
  fi
  app=$(ls -d "$RUNNER_TEMP"/derived/Build/Products/Release/*.app | head -1)
  echo "---- ${variant}，程序 $(shasum -a 256 "$app/Contents/MacOS/"* | cut -c1-10 | tr '\n' ' ')"
  codesign --force --deep --sign - "$app" 2> /dev/null
  for look in light dark; do shot "$variant-$look" $look zh-Hans "$@"; done
  [ -n "${MORE:-}" ] || continue
  for language in en ja; do shot "$variant-$language" light $language "$@"; done
  FIRST='osascript -e "tell application \"System Events\" to tell process \"$binary\" to set size of window 1 to {780, 540}"; sleep 1'
  for language in zh-Hans en ja; do shot "$variant-small-$language" light $language "$@"; done
  FIRST=
  for sample in ${SAMPLES:-}; do shot "$variant-$(basename "$sample" .jsonl)" light zh-Hans --shion-sample "$PWD/$sample"; done
done
git checkout -q -- Sources Apps
