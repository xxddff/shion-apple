# 一次贴三份，会不会少。每轮都从头开，贴下去以后隔一会儿数一次；末了看本机记下的草稿里有几份
use plain; three=("$things/大图 20MB.png" "$things/照片 4000.jpg" "$things/会议记录.txt")
round() { # round <说明> <model 先选模型 | none>
  fresh; start; size 1080 800
  [ "$2" = model ] && { click shion.desk.composer.model 1; "$tools/ax" item "$pid" 0 > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
  board files "${three[@]}"; echo "- $1：剪贴板里 $(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSPasteboard.generalPasteboard.pasteboardItems.count') 份"; click role:AXTextArea 0.4; hand key 9 cmd
  local line="" n; for _ in $(seq 14); do ax tree > "$T/tree"; n=$(grep -c 'composer\.attachment\.' "$T/tree"); grep -q 'composer.attaching' "$T/tree" && n="${n}…"; line="$line $n"; sleep 0.35; done; echo "  $line"
  python3 -I - "$data" <<'P'
import json, pathlib, sys
for f in pathlib.Path(sys.argv[1]).rglob("notes/*"):
    try: d = json.loads(f.read_bytes())
    except Exception: continue
    print("  记下的草稿", f.name[:8], [x.get("name") for x in (d.get("draft") or {}).get("files") or []])
P
  [ "$n" = 3 ] || shot "lost-$1"
}
ctl 'speed=2500000&queue=1.5&think=1.5&gap=0.15&unread='
for i in 1 2 3 4 5 6 7; do round "选过模型 $i" model; done
for i in 1 2 3; do round "没选模型 $i" none; done
