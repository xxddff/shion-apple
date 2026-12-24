#!/bin/bash
# 云盘里还没下载的文件：盯着的时候会不会替用户下载；别处改了、下载回来，几样标记变成什么。
set -uo pipefail; source "$(dirname "$0")/../tools.sh"; build; watch_tcc
say "做一个假云盘"; bash "$here/cloud/build.sh" || exit 0
/usr/bin/log stream --style compact --info --predicate 'subsystem == "org.example.cloud" OR process == "fileproviderd" OR process == "CloudExt" OR (process == "kernel" AND eventMessage CONTAINS "CloudExt")' > "$OUT/cloud-system.log" 2>&1 & sleep 2
box=/private/tmp/cloud; mkdir -p "$box"; chmod 777 "$box"; now=$(date +%s)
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
run() { local app=$1; shift; : > "$W/host.log"; open -n "/Applications/$app.app" --args "$W/host.log" "$@"; for _ in $(seq 40); do grep -q '^完$' "$W/host.log" && break; sleep 0.5; done; grep -v '^完$' "$W/host.log"; }
host() { run Cloud "$@"; }; user() { run Reader "$@" | grep -v 开关; }
fetched() { echo "  真的下载过：$(cut -d' ' -f2- "$box/fetched.log" 2>/dev/null | grep 下载 | tr '\n' '；')"; }
remote 甲的内容 $((now - 80000)) 1
host add; root=$(sed -n 's/^加好了：//p' "$W/host.log"); dir=$root/论文
say "新的云盘要用户在访达里点一下才启用"; open "$root"; sleep 4; screencapture -x "$OUT/cloud-1.png"; osascript -l JavaScript "$here/press.js" Finder 'Enable|Turn On|Sync|Allow' 2>&1 | tail -30; sleep 4; screencapture -x "$OUT/cloud-2.png"; prompts allow 3
say "用户在访达里点开这个文件夹"; user list "$root"; user list "$dir"; fetched
[ -n "$(grep 甲 "$W/host.log")" ] || { grep -E '‼️|❌' "$OUT/cloud-system.log" | tail -6 | cut -c1-300; host remove; exit 0; }
say "对照：没人盯着，用户打开乙"; user read "$dir/乙.txt"; user list "$dir"; fetched
say "用正式的代码盯着它：不该有下载"; launch cloud --path "$dir"; sleep 7; show cloud; fetched
say "盯着的时候，用户打开甲和没有创建时间的那份"; user read "$dir/甲.txt"; user read "$dir/没有创建时间.txt"; sleep 6; show cloud | tail -3; user list "$dir"; fetched
say "别的电脑上改了这两份（十分钟前写的）"; remote 甲在别处改过了 $((now - 600)) 2; host signal; sleep 12; show cloud | tail -3; user list "$dir"; fetched
say "用户再打开一次"; user read "$dir/甲.txt"; user read "$dir/没有创建时间.txt"; sleep 6; show cloud | tail -3; user list "$dir"; fetched
say "移除下载"; host evict a; sleep 6; show cloud | tail -2; user list "$dir"
say "用户点开了子文件夹，再打开里面的丙"; user list "$dir/子文件夹"; sleep 5; show cloud | tail -2; user read "$dir/子文件夹/丙.txt"; sleep 6; show cloud | tail -2; fetched; quit cloud
host remove; cp "$W"/*.log "$OUT/"; exit 0
