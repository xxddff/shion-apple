#!/bin/bash
# 把网断开，跑一条命令，再接上。用法：offline.sh <命令…>
set -uo pipefail
networksetup -listallnetworkservices
service=$(networksetup -listallnetworkservices | tail -n +2 | grep -v '^\*' | head -1)
( sleep 90; sudo networksetup -setnetworkserviceenabled "$service" on ) > /dev/null 2>&1 &      # 万一卡住，也接得回来
sudo networksetup -setnetworkserviceenabled "$service" off; sleep 3
curl -sS -m 5 -o /dev/null https://www.apple.com && echo "网还通着" || echo "网断了"
LIMIT=60 "$@"
sudo networksetup -setnetworkserviceenabled "$service" on
for _ in $(seq 30); do curl -s -m 3 -o /dev/null https://www.apple.com && break; sleep 1; done; echo "网接上了"
