#!/bin/bash
# 小磁盘：4 MB，挂在 $PWD/small。先看系统自己的脾气，再看录音器
set -u
for i in 1 2 3; do hdiutil create -quiet -size 6m -fs HFS+ -volname ShionSmall -ov small.dmg && break; sleep 2; done
mkdir -p small; hdiutil attach -quiet -nobrowse -mountpoint "$PWD/small" small.dmg; df -k small | tail -1
swiftc -swift-version 6 -o fail try/full/fail.swift 2>&1 | grep error
for how in none finish writing both; do
  rm -f small/*.m4a small/filler; free=$(df -k small | tail -1 | awk '{print $4}'); dd if=/dev/urandom of=small/filler bs=1k count=$((free - 200)) 2>/dev/null
  ./fail small $how; echo "  退出码 $?"
done
rm -f small/*.m4a small/filler
[ "${1:-all}" = system ] && { hdiutil detach -quiet -force small; exit 0; }
FULL=$PWD/small swift test --skip-build --filter FullDiskTests 2>&1 | grep -E '满盘|找回|✘|✔|error|Fatal|crash|signal' ; st=${PIPESTATUS[0]}
hdiutil detach -quiet -force small; exit $st
