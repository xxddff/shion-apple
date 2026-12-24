#!/bin/bash
# 用正式的代码走一遍真的情形。用法：probe.sh <哪几题…>：places disk net netdown real office vscode many huge churn slow slowend
set -uo pipefail; source "$(dirname "$0")/tools.sh"; source "$here/nets.sh"; build; watch_tcc

place() {                                                                      # place <名字> <文件夹放在哪里>
  local n=$1 dir="$2/论文"; mkdir -p "$dir/第三章" && echo 一 > "$dir/第三章/一.txt"; touch -t 202612200900 "$dir/第三章/一.txt"
  say "${n}：${dir}"
  echo "—— 对照：不经过面板，直接按路径读；问了就点不允许"; launch "$n-direct" --path "$dir"; prompts deny 5; show "$n-direct"; tcc "$n-direct"; quit "$n-direct"; echo "  文件夹上的记号：$(xattr "$dir" | tr '\n' ' ')"
  echo "—— 在系统的面板里选；问了也点不允许"; launch "$n-pick" --pick "$dir"; sleep 3; screencapture -x "$OUT/panel-$n.png"; osascript -e 'tell application "System Events" to key code 36'; prompts deny 5; echo "  文件夹上的记号：$(xattr "$dir" | tr '\n' ' ')"
  echo 二 > "$dir/二.txt"; sleep 6; show "$n-pick"; tcc "$n-pick"
  echo "—— 重开 App，只靠存下来的清单"; quit "$n-pick"; echo 三 > "$dir/第三章/三.txt"; launch "$n-pick" --resume 1; prompts deny 5; echo 四 > "$dir/四.txt"; sleep 6; show "$n-pick"; tcc "$n-pick"; quit "$n-pick"
}
mount_disk() { [ -d "/Volumes/$1" ] || { hdiutil create -quiet -size 80m -fs "$2" -volname "$1" "$W/$1.dmg" && hdiutil attach -quiet "$W/$1.dmg"; }; }
mount_net() { mounted smb || { serve_nets > /dev/null 2>&1; mount_smb; mkdir -p /private/tmp/mnt/smb/论文/第三章; echo 一 > /private/tmp/mnt/smb/论文/一.txt; }; }
marks() { stat -f '  %N 编号 %i 创建 %SB 改动 %Sm 状态 %Sc' -t '%T' "$dir"/*; }
keys() { osascript -e "tell application \"System Events\" to $1" 2>&1; sleep "${2:-1}"; }

places() { place Documents "$HOME/Documents"; place Desktop "$HOME/Desktop"; place Downloads "$HOME/Downloads"; mount_disk DiskA APFS; place Disk /Volumes/DiskA; mount_net; mounted smb && place Net /private/tmp/mnt/smb; }

disk() {
  say "外接盘：盯着的时候推出、在别处改过、再插上"; mount_disk DiskA APFS; mkdir -p /Volumes/DiskA/论文; for i in 一 二 三; do echo $i > /Volumes/DiskA/论文/$i.txt; done; sleep 2
  launch disk --path /Volumes/DiskA/论文; sleep 5; show disk
  echo "—— 推出（不强制）"; time diskutil eject /Volumes/DiskA; sleep 3; show disk
  echo "—— 挂到别处改一份、挪走一份，当成在别的电脑上动过"; mkdir -p "$W/elsewhere"; hdiutil attach -quiet -mountpoint "$W/elsewhere" "$W/DiskA.dmg"; echo 改过 > "$W/elsewhere/论文/二.txt"; mv "$W/elsewhere/论文/三.txt" "$W/elsewhere/"; hdiutil detach -quiet "$W/elsewhere"
  echo "—— 再插上"; hdiutil attach -quiet "$W/DiskA.dmg"; sleep 10; show disk
  echo "—— 插回老地方以后再存一份，听不听得到（$(date +%T) 存的）"; echo 四 > /Volumes/DiskA/论文/四.txt; sleep 5; show disk | tail -2
  echo "—— 硬拔"; hdiutil detach -force /Volumes/DiskA; sleep 3; show disk; quit disk
}
net() {
  mount_net; mounted smb || return; say "网络盘：别的电脑改的，收不收得到"; launch net --path /private/tmp/mnt/smb/论文; sleep 6; show net
  echo "—— 在服务器那边改两处，等 20 秒"; echo 别处改的 | sudo tee /private/tmp/served/smb/论文/别处.txt > /dev/null; sleep 10; echo 深处改的 | sudo tee /private/tmp/served/smb/论文/第三章/深处.txt > /dev/null; sleep 14; show net; quit net
}
netdown() {                                                                    # 碰过它的命令都会卡上十来分钟，单独跑
  mount_net; mounted smb || return; say "网络盘：盯着的时候服务器没了，再回来"; launch net --path /private/tmp/mnt/smb/论文; sleep 6
  sudo launchctl bootout system/com.apple.smbd; sudo pkill -9 smbd; ( echo 五 > /private/tmp/mnt/smb/论文/五.txt ) 2>&1 & for _ in $(seq 14); do sleep 60; tail -1 "$W/net.log"; grep -q folder_missing "$W/net.log" && break; done; quit net
}
real() {
  say "真的软件存盘：文本编辑、预览，用键盘按"
  dir=$W/real; mkdir -p "$dir"; echo 第一稿 > "$dir/稿子.txt"; printf '{\\rtf1 first draft}' > "$dir/格式.rtf"; screencapture -x -R 0,0,200,120 "$dir/图.png"; sips -s format pdf "$dir/图.png" --out "$dir/页.pdf" > /dev/null; sleep 2
  launch real --path "$dir"; sleep 5; marks
  open -a TextEdit "$dir/稿子.txt"; sleep 5; keys 'keystroke "more words "'; keys 'keystroke "s" using command down' 6
  open -a TextEdit "$dir/格式.rtf"; sleep 3; keys 'keystroke "more words "'; keys 'keystroke "s" using command down' 6
  open -a Preview "$dir/图.png"; sleep 5; keys 'keystroke "r" using command down' 2; keys 'keystroke "s" using command down' 6
  open -a Preview "$dir/页.pdf"; sleep 3; keys 'keystroke "r" using command down' 2; keys 'keystroke "s" using command down' 6
  marks; ls -la "$dir"; show real; pkill -x TextEdit; pkill -x Preview; quit real
}
office() {
  say "LibreOffice 真的开、改、存 docx、xlsx、pptx"; HOMEBREW_NO_AUTO_UPDATE=1 brew install -q --cask libreoffice > /dev/null 2>&1; local L=/Applications/LibreOffice.app/Contents; [ -d $L ] || return
  sudo xattr -dr com.apple.quarantine /Applications/LibreOffice.app; dir=$W/office; mkdir -p "$dir"
  $L/MacOS/soffice --headless --accept='socket,host=127.0.0.1,port=2002;urp;' > /dev/null 2>&1 & launch office --path "$dir"
  $L/Resources/python "$here/office.py" "$dir" 2>&1; marks; show office; pkill -f LibreOffice; quit office
}
vscode() {
  say "VS Code 真的开、改、存"; HOMEBREW_NO_AUTO_UPDATE=1 brew install -q --cask visual-studio-code > /dev/null 2>&1; local V="/Applications/Visual Studio Code.app"; [ -d "$V" ] || return
  sudo xattr -dr com.apple.quarantine "$V"; dir=$W/vscode; mkdir -p "$dir"; echo 第一稿 > "$dir/稿子.tex"; sleep 2; marks; launch vscode --path "$dir"
  "$V/Contents/Resources/app/bin/code" --skip-welcome --skip-release-notes --disable-workspace-trust --disable-telemetry "$dir/稿子.tex" > /dev/null 2>&1; sleep 15
  keys 'keystroke "more words "' 1; keys 'keystroke "s" using command down' 6; screencapture -x "$OUT/vscode.png"; marks; cat "$dir/稿子.tex"; show vscode; pkill -f "Visual Studio Code"; quit vscode
}
many() {
  say "开销：一万个文件，先收一遍，再闲着，再连着动六十次"; dir=$W/many
  python3 -c 'import os, sys
for d in range(100):
    os.makedirs(f"{sys.argv[1]}/文件夹{d}", exist_ok=True)
    for i in range(100): open(f"{sys.argv[1]}/文件夹{d}/讲义{i}.pdf", "w").write(f"{d} {i}" * 500)' "$dir"
  cost() { echo "  ${1}：$(ps -o cputime=,rss= -p "$(pgrep -x Probe-many)" | awk '{print "处理器 "$1"，内存 "$2/1024" MB"}')"; }
  launch many --path "$dir" --quiet 120; sleep 135; show many | cut -c1-120; cost 收完; sleep 60; cost "闲了一分钟"
  for i in $(seq 60); do echo "$i" > "$dir/文件夹1/讲义1.pdf"; sleep 1.3; done; sleep 3; show many | cut -c1-120 | tail -2; cost "连着动了八十秒"; vmmap --summary "$(pgrep -x Probe-many)" 2>/dev/null | grep -E 'Physical footprint'; quit many
}
huge() {
  say "头一回连上，里面有三份各 9 GB 的（空洞文件，不占盘）"; dir=$W/huge; mkdir -p "$dir"; for i in 1 2 3; do mkfile -n 9g "$dir/录像$i.mp4"; done; echo 小 > "$dir/小.txt"; sleep 2
  launch huge --path "$dir"; sleep 45; show huge; ps -o rss= -p "$(pgrep -x Probe-huge)" | awk '{print "  内存 "$1/1024" MB"}'; quit huge
  echo "—— 正在算的时候叫停"; launch huge --path "$dir" --churn 1; sleep 4; show huge; for _ in 1 2; do echo "  处理器 $(ps -o cputime= -p "$(pgrep -x Probe-huge)")"; sleep 2; done; quit huge
}
churn() { say "开了又停两百次"; mkdir -p "$W/churn"; echo 一 > "$W/churn/一.txt"; launch churn --path "$W/churn" --churn 200; sleep 15; show churn; echo "  内存 $(ps -o rss= -p "$(pgrep -x Probe-churn)") KB，线程 $(ps -M -p "$(pgrep -x Probe-churn)" | tail -n +2 | wc -l)"; quit churn; }

slow() {                                                                       # 默认的两分钟。先放着跑，别的题目做完再来看（slowend）
  dir=$W/slow; mkdir -p "$dir"; echo 第一稿 > "$dir/稿子.txt"; touch "$dir/旧的.txt"; sleep 1; launch slow --path "$dir" --quiet 120
  ( for i in 10 30 30 30; do sleep $i; echo "$(date +%T) 存了一次" >> "$dir/稿子.txt"; done ) > /dev/null 2>&1 &
}
slowend() { say "默认的两分钟：第 10、40、70、100 秒各存一次，该在第 220 秒左右收一版"; cat "$W/slow/稿子.txt"; echo "  现在 $(date +%T)"; show slow; echo "  处理器 $(ps -o cputime= -p "$(pgrep -x Probe-slow)")"; quit slow; }

for topic in "$@"; do "$topic"; done; cp "$W"/*.log "$OUT/"; exit 0
