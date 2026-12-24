#!/bin/bash
# 断着网要识别资源；网回来以后不再开口，看系统自己会不会接着下；再试下到一半断网。用法：offline.sh <probe>
set -uo pipefail
probe=$1
service=$(networksetup -listallnetworkservices | tail -n +2 | grep -v '^\*' | head -1)
net() { sudo networksetup -setnetworkserviceenabled "$service" "$1"; }
back() { net on; for _ in $(seq 30); do curl -s -m 3 -o /dev/null https://www.apple.com && break; sleep 1; done; echo "网接上了"; }
( sleep 200; net on ) > /dev/null 2>&1 &                            # 万一卡住，也接得回来
echo "== 断着网要"; net off; sleep 3
curl -sS -m 5 -o /dev/null https://www.apple.com && echo "网还通着" || echo "网断了"
LIMIT=40 "$probe" assets dictation ja_JP
back
echo "== 不再开口，等着看"; for _ in 1 2 3 4 5 6; do sleep 10; "$probe" env | grep 'dictation	installed'; done
echo "== 下到一半断网"; ( sleep 6; net off; sleep 12; net on ) & LIMIT=150 "$probe" assets dictation zh_CN; back
