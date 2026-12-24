# ⌥空格 被别的程序占着的时候，输入框旁边怎么说。先占住，再开 App
use "${KIND:-plain}"
say "⌥空格 被别的程序占着"; quit; "$tools/holdkey" 120 > "$T/hold.txt" & hold=$!; sleep 0.8; cat "$T/hold.txt"
for round in "zh-Hans light 1080 735" "zh-Hans light 780 540" "ja dark 1080 735" "en light 1080 735" "en dark 780 540"; do read -r TONGUE shade w h <<< "$round"; look "$shade"; fresh; start; size "$w" "$h"; shot "taken-$TONGUE-$w"; echo "  $TONGUE ${w}：$(ax frame shion.desk.composer.quickAskConflictHint)"; done
TONGUE=zh-Hans; look light; echo "- 点它"; click shion.desk.composer.quickAskConflictHint 1.2; shot taken-clicked; hand key 53; kill $hold
