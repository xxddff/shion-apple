# 服务端没有模型、以前选过现在没了、又有了；窄窗里快捷键被占
use "${KIND:-plain}"; keys() { sys "keystroke \"$1\"" > /dev/null; }
choose_model() { click shion.desk.composer.model 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
say "一个模型也没有"; ctl models=none
for round in "zh-Hans light 1080 735" "ja light 780 540" "en dark 780 540"; do read -r TONGUE shade w h <<< "$round"; look "$shade"; fresh; start; size "$w" "$h"; shot "nomodel-$TONGUE-1"; click role:AXTextArea 0.3; keys "hello"; hand key 36; sleep 0.8; shot "nomodel-$TONGUE-2-sent"; done; TONGUE=zh-Hans; look light
echo "- 以前选过，后来没了"; ctl models=; fresh; start; size 1080 735; choose_model 1; quit; ctl models=none; start; size 1080 735; shot nomodel-3-had-one; ctl models=; quit; start; size 1080 735; shot nomodel-4-back; echo "  又有了以后：$(ax tree | grep 'composer.model' | head -1 | grep -oE '(Title|Description)=[^@]*' | cut -c1-60 | tr '\n' ' ')"
