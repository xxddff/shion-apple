#!/bin/bash
# 系统自带的续传说哪一版草案，断线之后自己接不接
source "$(dirname "$0")/lib.sh"
sw_vers; xcodebuild -version 2>/dev/null; swift --version 2>&1 | head -1; node -v; uname -m
title "SDK 里和续传有关的声明"
sdk=$(xcrun --show-sdk-path)
grep -n -i -E "resum(e|able|ing)[A-Za-z ]*upload|upload[A-Za-z ]*resum|UploadTaskResumeData|HTTP/1.1 104|Upload-" "$sdk/System/Library/Frameworks/Foundation.framework/Headers/NSURLSession.h" | cut -c1-220
xcrun swiftc -swift-version 6 -O -o build/native-cli mac/native.swift || exit 1
bash mac/bundle.sh native build/native-cli
random_file build/64m.bin 64000000
echo "原文件 $(sha build/64m.bin)"

title "A 不经过代理，看它发什么"
start draft-a node server/draft.mjs 8001 out/a; wait_port 8001
limit 20 build/native-cli up http://127.0.0.1:8001/files build/64m.bin build/a.resume
cat out/draft-a.log

title "B 中途断一次（20 MB 处），服务器还在"
start draft-b node server/draft.mjs 8011 out/b; wait_port 8011
start chaos-b node tools/chaos.mjs 8012 8011 '{"rate":20000000,"cuts":[20000000]}'; wait_port 8012
limit 40 build/native-cli up http://127.0.0.1:8012/files build/64m.bin build/b.resume
cat out/draft-b.log out/chaos-b.log | sort

title "C 一断再断"
start draft-c node server/draft.mjs 8021 out/c; wait_port 8021
start chaos-c node tools/chaos.mjs 8022 8021 '{"rate":20000000,"cuts":[5000000,5000000,5000000,5000000,5000000,5000000]}'; wait_port 8022
limit 60 build/native-cli up http://127.0.0.1:8022/files build/64m.bin build/c.resume
cat out/draft-c.log out/chaos-c.log | sort | cut -c1-330
