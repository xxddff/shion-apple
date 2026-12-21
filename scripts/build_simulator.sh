#!/usr/bin/env bash
# Build the app alone, or build XCTest products once for the requested devices.
set -euo pipefail

mode="${1:?app, local or shared}"
case "$mode" in
  app) action=build ;;
  local|shared) action=build-for-testing ;;
  *) exit 2 ;;
esac
derived="$RUNNER_TEMP/shion-ios-derived"
products="$derived/Build/Products"
app="$products/Debug-iphonesimulator/ShionIOS.app"
xcodebuild -project ShionApple.xcodeproj -scheme ShionIOS \
  -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- "$action"

test -x "$app/ShionIOS"
test -s "$app/Assets.car"
plutil -p "$app/Info.plist" | grep CFBundleIcon
test -d "$app/PlugIns/ShionShareExtension.appex"
test -d "$app/PlugIns/ShionNotificationExtension.appex"
plutil -extract UIDeviceFamily json -o - "$app/Info.plist" | python3 -c 'import json,sys; assert {1,2} <= set(json.load(sys.stdin))'
codesign --verify --deep --strict --verbose=2 "$app"

if [[ "${EXPORT_APP:-false}" == true ]]; then
  out="$RUNNER_TEMP/shion-sim-app"
  mkdir -p "$out"
  ditto -c -k --norsrc --keepParent "$app" "$out/ShionIOS-Simulator.zip"
  (cd "$out" && shasum -a 256 ShionIOS-Simulator.zip > SHA256SUMS.txt)
fi
if [[ "$mode" == shared ]]; then
  # The .xctestrun uses __TESTROOT__ relative paths. Keep permissions and framework links.
  runs=("$products"/*.xctestrun)
  [[ ${#runs[@]} == 1 && -s "${runs[0]}" ]]
  ditto -c -k --norsrc "$products" "$RUNNER_TEMP/simulator-tests.zip"
fi
