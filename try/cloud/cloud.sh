#!/bin/bash
# 云盘里还没下载的文件：盯着的时候会不会替用户下载；别处改了、下载回来，几样标记变成什么。
set -uo pipefail; source "$(dirname "$0")/../tools.sh"; build; watch_tcc
say "做一个假云盘"; bash "$here/cloud/build.sh" || exit 0
box=$HOME/Library/Containers/org.example.cloud.ext/Data; mkdir -p "$box"
now=$(date +%s)
remote() {                                                                     # remote <甲的内容> <甲哪时候写的> <版本>
  cat > "$box/server.json" <<J
[{"id":"d","name":"论文","written":$((now - 90000)),"created":$((now - 90000)),"version":1},
 {"id":"a","parent":"d","name":"甲.txt","text":"$1","written":$2,"created":$((now - 80000)),"version":$3},
 {"id":"b","parent":"d","name":"乙.txt","text":"乙的内容","written":$((now - 80000)),"created":$((now - 80000)),"version":1},
 {"id":"n","parent":"d","name":"没有创建时间.txt","text":"$1","written":$2,"version":$3},
 {"id":"s","parent":"d","name":"子文件夹","written":$((now - 90000)),"created":$((now - 90000)),"version":1},
 {"id":"c","parent":"s","name":"丙.txt","text":"丙的内容","written":$((now - 80000)),"created":$((now - 80000)),"version":1}]
J
}
cloud() { : > "$W/cloud.log"; open -n /Applications/Cloud.app --args "$W/cloud.log" "$@"; for _ in $(seq 30); do [ -s "$W/cloud.log" ] && break; sleep 1; done; cat "$W/cloud.log"; }
marks() { stat -f '  %N 编号 %i 创建 %SB 改动 %Sm 状态 %Sc 标志 %Xf 块 %b' -t '%H:%M:%S' "$root/论文"/*; mdls -raw -name kMDItemDateAdded "$root/论文/甲.txt" 2>/dev/null; echo; }
fetched() { echo "  扩展记下的下载："; sed 's/^/    /' "$box/fetched.log" 2>/dev/null; }
remote 甲的内容 $((now - 80000)) 1
cloud add; root=$(sed -n 's/^加好了：//p' "$W/cloud.log"); [ -d "$root" ] || { ls -la ~/Library/CloudStorage; log show --last 1m --style compact --predicate 'process == "fileproviderd" OR process == "pkd"' 2>/dev/null | grep -i -E 'cloud|error' | tail -20; exit 0; }
sleep 3; ls -lO "$root" "$root/论文"; marks; fetched
say "用正式的代码盯着它：不该有下载"
launch cloud --path "$root/论文"; prompts allow 6; show cloud; tcc cloud; ls -lO "$root/论文" "$root/论文/子文件夹"; fetched
say "用户自己打开了甲和没有创建时间的那份"; cat "$root/论文/甲.txt" "$root/论文/没有创建时间.txt"; echo; sleep 8; show cloud; marks; fetched
say "别的电脑上改了这两份（十分钟前写的）"; remote 甲在别处改过了 $((now - 600)) 2; cloud signal; sleep 12; show cloud; marks; fetched
say "用户再打开一次"; cat "$root/论文/甲.txt" "$root/论文/没有创建时间.txt"; echo; sleep 8; show cloud; marks; fetched
say "在这台上改甲"; echo 在这台上改的 > "$root/论文/甲.txt"; sleep 8; show cloud; marks
say "移除下载"; cloud evict a; sleep 6; show cloud; marks; quit cloud
say "对照：不关掉那个开关，直接读一份没下载的"; cat "$root/论文/乙.txt"; echo; fetched
cloud remove; cp "$W"/*.log "$OUT/"; exit 0
