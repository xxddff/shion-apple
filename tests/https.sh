#!/bin/bash
# 真的反向代理（Caddy）加 HTTPS、HTTP/2：自己那套、系统自带的，各断几次、各停一次服务器
source "$(dirname "$0")/lib.sh"
[ -d node_modules ] || npm ci --no-audit --no-fund 2>&1 | tail -1
[ -x build/own ] || xcrun swiftc -swift-version 6 -O -o build/own mac/Uploader.swift mac/own.swift || exit 1
[ -x build/native-cli ] || xcrun swiftc -swift-version 6 -O -o build/native-cli mac/native.swift || exit 1
random_file build/20m.bin 20000000; random_file build/64m.bin 64000000
mkdir -p build/caddy; [ -x build/caddy/caddy ] || ( cd build/caddy && base=https://github.com/caddyserver/caddy/releases/download/v2.11.9 && curl -sSLO $base/caddy_2.11.9_mac_arm64.tar.gz && curl -sSLO $base/caddy_2.11.9_checksums.txt \
  && grep ' caddy_2.11.9_mac_arm64.tar.gz$' caddy_2.11.9_checksums.txt | shasum -a 512 -c - && tar xzf caddy_2.11.9_mac_arm64.tar.gz caddy ) || exit 1
export XDG_DATA_HOME=$PWD/build/caddy/data XDG_CONFIG_HOME=$PWD/build/caddy/config
cat > build/caddy/Caddyfile <<C
{
  admin off
  skip_install_trust
  auto_https disable_redirects
  servers {
    protocols h1 h2
  }
}
https://localhost:9443 {
  tls internal
  log {
    output file $PWD/out/caddy-own.log
    format json
  }
  reverse_proxy 127.0.0.1:8601
}
https://localhost:9444 {
  tls internal
  log {
    output file $PWD/out/caddy-native.log
    format json
  }
  reverse_proxy 127.0.0.1:8602
}
C
start own node server/own-main.ts 8601 out/own8601; start native node server/native-main.ts 8602 out/store8602; wait_port 8601; wait_port 8602
start caddy build/caddy/caddy run --config build/caddy/Caddyfile --adapter caddyfile; wait_port 9443 && wait_port 9444 || { tail -2 out/caddy.log; exit 1; }; sleep 1
root=$(find build/caddy/data -name root.crt | head -1); export NODE_EXTRA_CA_CERTS=$PWD/$root
[ "$(uname)" != Darwin ] || sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "$root" || exit 1
start c1 node tools/chaos.mjs 9543 9443 '{"rate":8000000,"cuts":[3000000,2000000,4000000]}'; start c2 node tools/chaos.mjs 9544 9444 '{"rate":20000000,"cuts":[15000000,10000000]}'; wait_port 9543; wait_port 9544
protocols() { node -e 'const c = {}; for (const l of require("fs").readFileSync(process.argv[1], "utf8").trim().split("\n")) { const o = JSON.parse(l), k = `${o.request.proto} ${o.request.method} ${o.status}`; c[k] = (c[k] ?? 0) + 1 } console.log(" ", JSON.stringify(c))' "$1"; }

title "自己那套：HTTPS，断三次，中间停 3 秒服务器"
build/own add build/q-https build/20m.bin
QUIET=1 limit 50 build/own run build/q-https https://localhost:9543/files & app=$!; sleep 1.2; kill -9 $PID_own; echo "  杀掉服务器"; sleep 3; start own2 node server/own-main.ts 8601 out/own8601; wait $app
echo "  断了 $(grep -c '"cut"' out/c1.log) 次"; for f in out/own8601/*; do echo "  $(bytes "$f") 字节，$([ "$(digest "$f")" = "$(basename "$f")" ] && echo 对得上 || echo 对不上)"; done; protocols out/caddy-own.log

title "自己那套：四十个小文件一起，HTTP/2"
mkdir -p build/h40; for n in $(seq 40); do head -c $((RANDOM * 40 + 1000)) /dev/urandom > build/h40/shot$n.png; done
before=$(ls out/own8601 | wc -l); build/own add build/q-h40 build/h40/*; QUIET=1 limit 30 build/own run build/q-h40 https://localhost:9443/files; echo "  服务器多了 $(($(ls out/own8601 | wc -l) - before)) 个"

title "系统自带的：HTTPS，断两次"
DIGEST=$(digest build/64m.bin) limit 40 build/native-cli up https://localhost:9544/files build/64m.bin build/h.resume | grep -v 已发; echo "  断了 $(grep -c '"cut"' out/c2.log) 次；原文件 $(sha build/64m.bin)，服务器上 $(ls out/store8602 | grep -v '\.' | command cut -c1-16)"; protocols out/caddy-native.log

title "系统自带的：HTTPS，中间停 4 秒服务器（代理回 502）"
start c3 node tools/chaos.mjs 9545 9444 '{"rate":20000000}'; wait_port 9545
(sleep 1.5; kill -9 $PID_native; sleep 4; exec node server/native-main.ts 8602 out/store8602 > out/native2.log 2>&1) & later=$!
head -c 40000000 /dev/urandom > build/40m.bin; DIGEST=$(digest build/40m.bin) limit 40 build/native-cli up https://localhost:9545/files build/40m.bin build/h2.resume | grep -v 已发; ls -l build/h2.resume 2>&1 | tail -1; sleep 5; kill -9 $later
