# 各个题目共用的：布景、截图、看窗口、点系统弹窗、记权限日志。先设 OUT，再 source 进来。
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
W=${RUNNER_TEMP:-/tmp}/trial; mkdir -p "$W" "$OUT"
[ -d /Applications/Xcode_27.2.app ] && export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
say() { echo "$(date +%T) $*" | tee -a "$OUT/steps.txt"; }

stage() {
  pgrep -xq vdisplay && return          # 同一个作业里前一个题目已经布置过
  sw_vers -productVersion
  clang -fobjc-arc -framework AppKit "$here/vdisplay.m" -o "$W/vdisplay" && clang -fobjc-arc -framework ApplicationServices -framework Foundation "$here/hand.m" -o "$W/hand"
  nohup "$W/vdisplay" 1512 982 > "$W/vdisplay.log" 2>&1 &
  for _ in $(seq 40); do grep -q 好了 "$W/vdisplay.log" && break; sleep 0.25; done; cat "$W/vdisplay.log"
  # 镜像里的这几个带着“从网上下载”的标记，第一次打开会弹确认，open 就一直等着
  for a in "Google Chrome" "Microsoft Edge" Firefox; do sudo xattr -dr com.apple.quarantine "/Applications/$a.app" 2>/dev/null; done
  defaults write com.apple.dock autohide -bool true; killall Dock; sleep 1
  nohup log stream --style compact --debug --info --predicate 'subsystem == "com.apple.TCC" OR process == "replayd" OR process == "UserNotificationCenter"' > "$W/tcc-all.log" 2>&1 &
  sleep 2
}
hand() { "$W/hand" "$@"; }
windows() { osascript -l JavaScript "$here/windows.js"; }
shot() { screencapture -x "$OUT/$1.png" 2>/dev/null; sips -Z 1512 "$OUT/$1.png" >/dev/null 2>&1; windows > "$OUT/$1.windows.txt"; }
# 把日志切成一段一段：mark 之后到 cutlog 之前的
mark() { sleep 1; wc -l < "$W/tcc-all.log" > "$W/mark"; }
cutlog() { sleep 1; tail -n +"$(($(cat "$W/mark") + 1))" "$W/tcc-all.log" > "$OUT/$1.log"; }
# 某个进程的窗口里有哪些字和按钮
words() { osascript -l JavaScript "$here/words.js" "$1" 2>&1; }
press() { osascript -e "tell application \"System Events\" to tell process \"$1\" to click button \"$2\" of window 1" 2>&1; }
# 只听这台机器的小网页
serve() {
  mkdir -p "$W/site"; cat > "$W/site/page.html" <<'HTML'
<!doctype html><html lang="zh"><meta charset="utf-8"><title>试验页：山田的来信</title><body style="font:20px/1.6 sans-serif"><h1>试验页</h1><p id="a">第一段，山田さんへ。</p><p id="b">第二段是要选中的。</p><script>document.write('<p>脚本写上去的一段。</p>')</script><p style="display:none">看不见的一段。</p></body></html>
HTML
  screencapture -x -R 0,0,300,200 "$W/site/pic.png"; printf '<!doctype html><meta charset="utf-8"><title>只有一张图</title><body style="margin:0"><img src="pic.png" style="width:100vw;height:100vh">' > "$W/site/image.html"
  (cd "$W/site" && nohup python3 -m http.server 8123 --bind 127.0.0.1 > "$W/http.log" 2>&1 &)
  for _ in $(seq 60); do curl -s -o /dev/null http://127.0.0.1:8123/page.html && break; sleep 0.5; done; curl -sI http://127.0.0.1:8123/page.html | head -1
}
# 火狐第一次打开会盖一张欢迎页，另建一份不弹的配置
firefox_open() {
  mkdir -p "$W/fox"; printf 'user_pref("browser.aboutwelcome.enabled", false);\nuser_pref("termsofuse.bypassNotification", true);\nuser_pref("browser.preonboarding.enabled", false);\nuser_pref("datareporting.policy.dataSubmissionPolicyBypassNotification", true);\nuser_pref("browser.translations.automaticallyPopup", false);\nuser_pref("browser.shell.checkDefaultBrowser", false);\n' > "$W/fox/user.js"
  open -a Firefox --args -no-remote -profile "$W/fox" http://127.0.0.1:8123/page.html &
}
# 编出小 App。用法：make_app <名字> [额外的 plist 片段]；包名是 org.example.capture.<名字>
make_app() {
  local name=$1 app=$W/$1.app; rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  [ -x "$W/probe" ] || swiftc -swift-version 5 -O "$here/probe.swift" -o "$W/probe" >&2 || return 1
  cp "$W/probe" "$app/Contents/MacOS/$name"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>$name</string><key>CFBundleIdentifier</key><string>org.example.capture.$name</string>
  <key>CFBundleName</key><string>$name</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string><key>NSPrincipalClass</key><string>NSApplication</string><key>NSHighResolutionCapable</key><true/>
  ${2:-}
</dict></plist>
PLIST
  codesign --force --sign - "$app" 2>/dev/null; echo "$app"
}
# 等某个文件里出现某个字，最多等几秒。用法：wait_for <文件> <字> <秒>
wait_for() { for _ in $(seq $(($3 * 4))); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.25; done; return 1; }
