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
mkdir -p "$evidence"
xcrun simctl list devices available -j | python3 -c '
import sys, json, re
devices = json.load(sys.stdin)["devices"]
for family in sys.argv[1:]:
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
' "$family" > "$evidence/devices.txt"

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
xcodebuild test-without-building -xctestrun "${runs[0]}" \
  -destination "platform=iOS Simulator,id=$udid" -resultBundlePath "$result.xcresult" \
  -parallel-testing-enabled NO "-only-testing:$target" \
  | tee "$result.log" | tail -n 55
grep -Fq '** TEST SUCCEEDED **' "$result.log"
xcrun xcresulttool get test-results summary --path "$result.xcresult" > "$result.json"
python3 - "$result" "${UI_TEST:-}" <<'PY_RESULT'
import json, re, sys
from pathlib import Path
base, method = sys.argv[1:]
report = json.loads(Path(base + ".json").read_text())
log = Path(base + ".log").read_text()
methods = [method] if method else re.findall(r"\bfunc (test\w+)\(", Path("Tests/AppleUITests/ShionIOSUITests.swift").read_text())
assert methods and report["result"] == "Passed" and report["failedTests"] == 0 and not report.get("skippedTests"), report
assert report["passedTests"] == len(methods), report
for name in methods:
    assert re.search(r"\b" + re.escape(name) + r"\b.*passed", log), name
print("Verified", base + ".json", report["passedTests"], "test(s) passed.")
PY_RESULT
