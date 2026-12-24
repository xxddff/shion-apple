#!/bin/bash
# 把托管的 Mac 机器布置成用户平常的样子。一个作业里跑一次，后面的步骤都用得上。用法：stage.sh [壁纸]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wallpaper=${1:-/System/Library/CoreServices/DefaultBackground.jpg}           # 系统默认壁纸

# 镜像默认把这两项都打开了：前一项让玻璃和侧栏材质变成实色，后一项让玻璃边缘不再折射。
defaults write com.apple.universalaccess reduceTransparency -bool false
defaults write com.apple.universalaccess reduceMotion -bool false
defaults write -g AppleShowScrollBars -string WhenScrolling                  # 没接触控板时滚动条会一直露着
defaults write com.apple.dock autohide -bool true
killall Dock

# 自带的屏幕是 1024x768、1 倍，放不下 1080x735 的窗口。另造一块 2 倍的，设成主屏，留到作业结束。
clang -fobjc-arc -framework AppKit "$here/vdisplay.m" -o "$RUNNER_TEMP/vdisplay"
nohup "$RUNNER_TEMP/vdisplay" 1512 982 > "$RUNNER_TEMP/vdisplay.log" 2>&1 &
for _ in $(seq 40); do grep -q 好了 "$RUNNER_TEMP/vdisplay.log" && break; sleep 0.25; done
grep 好了 "$RUNNER_TEMP/vdisplay.log"

osascript -e "tell application \"System Events\" to tell every desktop to set picture to \"$wallpaper\""
sleep 2
