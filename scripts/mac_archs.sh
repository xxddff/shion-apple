#!/usr/bin/env bash
# Xcode compiles Shion for arm64, but a prebuilt framework may ship multi-arch helpers.
set -euo pipefail

app="${2:?expected prepare or verify followed by the path to ShionReborn.app}"
frameworks="$app/Contents/Frameworks"
test -x "$frameworks/Sparkle.framework/Sparkle"
case "$1" in
  prepare) root="$frameworks" ;; # Work only on embedded copies, before signing.
  verify)
    root="$app"
    exe="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")"
    test -n "$exe"
    test -x "$app/Contents/MacOS/$exe"
    ;;
  *) exit 2 ;;
esac

# Skip framework symlinks. Check nested apps, XPC services and dylibs, too.
find "$root" -type f -print0 | while IFS= read -r -d '' binary; do
  format="$(file -b "$binary")"
  [[ "$format" == Mach-O* ]] || continue
  archs="$(lipo -archs "$binary")"
  if [[ "$1" == prepare && "$archs" != arm64 && " $archs " == *" arm64 "* ]]; then
    echo "Keeping arm64 in ${binary#"$app"/} ($archs)"
    lipo "$binary" -thin arm64 -output "$binary.arm64"
    mv -f "$binary.arm64" "$binary"
    archs="$(lipo -archs "$binary")"
  fi
  if [[ "$archs" != arm64 ]]; then
    echo "Expected arm64 only in $binary, found $archs" >&2
    exit 1
  fi
  echo "Verified arm64 only in ${binary#"$app"/}"
done
