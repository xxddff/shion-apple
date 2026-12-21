#!/usr/bin/env bash
# Launch the same app on an iPhone and iPad and exercise real navigation.
set -euo pipefail

temp="$RUNNER_TEMP"
ios="$temp/shion-ios-derived"
app="$ios/Build/Products/Debug-iphonesimulator/ShionIOS.app"
shots="$temp/shion-ui-screenshots"
evidence="$temp/mobile-verification"
mkdir -p "$shots" "$evidence"
if [[ "$CAPTURE_SCREENSHOTS" == true ]]; then
  xcrun --sdk macosx swiftc scripts/verify_frame.swift -o "$temp/verify_frame"
fi
test -x "$app/ShionIOS"
test -s "$app/Assets.car"
plutil -p "$app/Info.plist" | grep CFBundleIcon
test -d "$app/PlugIns/ShionShareExtension.appex"
test -d "$app/PlugIns/ShionNotificationExtension.appex"
plutil -extract UIDeviceFamily json -o - "$app/Info.plist" | python3 -c 'import json,sys; assert {1,2} <= set(json.load(sys.stdin))'
for appex in "$app"/PlugIns/*.appex; do
  codesign --force --sign - --timestamp=none "$appex"
done
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"

xcrun simctl list devices available -j | python3 -c '
import sys, json, re
devices = json.load(sys.stdin)["devices"]
for family in ("iPhone", "iPad"):
    eligible = []
    for runtime, entries in devices.items():
        match = re.search(r"\.iOS-(\d+)-(\d+)", runtime)
        if not match or int(match[1]) < 26:
            continue
        for item in entries:
            name = item["name"]
            if not name.startswith(family) or not item.get("isAvailable"):
                continue
            priority = 0 if name in ("iPhone 17 Pro","iPhone 16 Pro") or "11-inch" in name else 1
            eligible.append((-int(match[1]), -int(match[2]), priority, name, item["udid"]))
    if not eligible:
        sys.exit(f"No supported {family} simulator available")
    version, minor, _, name, udid = sorted(eligible)[0]
    print(f"{family}|{udid}|{name}|{-version}.{-minor}")
' > "$evidence/devices.txt"
cat "$evidence/devices.txt"
active=""
cleanup() {
  if [[ -n "$active" ]]; then xcrun simctl shutdown "$active" || true; fi
}
trap cleanup EXIT
while IFS='|' read -r family udid name runtime <&3; do
  echo "Testing $name on iOS $runtime"
  active="$udid"
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl ui "$udid" appearance dark || true
  xcrun simctl status_bar "$udid" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100 || true
  xcrun simctl install "$udid" "$app"
  if [[ "$CAPTURE_SCREENSHOTS" == true ]]; then
    for lang in en zh-Hans ja; do
      xcrun simctl terminate "$udid" org.shion.ios 2>/dev/null || true
      case "$lang" in
        en) locale=en_US; image=07-ios-simulator-live ;;
        zh-Hans) locale=zh_Hans_CN; image=14-ios-simulator-live-zh-Hans ;;
        ja) locale=ja_JP; image=21-ios-simulator-live-ja ;;
      esac
      if [[ "$family" == iPad ]]; then image="ipad-live-$lang"; fi
      SIMCTL_CHILD_SHION_DEMO_PREVIEW=1 SIMCTL_CHILD_SHION_LANG="$lang" \
        xcrun simctl launch "$udid" org.shion.ios --shion-demo-preview --shion-lang "$lang" -AppleLanguages "($lang)" -AppleLocale "$locale"
      frame="$temp/$image.png"
      for attempt in {1..20}; do
        sleep 2
        xcrun simctl io "$udid" screenshot --type=png "$frame"
        if "$temp/verify_frame" "$frame"; then
          # Let the first layout and text attachments settle.
          sleep 1
          xcrun simctl io "$udid" screenshot --type=png "$frame"
          if "$temp/verify_frame" "$frame"; then
            cp "$frame" "$shots/$image.png"
            break
          fi
        fi
      done
      test -s "$shots/$image.png"
    done
  fi
  xcrun simctl terminate "$udid" org.shion.ios 2>/dev/null || true
  # The device target remains unsigned for development. Sign the simulator
  # test runner locally; no Apple account, device profile or signing secret.
  xcodebuild -project ShionApple.xcodeproj -scheme ShionIOS \
    -configuration Debug -sdk iphonesimulator -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$ios" -resultBundlePath "$evidence/$family.xcresult" \
    -parallel-testing-enabled NO -only-testing:ShionIOSUITests \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
    test </dev/null | tee "$evidence/$family.log" | tail -n 55
  grep -q 'testDiscussionContextAndSettings.*passed' "$evidence/$family.log"
  grep -q 'testFreshInstallOpensSetupAndRejectsAnInsecureOrigin.*passed' "$evidence/$family.log"
  grep -q 'testEnteredServerShowsItsWebSocketPreviewWithoutALink.*passed' "$evidence/$family.log"
  grep -q 'testProviderModelAndThinkingSelection.*passed' "$evidence/$family.log"
  grep -q 'testSelectingAnOptionAndReadingStayInOneDiscussion.*passed' "$evidence/$family.log"
  xcrun simctl shutdown "$udid"
  active=""
done 3< "$evidence/devices.txt"
for family in iPhone iPad; do
  test -s "$evidence/$family.log"
  test -d "$evidence/$family.xcresult"
  grep -Fq '** TEST SUCCEEDED **' "$evidence/$family.log"
  xcrun xcresulttool get test-results summary --path "$evidence/$family.xcresult" > "$evidence/$family.json"
  python3 - "$evidence/$family.json" <<'PY_RESULT'
import json,sys
report=json.load(open(sys.argv[1]))
assert report["result"] == "Passed", report
assert report["passedTests"] >= 5 and report["failedTests"] == 0 and not report.get("skippedTests"), report
print("Verified", sys.argv[1], report["passedTests"], "test(s) passed.")
PY_RESULT
done
