#!/bin/bash
# 在托管的 Mac 上量事实：布置外接盘和两种网络盘，再跑 facts.swift。结果放进 $OUT/facts.txt
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); W=$RUNNER_TEMP/folder; mkdir -p "$W" "$OUT"
sw_vers; csrutil status; diskutil info / | grep -E 'File System Personality|Solid State|Protocol'
swiftc -swift-version 5 -O "$here/facts.swift" -o "$W/facts" 2>&1 | grep -E 'error|warning: unused' ; [ -x "$W/facts" ] || exit 1
hdiutil create -quiet -size 3g -type SPARSE -fs APFS -volname 大盘 "$W/big" && hdiutil attach -quiet "$W/big.sparseimage"

# 网络盘：这台机器自己当服务器，另起一个用户来登录
mkdir -p /private/tmp/served/{smb,nfs} /private/tmp/mnt/{smb,nfs}; chmod -R 777 /private/tmp/served
sudo sysadminctl -addUser smbtest -password 'Trial-1234' 2>&1 | tail -1; sudo pwpolicy -u smbtest -sethashtypes SMB-NT on 2>&1 | tail -1
sudo sharing -a /private/tmp/served/smb -S smb -s 001 2>&1; sudo launchctl enable system/com.apple.smbd; sudo launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.smbd.plist 2>&1; sleep 3
mount_smbfs '//smbtest:Trial-1234@127.0.0.1/smb' /private/tmp/mnt/smb && echo "SMB 挂上了"
echo "/private/tmp/served/nfs -mapall=$(id -u):$(id -g) 127.0.0.1" | sudo tee /etc/exports; sudo nfsd enable 2>&1; sudo nfsd restart 2>&1; sleep 2
sudo mount -t nfs -o resvport,nolocks 127.0.0.1:/private/tmp/served/nfs /private/tmp/mnt/nfs && echo "NFS 挂上了"
nets=(); for n in smb nfs; do mount | grep -q "/private/tmp/mnt/$n " && nets+=("/private/tmp/mnt/$n"); done

"$W/facts" "${1:-styles,copy,events,bookmarks,speed,volumes,dataless}" "$W/work" /Volumes/大盘 ${nets[@]+"${nets[@]}"} 2>&1 | tee "$OUT/facts.txt"
exit 0
