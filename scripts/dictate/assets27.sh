#!/bin/bash
# macOS 27 的 CI 机器上识别资源下不下来，查是谁拦的。用法：assets27.sh <probe>
set -uo pipefail
look() {
  sudo log show --last "$1" --info --debug --style compact --predicate 'process == "mobileassetd" OR subsystem CONTAINS[c] "UnifiedAsset" OR subsystem CONTAINS[c] "com.apple.speech" OR process == "probe"' 2>/dev/null \
    | grep -iE 'en[_-]US|assistant\.|error|fail|denied|disabled|disallow|not allowed|not installing|policy|declin|power|cellular|download|schedul' | grep -viE 'simulator' | cut -c1-420 | tail -"$2"
}
echo "== 原样"; LIMIT=60 "$1" assets dictation en_US; sleep 2; look 1m 70
echo "== 把系统的自动下载打开再试"
sudo softwareupdate --schedule on
for key in AutomaticDownload AutomaticCheckEnabled CriticalUpdateInstall ConfigDataInstall; do sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate $key -bool true; defaults write com.apple.SoftwareUpdate $key -int 1; done
sudo killall mobileassetd; sleep 3
LIMIT=150 "$1" assets dictation en_US; sleep 2; look 2m 60
echo "== 再要一次，换一种语言"; LIMIT=150 "$1" assets dictation zh_CN; look 1m 30
