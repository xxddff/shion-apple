#!/bin/bash
# tus：@tus/server 加 TUSKit，和另外两个一样的弄坏法
source "$(dirname "$0")/lib.sh"
[ -d node_modules ] || npm ci --no-audit --no-fund 2>&1 | tail -1
swift build --package-path mac/tus -c release 2>&1 | grep -vE '^\[|Compiling|Fetching|Computing|Creating|Building for' | tail -12
grep -A3 -i tuskit mac/tus/Package.resolved | grep -E 'version|revision' | head -2
cp mac/tus/.build/release/TusTry build/tustry || exit 1; bash mac/bundle.sh tustry build/tustry 2>/dev/null
TUS=build/tustry.app/Contents/MacOS/tustry; MB8=8000000
random_file build/20m.bin 20000000; echo "20m $(sha build/20m.bin)"
serve() { start "t$1" node server/tus.mjs "$1" "out/tus$1"; wait_port "$1"; }
log() { grep -h -oE '"t":[0-9]+|"(tus|chaos)":"[^"]+"|"method":"[^"]+"|"from":"[0-9]+"|"status":[0-9]+|"offset":"[0-9]+"|"sha":"[^"]+"|"name":"[^"]+"|"bytes":[0-9]+|"sent":[0-9]+' "$@" | awk '/"t":/ { if (line) print line; line = $0; next } { line = line " " $0 } END { print line }' | sort | grep -v listening | awk '{ split($1, a, ":"); if (!began) began = a[2]; printf "%7.2f ", (a[2] - began) / 1000; $1 = ""; print }' | sed -E 's/"//g'; }
kept() { ls "out/tus$1" | grep -vc json | awk '{printf "  服务器上 %s 份：", $1}'; for name in $(ls "out/tus$1" | grep -v json); do printf '%s(%s) ' "$(sha "out/tus$1/$name")" "$(stat -f %z "out/tus$1/$name")"; done | head -c 600; echo; }

cut() { title "T1 第一段送到 3 MB 断一次，之后网络一直是好的（TUSKit 自己处理，应用不插手）"; serve 8501; start c8501 node tools/chaos.mjs 8502 8501 '{"rate":20000000,"cuts":[3000000]}'; wait_port 8502
  limit 40 $TUS http://127.0.0.1:8502/files build/s-cut $MB8 fg 30 build/20m.bin; log out/t8501.log out/c8501.log; kept 8501
  echo "-- 应用一秒后叫它重试："; RETRY=1 limit 40 $TUS http://127.0.0.1:8502/files build/s-cut $MB8 fg 30 | tail -3; kept 8501; }
server() { title "T2 kill -9 服务器，4 秒后再起（应用不插手）"; serve 8511; start c8511 node tools/chaos.mjs 8512 8511 '{"rate":10000000}'; wait_port 8512
  (sleep 1.3; kill -9 $PID_t8511; sleep 4; exec node server/tus.mjs 8511 out/tus8511 > out/t8511b.log 2>&1) & later=$!
  limit 30 $TUS http://127.0.0.1:8512/files build/s-server $MB8 fg 20 build/20m.bin; sleep 5; echo "-- 应用重开："; RETRY=1 limit 30 $TUS http://127.0.0.1:8512/files build/s-server $MB8 fg 20 | tail -4; log out/t8511.log out/t8511b.log; kept 8511; kill -9 $later; }
app() { title "T3 kill -9 应用，重开"; serve 8521; start c8521 node tools/chaos.mjs 8522 8521 '{"rate":10000000}'; wait_port 8522
  QUIET=1 $TUS http://127.0.0.1:8522/files build/s-app $MB8 fg 30 build/20m.bin & app=$!; sleep 1.6; kill -9 $app; RETRY=1 limit 40 $TUS http://127.0.0.1:8522/files build/s-app $MB8 fg 30; log out/t8521.log; kept 8521; }
twice() { title "T4 同一个文件放两次"; serve 8531; cp build/20m.bin build/again.bin; QUIET=1 limit 30 $TUS http://127.0.0.1:8531/files build/s-twice $MB8 fg 20 build/20m.bin build/again.bin; kept 8531; }
changed() { title "T5 传到一半杀掉应用，文件被改了（大小不变），重开"; serve 8541; start c8541 node tools/chaos.mjs 8542 8541 '{"rate":10000000}'; wait_port 8542; cp build/20m.bin build/tus-edit.bin
  QUIET=1 $TUS http://127.0.0.1:8542/files build/s-edit $MB8 fg 30 build/tus-edit.bin & app=$!; sleep 1.4; kill -9 $app; before=$(sha build/tus-edit.bin)
  printf CHANGED | dd of=build/tus-edit.bin bs=1 seek=100 conv=notrunc 2>/dev/null; printf CHANGED | dd of=build/tus-edit.bin bs=1 seek=19000000 conv=notrunc 2>/dev/null
  echo "  改之前 $before 改之后 $(sha build/tus-edit.bin)"; RETRY=1 limit 40 $TUS http://127.0.0.1:8542/files build/s-edit $MB8 fg 30 | tail -2; kept 8541; }
same() { title "T6 两个文件夹里同名的两个文件，送到一半杀掉应用，重开"; serve 8551; start c8551 node tools/chaos.mjs 8552 8551 '{"rate":5000000}'; wait_port 8552; mkdir -p build/one build/two; head -c 9000000 /dev/urandom > build/one/scan.pdf; head -c 9000000 /dev/urandom > build/two/scan.pdf
  echo "  原来是 $(sha build/one/scan.pdf) 和 $(sha build/two/scan.pdf)"; QUIET=1 $TUS http://127.0.0.1:8552/files build/s-same 2000000 fg 30 build/one/scan.pdf build/two/scan.pdf & app=$!; sleep 1.5; ls build/s-same | grep plist | sed 's/^/  记事文件：/'; kill -9 $app
  RETRY=1 limit 40 $TUS http://127.0.0.1:8552/files build/s-same 2000000 fg 25; kept 8551; }
forty() { title "T7 四十个一起放，一个读不了，一路断线；应用自己补重试"; serve 8561; start c8561 node tools/chaos.mjs 8562 8561 '{"every":[200000,3000000],"rate":40000000}'; wait_port 8562; mkdir -p build/tus40; for n in $(seq 40); do head -c $((RANDOM * 40 + 1000)) /dev/urandom > build/tus40/shot$n.png; done; chmod 000 build/tus40/shot7.png
  RETRY=1 limit 55 $TUS http://127.0.0.1:8562/files build/s-forty $MB8 fg 45 build/tus40/* > out/tus-forty.txt; grep -vE '%|开始|送到' out/tus-forty.txt | cut -c1-200 | sort | uniq -c | sort -rn | head -8; echo "  断了 $(grep -c '"cut"' out/c8561.log) 次；服务器收齐 $(grep -c '"stored"' out/t8561.log) 个，一共 $(ls out/tus8561 | grep -vc json) 份"; chmod 644 build/tus40/shot7.png
  for f in build/tus40/*; do sha "$f"; done | sort > out/want.txt; for f in $(ls out/tus8561 | grep -v json); do sha "out/tus8561/$f"; done | sort > out/have.txt; echo "  内容对得上的 $(comm -12 out/want.txt out/have.txt | uniq | wc -l)"; }
lost() { title "T8 建立上传的那句回答丢了（只丢第一句）"; serve 8571; start c8571 node tools/lose-first.mjs 8572 8571; wait_port 8572; RETRY=1 QUIET=1 limit 30 $TUS http://127.0.0.1:8572/files build/s-lost $MB8 fg 20 build/20m.bin; log out/t8571.log | grep -E 'POST|stored'; kept 8571; }
bg() { title "T9 后台会话：交出去 1 秒就退出（每段 8 MB，一共 20 MB），20 秒后重开"; serve 8581; start c8581 node tools/chaos.mjs 8582 8581 '{"rate":10000000}'; wait_port 8582; name="tus-$RANDOM$RANDOM"
  LEAVE=1 limit 20 $TUS http://127.0.0.1:8582/files build/s-bg $MB8 "$name" 30 build/20m.bin; sleep 15; echo "-- 应用不在的 15 秒里："; log out/t8581.log; kept 8581
  echo "-- 重开："; RETRY=1 limit 30 $TUS http://127.0.0.1:8582/files build/s-bg $MB8 "$name" 20; kept 8581; }

for part in "$@"; do (trap stop_all EXIT; $part) > "out/result-$part.txt" 2>&1 & done
for job in $(jobs -p); do wait "$job"; done
for part in "$@"; do cat "out/result-$part.txt"; done | grep -v 'Killed: 9'
