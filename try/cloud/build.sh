#!/bin/bash
# 编出假云盘，装进 /Applications/Cloud.app
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); app=/Applications/Cloud.app; ext=$app/Contents/PlugIns/CloudExt.appex; target="-target arm64-apple-macosx26.0 -swift-version 5"
reader=/Applications/Reader.app; mkdir -p "$app/Contents/MacOS" "$ext/Contents/MacOS" "$reader/Contents/MacOS"
swiftc $target "$here/Host.swift" -o "$app/Contents/MacOS/Cloud"
swiftc $target -parse-as-library -application-extension -module-name CloudExt "$here/Ext.swift" -o "$ext/Contents/MacOS/CloudExt" -Xlinker -e -Xlinker _NSExtensionMain
plist() { cat <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>$1</dict></plist>
P
}
common() { echo "<key>CFBundleExecutable</key><string>$1</string><key>CFBundleIdentifier</key><string>$2</string><key>CFBundleName</key><string>$1</string><key>CFBundleDisplayName</key><string>$1</string><key>CFBundlePackageType</key><string>$3</string><key>CFBundleShortVersionString</key><string>1.0</string><key>CFBundleVersion</key><string>1</string><key>LSMinimumSystemVersion</key><string>26.0</string><key>CFBundleInfoDictionaryVersion</key><string>6.0</string>"; }
plist "$(common Cloud org.example.cloud APPL)<key>LSUIElement</key><true/>" > "$app/Contents/Info.plist"
plist "$(common CloudExt org.example.cloud.ext 'XPC!')<key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.fileprovider-nonui</string><key>NSExtensionPrincipalClass</key><string>CloudExtension</string><key>NSExtensionFileProviderSupportsEnumeration</key><true/><key>NSExtensionFileProviderDocumentGroup</key><string>group.org.example.cloud</string></dict>" > "$ext/Contents/Info.plist"
rights='<key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.application-groups</key><array><string>group.org.example.cloud</string></array><key>com.apple.security.temporary-exception.files.absolute-path.read-write</key><array><string>/private/tmp/cloud/</string></array>'
plist "$rights" > "${RUNNER_TEMP:?}/ext.entitlements"
codesign --force --sign - --entitlements "$RUNNER_TEMP/ext.entitlements" "$ext"; codesign --force --sign - "$app"
cp "$app/Contents/MacOS/Cloud" "$reader/Contents/MacOS/Reader"; plist "$(common Reader org.example.reader APPL)<key>LSUIElement</key><true/>" > "$reader/Contents/Info.plist"; codesign --force --sign - "$reader"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
pluginkit -a "$ext"; pluginkit -e use -i org.example.cloud.ext; sleep 1; pluginkit -m -v -i org.example.cloud.ext
