# 各组共用的：布景、开 App、点、按键、截图。先设 OUT，再 source 进来。
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); cd "$here/.."; mkdir -p "$OUT"
T=$RUNNER_TEMP/try; mkdir -p "$T"; tools=$PWD/built/tools; things=$HOME/things
name=ShionReborn; app=/Applications/ShionReborn.app; data="$HOME/Library/Application Support/org.shion.reborn.mac"; pid=0
hand() { "$tools/hand" "$@"; }
ax() { "$tools/ax" "$1" "$pid" "${@:2}"; }
board() { "$tools/board" "$@"; }
ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }              # 现在是第几毫秒
say() { echo; echo "=== $(date +%T) $*"; }
sys() { osascript -e "tell application \"System Events\" to $1" 2>&1; }
in_app() { osascript -e "tell application \"System Events\" to tell process \"$name\" to $1" 2>&1; }
front() { sys 'get name of first process whose frontmost is true'; }
ctl() { curl -s "http://127.0.0.1:8790/ctl?$1" > /dev/null; }
use() { quit; rm -rf "$app"; tar -C /Applications -xzf "built/$1.tgz"; }           # 换成哪一份：plain 或 fixed
quit() { pkill -x $name; for _ in $(seq 25); do pgrep -xq $name || break; sleep 0.2; done; }
fresh() { quit; rm -rf "$data"; }
start() { # start [应用参数…]，语言放在 TONGUE 里
  quit; open -n "$app" --args -ApplePersistenceIgnoreState YES -NSTextInsertionPointBlinkPeriodOn 100000000 -NSTextInsertionPointBlinkPeriodOff 0 --shion-lang "${TONGUE:-zh-Hans}" "$@"
  for _ in $(seq 60); do pid=$(pgrep -nx $name) && [ -n "$(osascript -l JavaScript shots/window.js "$pid")" ] && break; sleep 0.25; done; sleep "${WAIT:-2.5}"
}
look() { osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ "$1" = dark ] && echo true || echo false)"; sleep 1; }
size() { in_app "set {position of window 1, size of window 1} to {{40, 40}, {$1, $2}}" > /dev/null; sleep 0.8; }
full() { screencapture -x -R 0,0,1512,982 "$OUT/$1.png"; }
shot() { # 主窗连同边上一圈
  local n x y w h; read -r n x y w h <<< "$(osascript -l JavaScript shots/window.js "$pid")"
  [ -n "${w:-}" ] && screencapture -x -R "$((x - 16)),$((y - 16)),$((w + 32)),$((h + 32))" "$OUT/$1.png" || full "$1"
}
click() { # click <标识> [等几秒]
  local x y w h; read -r x y w h <<< "$(ax frame "$1")"
  [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; hand click $((x + w / 2)) $((y + h / 2)); sleep "${2:-0.6}"
}
popped() { osascript -l JavaScript shots/windows.js | awk -F' [|] ' '$1 == 101 && $2 ~ /^Shion ?Reborn/' | wc -l | tr -d ' '; }     # 弹着几个菜单，看窗口，不靠辅助功能
words() { osascript -l JavaScript shots/words.js "$1" 2>&1; }
to_app() { osascript -e "tell application \"System Events\" to set frontmost of process \"$name\" to true"; sleep "${1:-0.8}"; }
to_finder() { open -a Finder; sleep 1.2; }
finder_copy() { # 在访达里真的选中、按 ⌘C
  open -R "$1"; sleep 2; hand key 8 cmd; sleep 0.8
}
wipe() { # 把草稿清空
  for _ in $(seq 20); do ax frame shion.desk.composer.removeAttachment.0 | grep -q . || break; ax press shion.desk.composer.removeAttachment.0 > /dev/null; sleep 0.2; done
  click role:AXTextArea 0.3; hand key 0 cmd; sleep 0.1; hand key 51; sleep 0.3
}
stage_all() {
  sw_vers -productVersion; bash shots/stage.sh; python3 shots/things.py "$things"
  nohup python3 shots/standin.py 8790 > "$OUT/standin.log" 2>&1 &
  for _ in $(seq 40); do curl -s -o /dev/null http://127.0.0.1:8790/log && break; sleep 0.25; done
}
pair() { # 不走配对那一页：试的这份 App 从 defaults 里读凭据
  defaults write org.shion.reborn.mac try-pairing -string '{"address":"http://127.0.0.1:8790","token":"stand-in","headers":{}}' && echo "配好了"
}
unpair() { defaults write org.shion.reborn.mac try-pairing -string ''; }
