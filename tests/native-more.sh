#!/bin/bash
# 系统自带的续传，再追问几件：不经过代理时杀服务器、后台会话遇到服务器被杀、没动静、另一个进程接回、切好的段放后台送
source "$(dirname "$0")/lib.sh"
xcrun swiftc -swift-version 6 -O -o build/native-cli mac/native.swift || exit 1
bash mac/bundle.sh native build/native-cli 2>/dev/null
APP=build/native.app/Contents/MacOS/native
random_file build/64m.bin 64000000; echo "64m $(sha build/64m.bin)"
brief() { grep -h -oE '"t":[0-9]+|"(draft|chaos|edge)":"[^"]+"|"method":"[^"]+"|"url":"[^"]*piece[^"]*"|"upload-offset":"[0-9]+"|"Upload-Offset":[0-9]+|"status":[0-9]+|"have":[0-9]+|"sent":[0-9]+|"sha":"[^"]+"' "$@" | awk '/"t":/ { if (line) print line; line = $0; next } { line = line " " $0 } END { print line }' | sort | awk '{ split($1, a, ":"); if (!began) began = a[2]; printf "%7.2f ", (a[2] - began) / 1000; $1 = ""; print }' | sed -E 's/"//g'; }
slow() { RATE=${2:-20000000} start "$3" node server/draft.mjs "$1" "out/store$1"; wait_port "$1"; }

e1() { title "E1 不经过代理：kill -9 服务器，4 秒后再起"; slow 8401 '' s8401
  (sleep 1.5; kill -9 $PID_s8401; sleep 4; RATE=20000000 exec node server/draft.mjs 8401 out/store8401 > out/s8401b.log 2>&1) & later=$!
  limit 30 $APP up http://127.0.0.1:8401/files build/64m.bin build/e1.resume; ls -l build/e1.resume 2>&1 | tail -1; sleep 5; echo '-- 服务器：'; brief out/s8401.log out/s8401b.log; kill -9 $later; }
e2() { title "E2 后台会话，应用退出后 kill -9 服务器，6 秒后再起，看 45 秒"; slow 8411 '' s8411
  limit 20 $APP bg http://127.0.0.1:8411/files build/64m.bin "e2-$RANDOM$RANDOM" 1 | tail -1; kill -9 $PID_s8411; echo "应用已退出，服务器已杀"; sleep 6
  start s8411b node server/draft.mjs 8411 out/store8411; sleep 45; echo '-- 杀之前：'; brief out/s8411.log; echo '-- 再起之后：'; brief out/s8411b.log; ls -l out/store8411; }
e3() { title "E3 前台，送到 20 MB 就没动静（超时设 8 秒）"; start s8421 node server/draft.mjs 8421 out/store8421; wait_port 8421
  start p8421 node tools/chaos.mjs 8422 8421 '{"rate":20000000,"stall":[20000000]}'; wait_port 8422
  TIMEOUT=8 limit 45 $APP up http://127.0.0.1:8422/files build/64m.bin build/e3.resume; ls -l build/e3.resume 2>&1 | tail -1; brief out/s8421.log out/p8421.log; }
bg2() { title "BG2 应用退出，系统送完；另一个进程用同一个会话名接回"; slow 8431 '' s8431; name="bg2-$RANDOM$RANDOM"
  limit 20 $APP bg http://127.0.0.1:8431/files build/64m.bin "$name" 1 | tail -1; sleep 6; brief out/s8431.log; limit 15 $APP join "$name" 8; }
pieces() { title "BG3 切成 12 段、每段 2 MB，全交给后台会话就退出（$1 条连接）"; port=$2; slow "$port" 20000000 "s$port"; mkdir -p "build/pieces$1"; split -b 2000000 build/24m.bin "build/pieces$1/p"
  limit 20 $APP chunks "http://127.0.0.1:$port/files" "build/pieces$1" "bg3-$RANDOM$RANDOM" "$1"; sleep 12; brief "out/s$port.log" | grep -E 'request|stored' | grep -oE '^ *[0-9.]+|piece=p[a-z]+|stored' | tr '\n' ' '; echo; }
bg3a() { pieces 1 8441; }
bg3b() { pieces 4 8451; }
random_file build/24m.bin 24000000
for part in "$@"; do (trap stop_all EXIT; $part) > "out/result-$part.txt" 2>&1 & done
for job in $(jobs -p); do wait "$job"; done
for part in "$@"; do cat "out/result-$part.txt"; done | grep -v 'Killed: 9'
