# 第一天：配对页按回车、服务端没开、菜单整颗能点、没有模型、快捷键被占
use "${KIND:-plain}"
edge() { # edge <标识> <左|中|右> [等几秒]：点在这颗胶囊的边上
  local x y w h; read -r x y w h <<< "$(ax frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }
  case $2 in 左) hand click $((x + 4)) $((y + h / 2));; 右) hand click $((x + w - 4)) $((y + h / 2));; *) hand click $((x + w / 2)) $((y + h / 2));; esac; sleep "${3:-0.8}"
}
items() { ax menus | grep -c '｜'; }
tryedge() { edge "$1" "$2" || return; echo "  $1 点${2}边：$(items) 项"; [ "$(items)" -gt 0 ] && hand key 53; sleep 0.5; }
film() { # film <名字> <几张>：连着拍左下角那颗连接状态（它的字，辅助功能里读不到），看闪不闪
  local x y w h i a; read -r x y w h <<< "$(ax frame shion.sidebar.pairingStatus)"; [ -n "${x:-}" ] || { echo "  没找到连接状态"; return; }; a=$(ms)
  for i in $(seq -w "$2"); do screencapture -x -R "$x,$y,$w,$h" "$OUT/film-$1-$i.png"; done; echo "  拍了 $2 张，一共 $(($(ms) - a)) 毫秒"
}
met() { local n=$1 i; for i in $(seq 40); do [ "$(grep -c 连上了 "$OUT/standin.log")" -gt "$n" ] && break; sleep 0.25; done; }     # 等它再连上一次
serve() { case $1 in off) pkill -f 'standin.py 8790'; sleep 0.2;; on) nohup python3 shots/standin.py 8790 >> "$OUT/standin.log" 2>&1 & for _ in $(seq 40); do curl -s -o /dev/null http://127.0.0.1:8790/log && break; sleep 0.05; done;; esac; }
keys() { sys "keystroke \"$1\"" > /dev/null; }
item() { "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy name_ < "$T/item"; echo "  选 ${name_:-}"; hand click "$ix" "$iy"; sleep 0.8; }

say "一、配对页"; unpair
for round in "zh-Hans light 1080 735" "ja dark 780 540" "en light 780 540"; do read -r TONGUE shade w h <<< "$round"; look "$shade"; fresh; start; size "$w" "$h"; [ "$w" = 1080 ] && shot pair-0; click shion.sidebar.pairingStatus 1.2 || click shion.desk.floatingPairing 1.2; shot "pair-$TONGUE-1"; click shion.pairing.address 0.3; hand key 0 cmd; keys "http://127.0.0.1:8790"; click shion.pairing.code 0.3; keys "ABCD-1234"; sleep 0.4; echo "  码的框里看到「$(ax value shion.pairing.code)」"; shot "pair-$TONGUE-2-filled"; hand key 36; sleep 2; shot "pair-$TONGUE-3-after"; done
grep 来配对 "$OUT/standin.log"; TONGUE=zh-Hans; look light
echo "- 什么都没填就按回车，再按 Esc"; fresh; start; size 1080 735; click shion.sidebar.pairingStatus 1.2; click shion.pairing.address 0.3; hand key 36; sleep 0.8; echo "  配对页还在：$(ax tree | grep -c 'shion.pairing.address')"; hand key 53; sleep 0.8; echo "  按 Esc 以后：$(ax tree | grep -c 'shion.pairing.address')"

say "二、服务端没开、闪断"; pair; serve off; fresh; WAIT=0 start; shot cold-1; film cold 24; shot cold-2; n=$(grep -c 连上了 "$OUT/standin.log"); serve on; met "$n"; sleep 0.6; shot cold-3-online
echo "- 断开不到一秒"; serve off; sleep 0.3; serve on; film blink 24
echo "- 一直不回来"; serve off; sleep 4; shot cold-4-offline; n=$(grep -c 连上了 "$OUT/standin.log"); serve on; met "$n"; sleep 0.6; shot cold-5-back

say "三、每颗胶囊的边上都点得开"; for w in "1080 735" "780 540"; do read -r a b <<< "$w"; fresh; start; size "$a" "$b"; echo "- $a 宽"; tryedge shion.desk.composer.model 左; tryedge shion.desk.composer.model 右; edge shion.desk.composer.model 右; item 0; echo "  现在是 $(ax tree | grep 'composer.model' | head -1 | grep -o 'Description=[^=]*' | cut -c1-60)"; tryedge shion.desk.composer.effort 左; tryedge shion.desk.composer.effort 右; edge shion.desk.composer.effort 右; item 2; tryedge shion.desk.composer.attach 左; tryedge shion.desk.composer.attach 右; shot "pills-$a"; done
echo "- 她在答的时候，▾"; ctl 'words=200&gap=0.1'; click role:AXTextArea 0.3; keys "go on"; hand key 36; sleep 1.5; click role:AXTextArea 0.3; keys "wait"; sleep 0.6; shot steer-1; ax tree | grep -E 'composer\.|MenuButton|PopUp' | sed 's/^ *//' | cut -c1-120; read -r x y w h <<< "$(ax frame shion.desk.composer.steer)"; hand click $((x + w + 9)) $((y + h / 2)); sleep 0.8; full steer-2; echo "  ▾ 旁边一点点下去：$(items) 项"; hand key 53
echo "- 速问的加号"; hand key 49 alt; sleep 1.3; export WIN=quick; tryedge shion.quick.attach 左; tryedge shion.quick.attach 右; unset WIN; hand key 53; ctl 'words=12&gap=0.05'

say "四、服务端没有模型"; ctl models=none; for round in "zh-Hans light 1080 735" "ja light 780 540" "en dark 780 540"; do read -r TONGUE shade w h <<< "$round"; look "$shade"; fresh; start; size "$w" "$h"; shot "nomodel-$TONGUE-1"; click role:AXTextArea 0.3; keys "hello"; hand key 36; sleep 0.8; shot "nomodel-$TONGUE-2-sent"; done; TONGUE=zh-Hans; look light
echo "- 选过模型以后，服务端的模型没了"; ctl models=; fresh; start; size 1080 735; edge shion.desk.composer.model 中; item 1; quit; ctl models=none; start; size 1080 735; shot nomodel-3-had-one; ctl models=

say "五、⌥空格 被别的程序占着"; "$tools/holdkey" 100 > "$T/hold.txt" & hold=$!; sleep 0.8; cat "$T/hold.txt"
for round in "zh-Hans light 1080 735" "zh-Hans light 780 540" "ja dark 1080 735" "en light 1080 735" "en dark 780 540"; do read -r TONGUE shade w h <<< "$round"; look "$shade"; fresh; start; size "$w" "$h"; shot "taken-$TONGUE-$w"; echo "  $TONGUE ${w}：$(ax frame shion.desk.composer.quickAskConflictHint)"; done
TONGUE=zh-Hans; look light; echo "- 点它"; click shion.desk.composer.quickAskConflictHint 1.2; shot taken-clicked; hand key 53; kill $hold
