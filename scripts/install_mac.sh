#!/bin/bash
# 装上下载好的 ShionReborn：退掉旧版、换上新版、打开，一条命令做完。
#   bash install_mac.sh [下载的 zip]      不写就用“下载”里最新的那份
# 这台 Mac 上有 Apple 开发者证书的，用它在本机重签一遍：以后换版，系统应该就不再问钥匙串密码。证书不离开这台 Mac。
set -euo pipefail

# 整段包起来：从网上接着跑的时候，没下完的不会跑一半
main() {
  exec < /dev/null
  name=ShionReborn app=/Applications/ShionReborn.app
  say() { printf '%s\n' "$*"; }
  stop() { say "没装成：$*" >&2; exit 1; }
  [ "$(uname)" = Darwin ] || stop "只能在 Mac 上用。"

  from="${1:-}"
  if [ -z "$from" ]; then
    # Safari 会自己解开外面那层，留下一个文件夹；别的浏览器留着 zip
    from="$(ls -td "$HOME"/Downloads/${name}-macOS*.zip "$HOME"/Downloads/${name}-macOS-Release*/${name}-macOS.zip 2>/dev/null | head -1 || true)"
    [ -n "$from" ] || stop "“下载”里没有找到 ${name}-macOS-Release.zip。先从发给你的链接下载，再跑一次。"
  fi
  [ -f "$from" ] || stop "没有这个文件：$from"
  say "用这一份：$from"

  work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
  ditto -x -k "$from" "$work/out" || stop "解不开，可能没下载完整。"
  if [ ! -d "$work/out/${name}.app" ]; then
    inner="$(find "$work/out" -name "${name}-macOS.zip" | head -1)"
    [ -n "$inner" ] || stop "里面没有 ${name}.app。"
    sums="$(dirname "$inner")/SHA256SUMS.txt"
    if [ -f "$sums" ]; then (cd "$(dirname "$inner")" && grep "${name}-macOS.zip" SHA256SUMS.txt | shasum -a 256 -c - >/dev/null) || stop "校验对不上，重新下载一次。"; fi
    ditto -x -k "$inner" "$work/app"
  else
    mv "$work/out" "$work/app"
  fi
  new="$work/app/${name}.app"
  codesign --verify --deep --strict "$new" || stop "安装包坏了，重新下载一次。"
  xattr -cr "$new"

  # 有证书就重签。第一次用它，系统会问能不能用这把钥匙：填这台 Mac 的登录密码，点“始终允许”
  who=""
  for kind in "Developer ID Application" "Apple Development" "Mac Developer"; do
    who="$(security find-identity -v -p codesigning | sed -nE "s/^ *[0-9]+\\) ([0-9A-F]+) \"(${kind}: .*)\"\$/\\1 \\2/p" | head -1)"
    [ -z "$who" ] || break
  done
  if [ -n "$who" ]; then
    say "用你的证书在本机重签：${who#* }"
    codesign --force --deep --sign "${who%% *}" "$new" 2>/dev/null || stop "签名没签成。系统问能不能用钥匙时要点“始终允许”，再跑一次。"
    codesign --verify --deep --strict "$new"
  fi

  if pgrep -x "$name" >/dev/null; then
    say "退掉正在用的那一份……"
    osascript -e 'tell application id "org.shion.reborn.mac" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 40); do pgrep -x "$name" >/dev/null || break; sleep 0.25; done
    if pgrep -x "$name" >/dev/null; then stop "旧的那一份没退掉。点它的窗口，按 ⌘Q，再跑一次。"; fi
  fi

  # 先放在旁边再换过去，中途断了旧的还在
  rm -rf "${app}.new"
  ditto "$new" "${app}.new" || stop "写不进“应用程序”。"
  rm -rf "$app" && mv "${app}.new" "$app"
  say "装好了：第 $(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist") 版，$(plutil -extract ShionBuildRevision raw -o - "$app/Contents/Info.plist" | cut -c1-7)"
  if [ -n "$who" ]; then say "配过对的话，这次还会问一次钥匙串密码，点“始终允许”。以后换版应该就不问了。"
  else say "这台 Mac 上没有 Apple 开发者证书。配过对的话，每次换版系统都会问一次钥匙串密码，点“始终允许”就行。"; fi
  open "$app"
}
main "$@"
