#!/bin/bash
# 用正式的代码，从系统面板里选文件夹，看问不问权限、重开还读不读得到；再拔盘、断网、真的软件存盘、看开销。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; source "$here/nets.sh"; build; watch_tcc

place() {                                                                      # place <名字> <文件夹放在哪里>
  local n=$1 dir="$2/论文"; mkdir -p "$dir/第三章" && echo 一 > "$dir/第三章/一.txt"; touch -t 202612200900 "$dir/第三章/一.txt"
  say "${n}：${dir}"
  echo "—— 对照：不经过面板，直接按路径读；问了就点不允许"; launch "$n-direct" --path "$dir"; prompts deny 5; show "$n-direct"; tcc "$n-direct"; quit "$n-direct"
  echo "—— 在系统的面板里选；问了也点不允许"; launch "$n-pick" --pick "$dir"; sleep 3; screencapture -x "$OUT/panel-$n.png"; osascript -e 'tell application "System Events" to key code 36'; prompts deny 5
  echo 二 > "$dir/二.txt"; sleep 6; show "$n-pick"; tcc "$n-pick"
  echo "—— 重开 App，只靠存下来的清单"; quit "$n-pick"; echo 三 > "$dir/第三章/三.txt"; launch "$n-pick" --resume 1; prompts deny 5; echo 四 > "$dir/四.txt"; sleep 6; show "$n-pick"; tcc "$n-pick"
  xattr "$dir" | tr '\n' ' '; echo; quit "$n-pick"
}
mount_disk() { hdiutil create -quiet -size 80m -fs "$2" -volname "$1" "$W/$1.dmg" && hdiutil attach -quiet "$W/$1.dmg"; }

place Documents "$HOME/Documents"; place Desktop "$HOME/Desktop"; place Downloads "$HOME/Downloads"
mount_disk DiskA APFS; place Disk /Volumes/DiskA
serve_nets > /dev/null 2>&1; mount_smb; mounted smb && place Net /private/tmp/mnt/smb

say "对照：直接读“下载”，这次点允许，看等着回答的时候会不会出错"
launch allow --path "$HOME/Downloads/论文"; sleep 3; show allow; prompts allow 6; show allow; quit allow

say "外接盘：盯着的时候推出、在别处改过、再插上"
launch disk --path /Volumes/DiskA/论文; prompts allow 5; show disk
echo "—— 推出（不强制）"; time hdiutil detach /Volumes/DiskA; sleep 3; show disk
echo "—— 挂到别处改一份，当成在别的电脑上改过"; mkdir -p "$W/elsewhere"; hdiutil attach -quiet -mountpoint "$W/elsewhere" "$W/DiskA.dmg"; echo 改过 > "$W/elsewhere/论文/二.txt"; mv "$W/elsewhere/论文/四.txt" "$W/elsewhere/"; hdiutil detach -quiet "$W/elsewhere"
echo "—— 再插上，最多等 70 秒"; hdiutil attach -quiet "$W/DiskA.dmg"; for _ in $(seq 70); do grep -q '改 二.txt' "$W/disk.log" && break; sleep 1; done; sleep 4; show disk
echo "—— 硬拔"; hdiutil detach -force /Volumes/DiskA; sleep 3; show disk; quit disk

if mounted smb; then
  say "网络盘：盯着的时候服务器没了，再回来"
  launch net --path /private/tmp/mnt/smb/论文; prompts allow 5; show net
  echo "—— 在服务器那边改（当成别的电脑改的），等 15 秒看收不收得到"; echo 别处改的 > /private/tmp/served/smb/论文/别处.txt; sleep 8; echo 深处改的 > /private/tmp/served/smb/论文/第三章/深处.txt; sleep 8; show net
  echo "—— 服务器停掉，再写一份，等 60 秒"; sudo launchctl bootout system/com.apple.smbd; sudo pkill -9 smbd; ( echo 五 > /private/tmp/mnt/smb/论文/五.txt ) 2>&1 & sleep 60; show net; mount | grep smb; sample Probe-net 1 2>/dev/null | grep -E 'contentsOf|open|getattrlist|stat' | head -5
  echo "—— 服务器回来，等 70 秒"; sudo launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.smbd.plist; sleep 70; show net; quit net
fi

say "真的软件存盘：文本编辑、预览，用键盘按"
dir=$W/real; mkdir -p "$dir"; echo 第一稿 > "$dir/稿子.txt"; printf '{\\rtf1 first draft}' > "$dir/格式.rtf"; screencapture -x -R 0,0,200,120 "$dir/图.png"; sips -s format pdf "$dir/图.png" --out "$dir/页.pdf" > /dev/null; sleep 2
launch real --path "$dir"; sleep 5
marks() { stat -f '  %N 编号 %i 创建 %SB 改动 %Sm 状态 %Sc' -t '%T' "$dir"/*; }; marks
keys() { osascript -e "tell application \"System Events\" to $1" 2>&1; sleep "${2:-1}"; }
open -a TextEdit "$dir/稿子.txt"; sleep 5; keys 'keystroke "more words "'; keys 'keystroke "s" using command down' 2; screencapture -x "$OUT/textedit.png"; sleep 4
open -a TextEdit "$dir/格式.rtf"; sleep 3; keys 'keystroke "more words "'; keys 'keystroke "s" using command down' 6
open -a Preview "$dir/图.png"; sleep 5; keys 'keystroke "r" using command down' 2; keys 'keystroke "s" using command down' 2; screencapture -x "$OUT/preview.png"; sleep 4
open -a Preview "$dir/页.pdf"; sleep 3; keys 'keystroke "r" using command down' 2; keys 'keystroke "s" using command down' 6
marks; ls -la "$dir"; show real; pkill -x TextEdit; pkill -x Preview
if HOMEBREW_NO_AUTO_UPDATE=1 brew install -q --cask libreoffice > /dev/null 2>&1; then
  echo "—— LibreOffice：开着 docx 打字、存、关"; soffice=/Applications/LibreOffice.app/Contents/MacOS/soffice; sudo xattr -dr com.apple.quarantine /Applications/LibreOffice.app
  "$soffice" --headless --convert-to docx --outdir "$dir" "$dir/稿子.txt" > /dev/null 2>&1; sleep 6; marks | grep docx
  open -a LibreOffice "$dir/稿子.docx"; sleep 20; screencapture -x "$OUT/office-open.png"; keys 'keystroke "more words "' 2; ls -a "$dir" | grep docx; keys 'keystroke "s" using command down' 3; screencapture -x "$OUT/office-save.png"; keys 'key code 36' 6; marks | grep docx; ls -a "$dir" | grep docx
  screencapture -x "$OUT/office-after.png"; pkill -f LibreOffice; tail -4 "$W/real.log"
fi
quit real

say "开销：一万个文件，先收一遍，再闲着，再连着动六十次"
dir=$W/many; python3 - "$dir" <<'PY'
import os, sys
for d in range(100):
    os.makedirs(f"{sys.argv[1]}/文件夹{d}", exist_ok=True)
    for i in range(100): open(f"{sys.argv[1]}/文件夹{d}/讲义{i}.pdf", "w").write(f"{d} {i}" * 500)
PY
cost() { echo "  $1：$(ps -o cputime=,rss=,thcount= -p "$(pgrep -x Probe-many)" | awk '{print "处理器 "$1"，内存 "$2/1024" MB，线程 "$3}')"; }
launch many --path "$dir" --quiet 1; sleep 12; show many; cost 收完; sleep 60; cost "闲了一分钟"
for i in $(seq 60); do echo "$i" > "$dir/文件夹1/讲义1.pdf"; sleep 1.3; done; sleep 3; cost "又扫了几十遍"; tail -1 "$W/many.log"; vmmap --summary "$(pgrep -x Probe-many)" 2>/dev/null | grep -E 'Physical footprint'; quit many
say "头一回连上，里面有三份各 9 GB 的（空洞文件，不占盘）"
dir=$W/huge; mkdir -p "$dir"; for i in 1 2 3; do mkfile -n 9g "$dir/录像$i.mp4"; done; echo 小 > "$dir/小.txt"; launch huge --path "$dir"; sleep 45; show huge; ps -o rss= -p "$(pgrep -x Probe-huge)" | awk '{print "  内存 "$1/1024" MB"}'
echo "—— 正在算的时候叫停"; quit huge; launch huge --path "$dir" --churn 1; sleep 4; show huge; for _ in 1 2; do echo "  处理器 $(ps -o cputime= -p "$(pgrep -x Probe-huge)")"; sleep 2; done; quit huge
say "开了又停两百次"
launch churn --path "$W/real" --churn 200; sleep 15; show churn; ps -o rss=,thcount= -p "$(pgrep -x Probe-churn)" | awk '{print "  内存 "$1/1024" MB，线程 "$2}'; quit churn
cp "$W"/*.log "$OUT/"; exit 0
