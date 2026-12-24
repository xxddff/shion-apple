# 输入框里有光标的时候，用鼠标点每一个菜单：点不点得开，选不选得上，字还在不在。KINDS 里几份 App 各走一遍
edge() { local x y w h; read -r x y w h <<< "$(ax frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; case $2 in 左) x=$((x + 4));; 右) x=$((x + w - 4));; *) x=$((x + w / 2));; esac; hand click $x $((y + h / 2)); sleep "${3:-0.8}"; }
items() { local n; n=$(ax menus | grep -c '｜'); [ "$n" = 0 ] && [ "$(popped)" -gt 0 ] && n=1; echo "$n"; }
keys() { sys "keystroke \"$1\"" > /dev/null; }
at() { ax focused | cut -c1-60; }
item() { "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy name_ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
now_is() { ax tree | grep "$1" | head -1 | grep -oE '(Title|Description)=[^@]*' | cut -c1-70 | tr '\n' ' '; echo; }
try() { # try <标识> <点哪里>：点一次，说开没开
  edge "$1" "$2" || return; local n; n=$(items); echo "  ${1#shion.} 点${2}：$([ "$n" -gt 0 ] && echo "开了，$n 项" || echo '没开')"; [ "$n" -gt 0 ] && { hand key 53; sleep 0.5; }
}
for kind in plain; do use $kind; say "【${kind}】"
  fresh; start; size 1080 735; echo "- 刚打开，没碰过输入框（焦点 $(at)）"; for id in model attach; do try shion.desk.composer.$id 中; done
  echo "- 点一下输入框，打三个字"; click role:AXTextArea 0.4; keys "abc"; sleep 0.4; echo "  焦点 $(at)"; for id in model attach; do try shion.desk.composer.$id 左; try shion.desk.composer.$id 中; try shion.desk.composer.$id 右; done
  echo "- 真的选一个模型"; edge shion.desk.composer.model 中; [ "$(items)" -gt 0 ] && item 1; now_is composer.model; echo "  输入框里「$(ax value role:AXTextArea)」，焦点 $(at)"; shot "menus-$kind-1"
  echo "- 选好以后接着打字，再选强度"; click role:AXTextArea 0.3; keys "de"; sleep 0.3; for at_ in 左 中 右; do try shion.desk.composer.effort $at_; done; edge shion.desk.composer.effort 中; [ "$(items)" -gt 0 ] && item 1; now_is composer.effort; echo "  输入框里「$(ax value role:AXTextArea)」"
  echo "- 按住不放拖到第二项再松手"; click role:AXTextArea 0.3; read -r x y w h <<< "$(ax frame shion.desk.composer.model)"; hand drag $((x + w / 2)) $((y + h / 2)) $((x + w / 2)) $((y + h + 40)) 500; sleep 0.6; now_is composer.model; [ "$(popped)" -gt 0 ] && hand key 53
  echo "- 换个 App 再回来，第一下就点菜单"; to_finder; edge shion.desk.composer.model 中; echo "  开了 $(items) 项，前台 $(front)"; full "menus-$kind-4-from-finder"; hand key 53; sleep 0.4; to_app
  echo "- 加号里选“附加文件”"; click role:AXTextArea 0.3; edge shion.desk.composer.attach 中; full "menus-$kind-5-attach"; [ "$(items)" -gt 0 ] && item 0 && sleep 0.8; echo "  选文件的窗口：$(ax tree | grep -c 'Sheet')"; full "menus-$kind-2-files"; hand key 53; sleep 0.8
  echo "- 她在答的时候的 ▾"; ctl 'words=200&gap=0.1'; click role:AXTextArea 0.3; hand key 36; sleep 1.6; keys "wait"; sleep 0.6; echo "  焦点 $(at)"; for at_ in 左 中 右; do try shion.desk.composer.steerMenu $at_; done; edge shion.desk.composer.steerMenu 中; full "menus-$kind-3-steer"; [ "$(items)" -gt 0 ] && item 1; sleep 0.6; grep 收到提问 "$OUT/standin.log" | tail -1; echo "  选了“排在后面发”，输入框里「$(ax value role:AXTextArea)」"; ctl 'words=12&gap=0.05'
  echo "- 速问的加号"; hand key 49 alt; sleep 1.3; export WIN=quick; keys "abc"; sleep 0.3; echo "  焦点 $(at)"; for at_ in 左 中 右; do try shion.quick.attach $at_; done; unset WIN; hand key 53; sleep 0.3
done
