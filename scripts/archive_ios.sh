#!/bin/bash
# Optional public CI product. Signing identities and profiles are never supplied.
set -euo pipefail
test "${GITHUB_EVENT_NAME:-}" = workflow_dispatch
test "${GITHUB_REF_TYPE:-}" = branch
test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
archive="$RUNNER_TEMP/ShionIOS.xcarchive"
out="$RUNNER_TEMP/ios-device"
mkdir -p "$out"

xcodebuild -project ShionApple.xcodeproj -scheme ShionIOS -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  -derivedDataPath "$RUNNER_TEMP/shion-ios-device" \
  -onlyUsePackageVersionsFromResolvedFile \
  "CURRENT_PROJECT_VERSION=$GITHUB_RUN_NUMBER" \
  DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY= CODE_SIGN_ENTITLEMENTS= \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive

app="$archive/Products/Applications/ShionIOS.app"
for bundle in "$app" "$app/PlugIns/ShionShareExtension.appex" "$app/PlugIns/ShionNotificationExtension.appex"; do
  plist="$bundle/Info.plist"
  test "$(plutil -extract DTPlatformName raw -o - "$plist")" = iphoneos
  test "$(plutil -extract CFBundleVersion raw -o - "$plist")" = "$GITHUB_RUN_NUMBER"
  exe="$(plutil -extract CFBundleExecutable raw -o - "$plist")"
  lipo "$bundle/$exe" -verify_arch arm64
  plutil -insert ShionBuildRevision -string "$GITHUB_SHA" "$plist"
done

python3 - "$archive" <<'PY'
from pathlib import Path
import plistlib
import subprocess
import sys

archive = Path(sys.argv[1])
meta = plistlib.loads((archive / "Info.plist").read_bytes())["ApplicationProperties"]
if meta.get("Team") or meta.get("SigningIdentity") not in (None, "", "-"):
    sys.exit("Unexpected signing settings in device archive")
if meta["CFBundleIdentifier"] != "org.shion.ios":
    sys.exit("Unexpected device app")
for p in archive.rglob("*"):
    if p.suffix.lower() in {".mobileprovision", ".provisionprofile", ".p8", ".cer", ".p12",
                           ".key", ".pem", ".keychain-db"} or p.name == ".env":
        sys.exit("Private signing material is forbidden in a public archive")
    if p.is_symlink() and not p.resolve().is_relative_to(archive.resolve()):
        sys.exit("Archive contains an external link")
    if p.suffix in {".app", ".appex", ".framework", ".dylib"}:
        detail = subprocess.run(["codesign", "-dv", str(p)], capture_output=True).stderr
        if b"Authority=" in detail or any(line.startswith(b"TeamIdentifier=") and
                line != b"TeamIdentifier=not set" for line in detail.splitlines()):
            sys.exit("A signing identity is present in the public archive")
PY

ditto -c -k --norsrc --keepParent "$archive" "$out/ShionIOS.xcarchive.zip"
cd "$out"
unzip -tq ShionIOS.xcarchive.zip
shasum -a 256 ShionIOS.xcarchive.zip > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
