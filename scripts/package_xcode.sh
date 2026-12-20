#!/usr/bin/env bash
# Package only committed public source and the shared project/schemes.
set -euo pipefail
stage="$RUNNER_TEMP/shion-source"
output="$RUNNER_TEMP/shion-xcode"
mkdir -p "$stage/ShionApple" "$output"
git archive HEAD | tar -xf - -C "$stage/ShionApple"
project="ShionApple.xcodeproj"
ditto "$project" "$stage/ShionApple/$project"
find "$stage/ShionApple/$project" -type d -name xcuserdata -prune -exec rm -rf {} +
find "$stage/ShionApple/$project" -type f -name '*.xcuserstate' -delete
test -f "$stage/ShionApple/$project/project.pbxproj"
test -f "$stage/ShionApple/$project/xcshareddata/xcschemes/ShionMac.xcscheme"
test -f "$stage/ShionApple/$project/xcshareddata/xcschemes/ShionIOS.xcscheme"
if grep -F "$GITHUB_WORKSPACE/" "$stage/ShionApple/$project/project.pbxproj"; then
  echo "Non-portable path in generated Xcode project" >&2
  exit 1
fi
git rev-parse HEAD > "$stage/ShionApple/BUILD_COMMIT.txt"
ditto -c -k --norsrc --keepParent "$stage/ShionApple" "$output/ShionApple-Xcode.zip"
unzip -tq "$output/ShionApple-Xcode.zip"
cd "$output"
shasum -a 256 ShionApple-Xcode.zip > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
