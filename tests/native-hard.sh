#!/bin/bash
# 系统自带的续传：杀服务器、杀应用、改文件、发两遍、超过 100 MB、丢掉最后一句回答、后台会话
source "$(dirname "$0")/lib.sh"
xcrun swiftc -swift-version 6 -O -o build/native-cli mac/native.swift || exit 1
bash mac/bundle.sh native build/native-cli 2>/dev/null
APP=build/native.app/Contents/MacOS/native
random_file build/64m.bin 64000000; random_file build/120m.bin 120000000
echo "64m $(sha build/64m.bin)  120m $(sha build/120m.bin)"
SLOW='"rate":20000000'
brief() { grep -h -oE '"t":[0-9]+|"(draft|chaos|edge)":"[^"]+"|"method":"[^"]+"|"upload-offset":"[0-9]+"|"Upload-Offset":[0-9]+|"status":[0-9]+|"have":[0-9]+|"sent":[0-9]+|"sha":"[^"]+"|"length":[0-9]+' "$@" | awk '/"t":/ { if (line) print line; line = $0; next } { line = line " " $0 } END { print line }' | sort | sed -E 's/"t":[0-9]+ //; s/"//g' | grep -v listening; }
half() { # 端口 名字 规则 —— 起一套服务器加代理
  start "s$1" node server/draft.mjs "$1" "out/store$1" "${3:-same}"; wait_port "$1"
  start "p$1" node tools/chaos.mjs "$(($1 + 1))" "$1" "$2"; wait_port "$(($1 + 1))"
}

c() { title "C 断六次"; half 8021 "{$SLOW,\"cuts\":[8000000,8000000,8000000,8000000,8000000,8000000]}"
  limit 40 $APP up http://127.0.0.1:8022/files build/64m.bin build/c.resume; brief out/s8021.log out/p8021.log; }
d() { title "D 服务器在 104 里报别的版本，断一次"
  for v in 5 8 11; do p=$((8100 + v * 2)); half $p "{$SLOW,\"cuts\":[20000000]}" $v; echo "-- 报 $v"
    limit 20 $APP up http://127.0.0.1:$((p + 1))/files build/64m.bin build/d$v.resume | tail -2; brief out/s$p.log; done; }
e() { title "E 传到一半 kill -9 服务器，4 秒后再起；失败就换个进程拿续传数据接着传"
  half 8041 "{$SLOW}"; (sleep 1.2; kill -9 $PID_s8041; sleep 4; node server/draft.mjs 8041 out/store8041 > out/s8041b.log 2>&1 & echo $! > out/s8041b.pid; wait) &
  limit 30 $APP up http://127.0.0.1:8042/files build/64m.bin build/e.resume; ls -l build/e.resume 2>/dev/null
  sleep 5; limit 30 $APP up http://127.0.0.1:8042/files build/64m.bin build/e.resume; brief out/s8041.log out/s8041b.log out/p8041.log; kill -9 "$(cat out/s8041b.pid)"; }
f() { title "F 传到一半 kill -9 应用（前台会话），再打开"
  half 8051 "{$SLOW}"; $APP up http://127.0.0.1:8052/files build/64m.bin build/f.resume & app=$!; sleep 1.5; kill -9 $app; sleep 0.3; ls -l build/f.resume 2>&1 | tail -1
  limit 30 $APP up http://127.0.0.1:8052/files build/64m.bin build/f.resume | tail -1; brief out/s8051.log; ls -l out/store8051; }
g() { title "G 主动暂停拿到续传数据，退出；换个进程接着传"
  half 8061 "{$SLOW}"; limit 20 $APP hold http://127.0.0.1:8062/files build/64m.bin build/g.resume 1.2; ls -l build/g.resume
  limit 30 $APP up http://127.0.0.1:8062/files build/64m.bin build/g.resume; brief out/s8061.log; }
h() { title "H 暂停之后文件被改了（大小不变，前后都改），再接着传"
  cp build/64m.bin build/h.bin; half 8071 "{$SLOW}"; limit 20 $APP hold http://127.0.0.1:8072/files build/h.bin build/h.resume 1.2 | tail -1
  sleep 1.1; printf 'CHANGED' | dd of=build/h.bin bs=1 seek=100 conv=notrunc 2>/dev/null; printf 'CHANGED' | dd of=build/h.bin bs=1 seek=60000000 conv=notrunc 2>/dev/null; echo "改过的文件 $(sha build/h.bin)"
  limit 30 $APP up http://127.0.0.1:8072/files build/h.bin build/h.resume; brief out/s8071.log; }
i() { title "I 同一个文件发两遍"; half 8081 '{}'; for n in 1 2; do limit 20 $APP up http://127.0.0.1:8081/files build/64m.bin build/i.resume | tail -1; done; brief out/s8081.log | grep stored; ls -l out/store8081; }
j() { title "J 120 MB，前面有 100 MB 的限制"
  start s8091 node server/draft.mjs 8091 out/store8091; start e8091 node tools/edge.mjs 8092 8091; wait_port 8091; wait_port 8092
  limit 30 $APP up http://127.0.0.1:8092/files build/120m.bin build/j.resume; echo "-- 服务器看到："; brief out/s8091.log; echo "-- 代理："; brief out/e8091.log; }
k() { title "K 字节都到了，最后一句回答丢了"; half 8094 '{"dropFinal":1}'; limit 30 $APP up http://127.0.0.1:8095/files build/64m.bin build/k.resume; brief out/s8094.log out/p8094.log; ls -l out/store8094; }
l() { title "L 代理不转 104，中途断一次"
  start s8097 node server/draft.mjs 8097 out/store8097; start e8097 node tools/edge.mjs 8098 8097 '{"info":false}'; wait_port 8097; wait_port 8098
  start p8097 node tools/chaos.mjs 8099 8098 "{$SLOW,\"cuts\":[20000000]}"; wait_port 8099
  limit 30 $APP up http://127.0.0.1:8099/files build/64m.bin build/l.resume; brief out/s8097.log out/p8097.log; }
bg() { title "BG 后台会话：交出去 1 秒就退出，应用不在的时候断一次、再 kill -9 一次服务器"
  half 8201 "{$SLOW,\"cuts\":[30000000]}"; limit 20 $APP bg http://127.0.0.1:8202/files build/64m.bin "try-$RANDOM$RANDOM" 1 | tee out/bg.txt
  echo "应用退出了，还有没有它的进程：$(pgrep -f 'native.app/Contents/MacOS/native' | wc -l)"
  for s in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 1; printf '%s秒:%s ' "$s" "$(du -k out/store8201 | cut -f1)K"; done; echo; brief out/s8201.log out/p8201.log; }

for part in "$@"; do (trap stop_all EXIT; $part) > "out/result-$part.txt" 2>&1 & done
for job in $(jobs -p); do wait "$job"; done
for part in "$@"; do cat "out/result-$part.txt"; done | grep -v 'Killed: 9'
