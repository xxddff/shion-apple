#!/bin/bash
# 把编好的 probe 和三种签法的小 App 打成一包。用法：pack.sh <编好的在哪> <放哪里> [从前那一版编好的在哪] [全部遮住的编好的在哪]
set -euo pipefail
bin=$1 out=$2; here=$(cd "$(dirname "$0")" && pwd); stage=$(mktemp -d)
mkdir -p "$out"; cp "$bin/probe" "$here"/{try.sh,storm.sh,storm.py,crash.py,short.tsv,sentences.tsv} "$stage/"
make() {                                                            # make <名字> <包名后缀> [codesign 的参数…]
  local app="$stage/$1.app" id=$2; shift 2
  mkdir -p "$app/Contents/MacOS"; cp "${hear:-$bin/Hear}" "$app/Contents/MacOS/Hear"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Hear</string>
  <key>CFBundleIdentifier</key><string>org.example.$id</string>
  <key>CFBundleName</key><string>$id</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSMicrophoneUsageDescription</key><string>把你说的话变成字，只在这台 Mac 上识别。</string>
</dict></plist>
PLIST
  codesign --force --sign - "$@" "$app"
}
make Hear hear                                                      # 平常的临时签名；Info.plist 里只写麦克风，没写语音识别
make Hard hard --options runtime                                    # 开了强化运行时，没给麦克风的 entitlement
make HardMic hardmic --options runtime --entitlements "$here/mic.entitlements"
[ -z "${3:-}" ] || hear="$3/Hear" make Old old                          # 主干上改之前那一版
[ -z "${4:-}" ] || hear="$4/Hear" make Mask mask                        # 和现在的一样，只是脏话全部遮住
tar -czf "$out/out.tgz" -C "$stage" .
