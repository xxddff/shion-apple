#!/bin/bash
# 在托管的 Mac 上量事实。用法：facts.sh <哪几节，逗号隔开>。结果放进 $OUT/facts.txt
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); source "$here/nets.sh"; W=${RUNNER_TEMP:?}/folder; mkdir -p "$W" "$OUT"
sw_vers; csrutil status; diskutil info / | grep -E 'File System Personality|Solid State|Protocol'
swiftc -swift-version 5 -O "$here/facts.swift" -o "$W/facts" 2>&1 | grep -E 'error|warning: unused'; [ -x "$W/facts" ] || exit 1
[[ $1 != *copy* ]] || { hdiutil create -quiet -size 3g -type SPARSE -fs APFS -volname 大盘 "$W/big" && hdiutil attach -quiet "$W/big.sparseimage"; }
nets=(); if [[ $1 == *nets* ]]; then serve_nets; mount_smb; mount_nfs_; for n in smb nfs; do mounted $n && nets+=("/private/tmp/mnt/$n"); done; fi
"$W/facts" "$1" "$W/work" /Volumes/大盘 ${nets[@]+"${nets[@]}"} 2>&1 | tee -a "$OUT/facts.txt"
exit 0
