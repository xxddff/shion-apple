#!/usr/bin/env bash
# Package only committed public source and the shared project/schemes.
set -euo pipefail
stage="$RUNNER_TEMP/shion-source"
output="$RUNNER_TEMP/shion-xcode"
mkdir -p "$stage/ShionApple" "$output"
git archive HEAD | tar -xf - -C "$stage/ShionApple"
if [[ -f Package.resolved ]]; then
  cp Package.resolved "$stage/ShionApple/Package.resolved"
fi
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
verify="$RUNNER_TEMP/shion-xcode-reopen"
ditto -x -k "$output/ShionApple-Xcode.zip" "$verify"
(
  cd "$verify/ShionApple"
  test -f Package.swift
  test -f Apps/Shared/Shion.icon/Assets/Aster.png
  test -f Sources/ShionKit/ShionStore.swift
  test -f Tests/AppleUITests/ShionIOSUITests.swift
  xcodebuild -list -project "$project" -json > "$RUNNER_TEMP/shion-schemes.json"
  python3 - "$RUNNER_TEMP/shion-schemes.json" <<'PY_SCHEMES'
import json,sys
project=json.load(open(sys.argv[1]))["project"]
assert {"ShionIOS","ShionMac"} <= set(project["schemes"])
assert {"ShionIOS", "ShionIOSUITests", "ShionShareExtension", "ShionNotificationExtension", "ShionMac"} <= set(project["targets"])
print("Restored portable Xcode project", project["targets"])
PY_SCHEMES
)
cd "$output"
shasum -a 256 ShionApple-Xcode.zip > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
