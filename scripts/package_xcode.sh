#!/usr/bin/env bash
# Package only committed public source and the shared macOS project/scheme.
set -euo pipefail
stage="$RUNNER_TEMP/shion-source"
output="$RUNNER_TEMP/shion-xcode"
verify="$RUNNER_TEMP/shion-xcode-reopen"
rm -rf "$stage" "$output" "$verify"
mkdir -p "$stage/ShionApple" "$output"
git archive HEAD | tar -xf - -C "$stage/ShionApple"
test -f "$stage/ShionApple/Package.swift"
test -f "$stage/ShionApple/Core/Package.swift"
test -f "$stage/ShionApple/Prose/Package.swift"
project="ShionApple.xcodeproj"
ditto "$project" "$stage/ShionApple/$project"
find "$stage/ShionApple/$project" -type d -name xcuserdata -prune -exec rm -rf {} +
find "$stage/ShionApple/$project" -type f -name '*.xcuserstate' -delete
test -f "$stage/ShionApple/$project/project.pbxproj"
test -f "$stage/ShionApple/$project/xcshareddata/xcschemes/ShionMac.xcscheme"
if grep -F "$GITHUB_WORKSPACE/" "$stage/ShionApple/$project/project.pbxproj"; then
  echo "Non-portable path in generated Xcode project" >&2
  exit 1
fi
git rev-parse HEAD > "$stage/ShionApple/BUILD_COMMIT.txt"
ditto -c -k --norsrc --keepParent "$stage/ShionApple" "$output/ShionApple-Xcode.zip"
unzip -tq "$output/ShionApple-Xcode.zip"
ditto -x -k "$output/ShionApple-Xcode.zip" "$verify"
(
  cd "$verify/ShionApple"
  test -f Package.swift
  test -f Core/Package.swift
  test -f Prose/Package.swift
  test -f Apps/Shared/Shion.icon/Assets/Aster.png
  test -f "$project/xcshareddata/xcschemes/ShionMac.xcscheme"
  xcodebuild -list -project "$project" -json > "$RUNNER_TEMP/shion-schemes.json"
  python3 - "$RUNNER_TEMP/shion-schemes.json" <<'PY_SCHEMES'
import json, sys
project = json.load(open(sys.argv[1]))["project"]
assert "ShionMac" in project["schemes"], project["schemes"]
assert "ShionMac" in project["targets"], project["targets"]
print("Restored portable Xcode project", project["targets"])
PY_SCHEMES
)
cd "$output"
shasum -a 256 ShionApple-Xcode.zip > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
