#!/bin/bash
# 编出真的 App，用几份样例各截几张。用法：run.sh <组名>
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "$here/.."; mkdir -p "$OUT"
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen
xcodegen generate --quiet
build() {
xcodebuild -quiet -project ShionApple.xcodeproj -scheme ShionMac -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$RUNNER_TEMP/derived" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$RUNNER_TEMP/build.log" 2>&1 || { grep 'error:' "$RUNNER_TEMP/build.log" | head; exit 1; }
app=$(ls -d "$RUNNER_TEMP"/derived/Build/Products/Release/*.app | head -1); codesign --force --deep --sign - "$app" 2> /dev/null
}
[ "$1" = quick ] && python3 shots/variant.py "$2"
build
python3 shots/samples.py "$RUNNER_TEMP/samples"; bash shots/stage.sh
name=$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")
size() { echo "osascript -e 'tell application \"System Events\" to tell process \"$name\" to set {position of window 1, size of window 1} to {{40, 40}, {$1, $2}}'; sleep 1"; }
shot() {   # shot <图名> <样例或 -> <light|dark> <语言> [应用参数…]，截图前要做的事放在 DO 里
  local out=$1 sample=$2 look=$3 language=$4; shift 4; local extra=("$@"); [ "$sample" = - ] || extra+=(--shion-sample "$RUNNER_TEMP/samples/$sample.jsonl")
  BEFORE="${DO:-true}; osascript -l JavaScript shots/tree.js $name > '$OUT/$out-tree.txt' 2>&1 || true" bash shots/shoot.sh "$app" "$OUT/$out" "$look" --shion-lang "$language" ${extra[@]+"${extra[@]}"} || echo "$out 没截成"
}
case $1 in
  zh) DO=$(size 1080 900); shot table-light table light zh-Hans; shot edge-light edge light zh-Hans; for look in light dark; do shot "states-$look" states $look zh-Hans; done; shot running-light running light zh-Hans
      DO=; shot rich-default rich light zh-Hans; shot empty-sample - light zh-Hans ;;
  more) shot ja ja light ja; shot en en light en
      DO=$(size 780 540); for language in zh-Hans ja en; do shot "small-$language" running light $language; done
      DO=$(size 1400 900); shot long-open long light zh-Hans
      DO='osascript -l JavaScript shots/scroll.js 800 400 3 6; sleep 1'; shot long-up long light zh-Hans
      DO="osascript -e 'tell application \"System Events\" to keystroke space using option down'; sleep 1.5"; shot quick-light rich light zh-Hans ;;
  look) DO=$(size 1080 900); for look in light dark; do shot "search-$look" search $look zh-Hans; done; shot search-ja search light ja; shot search-en search light en; shot search-stopped search-stopped light zh-Hans
      shot table-light table light zh-Hans; shot edge-light edge light zh-Hans; shot states-light states light zh-Hans; shot running-light running light zh-Hans
      DO=$(size 780 540); shot search-small search light ja; shot running-small running light zh-Hans
      DO=; shot rich-default rich light zh-Hans; shot empty-default - light zh-Hans ;;
  wide) DO=$(size 1080 930); shot wide-light wide light zh-Hans; shot hats-light hats light zh-Hans
      DO=$(size 803 731); shot wide-small wide light zh-Hans ;;
  hats) DO=$(size 1080 930); shot hats-light hats light zh-Hans; shot more-light more light zh-Hans; shot steps-light steps light zh-Hans
      DO=$(size 803 731); shot hats-small hats light zh-Hans; shot more-small more light zh-Hans
      pkill vdisplay; sleep 4; DO=$(size 1000 720); shot more-1x more light zh-Hans ;;
  prose) DO=$(size 1080 930); for look in light dark; do shot "steps-$look" steps $look zh-Hans; shot "tables-$look" tables $look zh-Hans; done; shot half-light half light zh-Hans; shot table-light table light zh-Hans; shot tables-ja tables light ja
      DO=$(size 780 700); shot steps-small steps light zh-Hans; shot tables-small tables light zh-Hans
      DO="$(size 1080 930); swift shots/ax.swift press \$(pgrep -x $name) shion.talk.copy.a1; sleep 1; osascript -e 'clipboard info' > '$OUT/copied.txt'; pbpaste | head -c 300 >> '$OUT/copied.txt'"; shot steps-copied steps light zh-Hans ;;
  quick) bash shots/quick.sh "$2" "$app" "$name" 2>&1 | tee "$OUT/quick-$2.txt" ;;
  polish) bash shots/polish.sh "$app" "$name" 2>&1 | tee "$OUT/polish.txt" ;;
  verify) bash shots/verify.sh "$app" "$name" 2>&1 | tee "$OUT/verify.txt" ;;
esac
