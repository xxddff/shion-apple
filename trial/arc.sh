#!/bin/bash
# Arc 已经停更，Homebrew 不给装了，从它自己的地址取最后一版来看脚本字典，再真的问一遍。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage; serve
curl -sL -m 180 -o "$W/arc.zip" https://releases.arc.net/release/Arc-1.178.2-93916.zip && ditto -x -k "$W/arc.zip" /Applications/ && xattr -dr com.apple.quarantine /Applications/Arc.app
bash "$here/browsers.sh" Arc
