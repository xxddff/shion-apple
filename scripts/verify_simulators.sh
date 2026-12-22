#!/usr/bin/env bash
# Run only the requested family, reusing the signed simulator test products.
set -euo pipefail

family="${1:?iPhone or iPad}"
[[ "$family" == iPhone || "$family" == iPad ]]
temp="$RUNNER_TEMP"
products="$temp/shion-ios-derived/Build/Products"
if [[ -f "$temp/simulator-tests.zip" ]]; then
  ditto -x -k "$temp/simulator-tests.zip" "$products"
fi
runs=("$products"/*.xctestrun)
[[ ${#runs[@]} == 1 && -s "${runs[0]}" ]]
app="$products/Debug-iphonesimulator/ShionIOS.app"
test -x "$app/ShionIOS"
evidence="$temp/mobile-verification"
shots="$evidence/screenshots"
# Starting CoreSimulator during setup or compilation slows both on hosted Mac runners.
python3 -B -m scripts.simulator select "$family"
IFS='|' read -r selected udid name runtime < "$evidence/devices.txt"
[[ "$selected" == "$family" && -n "$udid" ]]
echo "Testing $name on iOS $runtime"
trap 'xcrun simctl shutdown "$udid" || true' EXIT
xcrun simctl bootstatus "$udid" -b
xcrun simctl ui "$udid" appearance dark || true
if [[ "${CAPTURE_SCREENSHOTS:-false}" == true ]]; then
  mkdir -p "$shots"
  xcrun --sdk macosx swiftc scripts/verify_frame.swift -o "$temp/verify_frame"
  xcrun simctl status_bar "$udid" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100 || true
  xcrun simctl install "$udid" "$app"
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
    for _ in {1..20}; do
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
  xcrun simctl terminate "$udid" org.shion.ios 2>/dev/null || true
fi

target=ShionIOSUITests
if [[ -n "${UI_TEST:-}" ]]; then
  [[ "$UI_TEST" =~ ^test[[:alnum:]_]+$ ]]
  target="$target/ShionIOSUITests/$UI_TEST"
fi
result="$evidence/$family"
status=0
xcodebuild test-without-building -xctestrun "${runs[0]}" \
  -destination "platform=iOS Simulator,id=$udid" -resultBundlePath "$result.xcresult" \
  -parallel-testing-enabled NO "-only-testing:$target" \
  | tee "$result.log" | tail -n 55 || status=$?
if [[ "${CAPTURE_SCREENSHOTS:-false}" == true && -d "$result.xcresult" ]]; then
  # Include the exact tested interaction, even if a later assertion fails.
  xcrun xcresulttool export attachments --path "$result.xcresult" --output-path "$evidence/attachments"
fi
if ((status)); then
  grep -m 5 ' error: ' "$result.log" || true
  exit "$status"
fi
# Check the structured report in addition to the exit status.
xcrun xcresulttool get test-results summary --path "$result.xcresult" > "$result.json"
xcrun xcresulttool get test-results tests --path "$result.xcresult" > "$result-tests.json"
python3 -B -m scripts.simulator check "$family"
