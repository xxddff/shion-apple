#!/bin/bash
# 自己那套小方案，在真的 Mac 上用真的 URLSession：断线、杀、发两遍、改文件、四十个、100 MB 限制、整段缓冲的代理
source "$(dirname "$0")/lib.sh"
[ -d node_modules ] || npm ci --no-audit --no-fund 2>&1 | tail -1
[ -x build/own ] || xcrun swiftc -swift-version 6 -O -o build/own mac/Uploader.swift mac/own.swift || exit 1
[ -x build/timing ] || xcrun swiftc -swift-version 6 -O -parse-as-library -o build/timing mac/timing.swift || exit 1
random_file build/20m.bin 20000000; random_file build/300m.bin "${BIG:-300000000}"
serve() { start "o$1" node server/own-main.ts "$1" "out/own$1"; wait_port "$1"; }
stored() { for file in out/own$1/*; do [ -e "$file" ] || continue; case $file in *.part) echo "半份 $(bytes "$file")";; *) echo "$(bytes "$file") 字节，编号和内容$([ "$(digest "$file")" = "$(basename "$file")" ] && echo 对得上 || echo 对不上)";; esac; done | sort | uniq -c; }
asked() { grep -c '"own":"answer"' "out/o$1.log"; }
bodies() { grep -oE '"body":"[0-9]+"' "out/o$1.log" | grep -oE '[0-9]+' | awk '{ s += $1 } END { printf "%.1f MB", s / 1e6 }'; }

cuts() { title "一路断：每条连接送 0.3–4 MB 就断，20 MB"; serve 8301
  start c8301 node tools/chaos.mjs 8302 8301 '{"every":[300000,4000000]}'; wait_port 8302
  build/own add build/q-cut build/20m.bin; QUIET=1 limit 50 build/own run build/q-cut http://127.0.0.1:8302/files
  echo "  断了 $(grep -c '"cut"' out/c8301.log) 次，请求 $(asked 8301) 个"; stored 8301; }
kills() { title "300 MB，前面有反向代理：中途 kill -9 应用两次、kill -9 服务器一次（停 3 秒，代理回 502）"; serve 8311; start e8311 node tools/edge.mjs 8313 8311; wait_port 8313
  start c8311 node tools/chaos.mjs 8312 8313 '{"rate":25000000}'; wait_port 8312
  build/own add build/q-kill build/300m.bin
  for n in 1 2; do QUIET=1 build/own run build/q-kill http://127.0.0.1:8312/files & app=$!; sleep 3; kill -9 $app; echo "  杀掉应用，服务器上有 $(bytes out/own8311/*.part) 字节"; done
  limit 45 build/own run build/q-kill http://127.0.0.1:8312/files & app=$!; sleep 2; kill -9 $PID_o8311; echo "  杀掉服务器"; sleep 3; start o8311b node server/own-main.ts 8311 out/own8311
  wait $app; stored 8311; ls build/q-kill | wc -l | awk '{print "  队列里还剩 " $1}'; }
twice() { title "同一个文件放两次（换个名字），一起送"; serve 8321; cp build/20m.bin "build/换了名字.bin"
  build/own add build/q-twice build/20m.bin "build/换了名字.bin"; QUIET=1 limit 30 build/own run build/q-twice http://127.0.0.1:8321/files; stored 8321
  build/own add build/q-twice build/20m.bin; QUIET=1 limit 30 build/own run build/q-twice http://127.0.0.1:8321/files; echo "再送一遍，服务器一共收到正文 $(bodies 8321)"; stored 8321; }
changed() { title "放进队列之后，原文件被改了；再把改过的也放进来"; serve 8331; cp build/20m.bin build/edit.bin
  start c8331 node tools/chaos.mjs 8332 8331 '{"rate":10000000}'; wait_port 8332
  build/own add build/q-edit build/edit.bin; before=$(sha build/edit.bin); QUIET=1 build/own run build/q-edit http://127.0.0.1:8332/files & app=$!; sleep 0.8; kill -9 $app
  printf CHANGED | dd of=build/edit.bin bs=1 seek=100 conv=notrunc 2>/dev/null; printf CHANGED | dd of=build/edit.bin bs=1 seek=19000000 conv=notrunc 2>/dev/null
  build/own add build/q-edit build/edit.bin; echo "  改之前 $before 改之后 $(sha build/edit.bin)"; limit 40 build/own run build/q-edit http://127.0.0.1:8332/files | grep 送到; stored 8331; }
torn() { title "不走拷贝，直接改队列里正在送的那份（不该发生，看会不会存下拼起来的文件）"; serve 8341
  start c8341 node tools/chaos.mjs 8342 8341 '{"rate":10000000}'; wait_port 8342; build/own add build/q-torn build/20m.bin
  limit 40 build/own run build/q-torn http://127.0.0.1:8342/files & app=$!; sleep 0.7; printf CHANGED | dd of="$(ls build/q-torn/*/20m.bin)" bs=1 seek=19000000 conv=notrunc 2>/dev/null; wait $app; stored 8341
  echo "  再开一次应用："; QUIET=1 limit 40 build/own run build/q-torn http://127.0.0.1:8342/files; stored 8341; }
forty() { title "四十个一起放，其中一个读不了、一路断线"; serve 8351; start c8351 node tools/chaos.mjs 8352 8351 '{"every":[200000,3000000],"rate":40000000}'; wait_port 8352
  mkdir -p build/forty; for n in $(seq 40); do head -c $((RANDOM * 40 + 1000)) /dev/urandom > build/forty/shot$n.png; done
  build/own add build/q-forty build/forty/*; chmod 000 "$(ls build/q-forty/*/shot7.png)"; limit 50 build/own run build/q-forty http://127.0.0.1:8352/files > out/forty.txt
  echo "  各自报过进度的文件：$(grep -oE 'shot[0-9]+\.png [0-9]+%' out/forty.txt | cut -d' ' -f1 | sort -u | wc -l)"; grep -E '不成|完' out/forty.txt; echo "  断了 $(grep -c '"cut"' out/c8351.log) 次"; stored 8351 | awk '{n += $1} END {print "  服务器上 " n " 个"}'; stored 8351 | grep -c 对不上; }
limit100() { title "300 MB，前面有 100 MB 的限制；测内存"; serve 8361; start e8361 node tools/edge.mjs 8362 8361; wait_port 8362
  build/own add build/q-limit build/300m.bin; QUIET=1 limit 40 build/own run build/q-limit http://127.0.0.1:8362/files; echo "  413 有 $(grep -c '"413"' out/e8361.log) 个，请求 $(asked 8361) 个"; stored 8361; build/own hash build/300m.bin; }
buffered() { title "代理先收完整段才转给服务器，又每 0.5–2 MB 断一次：固定大段永远过不去的情形"; serve 8371; start e8371 node tools/edge.mjs 8372 8371 '{"buffer":true}'; wait_port 8372
  start c8371 node tools/chaos.mjs 8373 8372 '{"every":[500000,2000000]}'; wait_port 8373; build/own add build/q-buffer build/20m.bin
  QUIET=1 limit 55 build/own run build/q-buffer http://127.0.0.1:8373/files; echo "  断了 $(grep -c '"cut"' out/c8371.log) 次，代理手里丢掉 $(grep -oE '"held":[0-9]+' out/e8371.log | grep -oE '[0-9]+' | awk '{s+=$1} END {printf "%.1f MB", s/1e6}')"; stored 8371; }
answers() { title "前五个回答都丢掉"; serve 8381; start c8381 node tools/chaos.mjs 8382 8381 '{"dropFinal":5}'; wait_port 8382; build/own add build/q-answers build/20m.bin
  QUIET=1 limit 40 build/own run build/q-answers http://127.0.0.1:8382/files; echo "  丢了 $(grep -c '"dropFinal"' out/c8381.log) 个"; stored 8381; }
damaged() { title "服务器那半份坏了一块（断电会这样）：收齐时对不上，自己从头再来"; serve 8385; start c8385 node tools/chaos.mjs 8386 8385 '{"rate":8000000}'; wait_port 8386; build/own add build/q-damaged build/20m.bin
  QUIET=1 build/own run build/q-damaged http://127.0.0.1:8386/files & app=$!; sleep 1; kill -9 $app; sleep 0.3; dd if=/dev/zero of="$(ls out/own8385/*.part)" bs=4096 seek=300 count=4 conv=notrunc 2>/dev/null
  QUIET=1 limit 40 build/own run build/q-damaged http://127.0.0.1:8386/files; echo "  服务器说对不上 $(grep -c '"status":422' out/o8385.log) 次"; stored 8385; }
lid() { title "像合上盖子：应用冻住 20 秒，这期间它的连接全没了，再醒来"; serve 8315; start c8315 node tools/chaos.mjs 8316 8315 '{"rate":5000000}'; wait_port 8316; build/own add build/q-lid build/20m.bin
  build/own run build/q-lid http://127.0.0.1:8316/files & app=$!; sleep 1.5; kill -STOP $app; kill -9 $PID_c8315; echo "  冻住，断掉"; sleep 20; start c8315b node tools/chaos.mjs 8316 8315 '{"rate":5000000}'; wait_port 8316; echo "  醒来"; kill -CONT $app; wait $app; stored 8315; }
half() { title "从另一块盘拖进来，正拷着就 kill -9 应用"; hdiutil create -quiet -size 420m -fs APFS -volname other build/other.dmg && hdiutil attach -quiet -nobrowse -mountpoint build/other build/other.dmg; cp build/300m.bin build/other/
  for wait in 0.03 0.06 0.1; do build/own add build/q-half build/other/300m.bin > /dev/null & app=$!; sleep $wait; kill -9 $app 2>/dev/null; echo "  $wait 秒时杀掉，队列里有 $(ls build/q-half 2>/dev/null | wc -l | tr -d ' ') 个，里面的文件 $(for f in build/q-half/*/300m.bin; do [ -e "$f" ] && bytes "$f"; done)"; rm -rf build/q-half; done; hdiutil detach -quiet build/other; }
odd() { title "空文件、中文名字、一个文件夹"; serve 8395; mkdir -p build/odd/folder; : > build/odd/empty.txt; echo hi > "build/odd/会议 记录（终）.txt"; echo x > build/odd/folder/x; build/own add build/q-odd build/odd/*; limit 30 build/own run build/q-odd http://127.0.0.1:8395/files | grep -v '%'; stored 8395; }
silent() { # 端口 说明：送到 3 MB 就没动静了，连接也不断，看多久发现、发现之后接不接
  title "没动静：$2"; serve "$1"; start "c$1" node tools/chaos.mjs $(($1 + 1)) "$1" '{"stall":[3000000]}'; wait_port $(($1 + 1)); build/own add "build/q-$1" build/20m.bin
  limit 85 build/own run "build/q-$1" "http://127.0.0.1:$(($1 + 1))/files"; stored "$1"; }
stall() { silent 8391 "什么都不设"; }
stall30() { TIMEOUT=30 silent 8393 "会话上设 30 秒"; }
stallwaits() { WAITS=1 TIMEOUT=30 silent 8395 "会话上设 30 秒，再加 waitsForConnectivity（上次没发现的那种）"; }
timers() { title "哪种设置真的会超时（都设 8 秒，最多看 75 秒）"; start silent node tools/silent.mjs 8397 3000000; wait_port 8397; build/timing silent 8397 75 | sort -k3; }
early() { title "服务器没收完就先回答，一路限速 20 MB/s"; serve 8399; start t8401 node server/tus.mjs 8401 out/tus8401; wait_port 8401; start c8400 node tools/chaos.mjs 8400 8399 '{"rate":20000000}'; start c8402 node tools/chaos.mjs 8402 8401 '{"rate":20000000}'; wait_port 8400; wait_port 8402
  build/own add build/q-early build/20m.bin; QUIET=1 build/own run build/q-early http://127.0.0.1:8399/files; id=$(digest build/20m.bin)
  build/timing early "自己那套，文件早就齐了" POST "http://127.0.0.1:8400/files/$id?from=0&size=20000000" 16000000
  at=$(curl -sS -i -X POST http://127.0.0.1:8401/files -H 'Tus-Resumable: 1.0.0' -H 'Upload-Length: 99000000' | tr -d '\r' | sed -n 's/^[Ll]ocation: //p')
  build/timing early "tus，位置不对" PATCH "http://127.0.0.1:8402$at" 8000000 Tus-Resumable=1.0.0 Upload-Offset=5 Content-Type=application/offset+octet-stream; }
together "$@"
