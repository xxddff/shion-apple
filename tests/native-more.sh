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
behind() { # 端口：服务器在 $1，前面一层 HTTP 代理 $1+1（源站没了就回 502），再前面限速 $1+2
  start "s$1" node server/draft.mjs "$1" "out/store$1"; wait_port "$1"; start "e$1" node tools/edge.mjs $(($1 + 1)) "$1"; wait_port $(($1 + 1)); start "p$1" node tools/chaos.mjs $(($1 + 2)) $(($1 + 1)) '{"rate":20000000}'; wait_port $(($1 + 2)); }
e4() { title "E4 前面有反向代理（源站没了就回 502），前台：kill -9 服务器，5 秒后再起"; behind 8461
  (sleep 1.5; kill -9 $PID_s8461; sleep 5; exec node server/draft.mjs 8461 out/store8461 > out/s8461b.log 2>&1) & later=$!
  limit 30 $APP up http://127.0.0.1:8463/files build/64m.bin build/e4.resume; ls -l build/e4.resume 2>&1 | tail -1; sleep 6; brief out/s8461.log out/s8461b.log; kill -9 $later; }
e5() { title "E5 同上，后台会话，应用已退出，6 秒后服务器再起，再看 40 秒"; behind 8471; name="e5-$RANDOM$RANDOM"
  limit 20 $APP bg http://127.0.0.1:8473/files build/64m.bin "$name" 1 | tail -1; kill -9 $PID_s8471; sleep 6; start s8471b node server/draft.mjs 8471 out/store8471; sleep 40
  brief out/s8471.log out/s8471b.log; ls -l out/store8471; limit 10 $APP join "$name" 5; }
fair() { title "补齐了的那个 Hono 服务器（只留一个请求、核对内容）：断六次"; start s8481 node server/native-main.ts 8481 out/store8481; wait_port 8481
  start p8481 node tools/chaos.mjs 8482 8481 '{"rate":20000000,"cuts":[8000000,8000000,8000000,8000000,8000000,8000000]}'; wait_port 8482
  DIGEST=$(shasum -a 256 build/64m.bin | cut -c1-64) limit 30 $APP up http://127.0.0.1:8482/files build/64m.bin build/fair.resume | tail -1; brief out/s8481.log | grep -c PATCH | sed 's/$/ 次 PATCH/'; ls -l out/store8481
  echo "-- 同一个文件再来一遍："; DIGEST=$(shasum -a 256 build/64m.bin | cut -c1-64) limit 30 $APP up http://127.0.0.1:8481/files build/64m.bin build/fair.resume | tail -1; ls out/store8481 | wc -l
  echo "-- 暂停后改了文件再接着传："; cp build/24m.bin build/fairh.bin; d=$(shasum -a 256 build/fairh.bin | cut -c1-64); start p8483 node tools/chaos.mjs 8483 8481 '{"rate":10000000}'; wait_port 8483
  DIGEST=$d limit 20 $APP hold http://127.0.0.1:8483/files build/fairh.bin build/fairh.resume 1 | tail -1; printf CHANGED | dd of=build/fairh.bin bs=1 seek=23000000 conv=notrunc 2>/dev/null
  limit 30 $APP up http://127.0.0.1:8483/files build/fairh.bin build/fairh.resume | tail -1; }
bg4() { title "BG4 自己那套方案：剩下的切成 2 MB 一段交给后台会话就退出，路上断三次、停一次服务器；服务器一行没改"
  start s8491 node server/own-main.ts 8491 out/own8491; wait_port 8491; start p8491 node tools/chaos.mjs 8492 8491 '{"rate":6000000,"cuts":[3000000,5000000,2500000]}'; wait_port 8492; name="bg4-$RANDOM$RANDOM"
  limit 20 $APP handover http://127.0.0.1:8492/files build/24m.bin 0 "$name" build/handover 2097152; echo "还有没有应用的进程：$(pgrep -f "handover" | wc -l)"; sleep 2; kill -9 $PID_s8491; sleep 2; start s8491b node server/own-main.ts 8491 out/own8491; sleep 40
  grep -h '"answer"' out/s8491.log out/s8491b.log | grep -oE '"from":"[0-9]+"|"received":[0-9]+|"complete":[a-z]+' | paste -d' ' - - - | sed 's/"//g'; grep -c '"cut"' out/p8491.log | sed 's/^/断了 /; s/$/ 次/'
  ls -l out/own8491; echo "原文件 $(shasum -a 256 build/24m.bin | cut -c1-64)"; limit 8 $APP join "$name" 4 | tail -3; }
rest() { title "剩下的不切，整个一份交给后台会话就退出：路上断两次，应用一直不在"
  start s8495 node server/own-main.ts 8495 out/own8495; wait_port 8495; start p8495 node tools/chaos.mjs 8496 8495 '{"rate":6000000,"cuts":[4000000,9000000]}'; wait_port 8496
  id=$(digest build/24m.bin); head -c 5000000 build/24m.bin | curl -sS -X POST -H 'Expect:' --data-binary @- "http://127.0.0.1:8495/files/$id?from=0&size=24000000"; echo "  （前 5 MB 是应用在的时候送的）"
  limit 20 $APP handover http://127.0.0.1:8496/files build/24m.bin 5000000 "rest-$RANDOM$RANDOM" build/rest 95000000; echo "还有没有应用的进程：$(pgrep -f "handover" | wc -l)"; sleep 30
  grep -h '"answer"' out/s8495.log | grep -oE '"from":"[0-9]+"|"received":[0-9]+|"complete":[a-z]+' | paste -d' ' - - - | sed 's/"//g'; echo "断了 $(grep -c '"cut"' out/p8495.log) 次；$(ls out/own8495 | command cut -c1-16) 原文件 $(sha build/24m.bin)"; }
random_file build/24m.bin 24000000
[ -d node_modules ] || npm ci --no-audit --no-fund 2>&1 | tail -1
together "$@"
