# 听写：各种样子、边听边改、拼音、发送、换讨论、速问。说什么由 defaults 里的剧本定，不开麦克风
use "${KIND:-plain}"
script() { defaults write org.shion.reborn.mac try-dictation -string "$1"; }
mic() { click shion.desk.composer.dictate "${1:-1}"; }
val() { echo "  ${1:-输入框里}：「$(ax value role:AXTextArea)」；听写 $(ax value shion.desk.composer.dictate)"; }
keys() { sys "keystroke \"$1\"" > /dev/null; }
choose_model() { click shion.desk.composer.model 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
qx() { WIN=quick ax "$@"; }
qclick() { local x y w h; read -r x y w h <<< "$(qx frame "$1")"; [ -n "${x:-}" ] || { echo "  没找到 $1"; return 1; }; hand click $((x + w / 2)) $((y + h / 2)); sleep "${2:-0.6}"; }
zh_long="先说一下整体的安排。这个月底之前要把申请书的第三章改完，重点是方法那一节，山田老师上次说样本量的依据没有写清楚，要补一段说明，再把图二和图三的顺序换过来。"
ja_long="まず全体の予定から話します。今月末までに申請書の第三章を直します。特に方法のところで、山田先生から標本数の根拠が書かれていないと言われたので、説明を一段落足します。"
en_long="Let me start with the overall plan. Chapter three has to be finished by the end of this month, especially the methods section, because Professor Yamada said the reason for the sample size was missing."

say "一、样子"
for round in "zh-Hans light 1080 735" "zh-Hans dark 780 540" "ja light 780 540" "en dark 780 540"; do
  read -r TONGUE shade w h <<< "$round"; look "$shade"; tag=$TONGUE-$shade
  case $TONGUE in zh-Hans) one="明天下午三点和田中开会。" two="我想先把预算定下来" long=$zh_long;; ja) one="明日の三時に田中さんと会います。" two="まず予算を決めてから" long=$ja_long;; en) one="I have a meeting with Tanaka at three." two="I want to settle the budget first" long=$en_long;; esac
  fresh; start; size "$w" "$h"; click role:AXTextArea 0.3; shot "look-$tag-0-off"
  script $'200|listening|'; mic; shot "look-$tag-1-empty"; hand key 53; sleep 1
  script $'200|listening|\n200|pending|'"$one"$'\n400|settled|'"$one"$'\n200|pending|'"$two"; mic 1.6; shot "look-$tag-2-both"; val "说到一半"; hand key 53; sleep 0.9; val "按 Esc 之后"; shot "look-$tag-3-stopped"
  script $'200|listening|\n200|settled|'"$long"$'\n200|settled|'"$long"$'\n200|settled|'"$long"$'\n300|pending|'"$long"; mic 2; shot "look-$tag-4-long"; hand key 53; sleep 0.8; wipe
  script $'200|downloading|'; mic; shot "look-$tag-5-downloading"; click shion.desk.composer.dictationCancel 0.6; echo "  点取消以后：$(ax value shion.desk.composer.dictate)"
  script $'200|fail|microphone_denied'; mic; shot "look-$tag-6-denied"
done
TONGUE=zh-Hans; look light

say "二、没定的字落定时跳不跳"; fresh; start; size 1080 735; click role:AXTextArea 0.3; script $'200|listening|\n200|pending|明天下午三点和田中开会，然后把预算定下来\n2500|settled|明天下午三点和田中开会，然后把预算定下来'; mic 1.2; shot jump-1-pending; sleep 2; shot jump-2-settled; hand key 53; sleep 0.8; echo "  焦点 $(ax focused | cut -c1-90)"

say "三、边听边改前面的字"; fresh; start; size 1080 735; click role:AXTextArea 0.3; keys "first last"; hand key 123 alt; sleep 0.3
script $'200|listening|\n300|pending|明天开会\n2600|settled|明天开会。'; mic 1.2; keys "AA "; sleep 0.4; val "没定时在中间打了 AA"; shot edit-1; sleep 2; val "刚落定"; keys "BB "; sleep 0.4; val "接着打了 BB（应当紧跟在 AA 后面）"; shot edit-2; hand key 6 cmd; sleep 0.4; val "按一次 ⌘Z"; hand key 53; sleep 0.6

say "四、用拼音改字的时候，听写落定一句"; fresh; start; size 1080 735; "$tools/ime" com.apple.inputmethod.SCIM com.apple.inputmethod.SCIM.ITABC; to_finder; to_app; click role:AXTextArea 0.5
script $'200|listening|\n300|pending|明天开会\n2800|settled|明天开会。\n600|pending|带上电脑\n2500|settled|带上电脑。'; mic 1; for k in 45 34 4 0 31; do hand key $k; sleep 0.05; done; sleep 0.4; val "正在拼 nihao"; shot ime-1; sleep 2.2; val "落定一句，还在拼"; shot ime-2; hand key 49; sleep 0.8; val "选了字（两样都该在）"; shot ime-3; sleep 3; val "再落定一句"; hand key 53; sleep 0.6; val "停了"
"$tools/ime" com.apple.keylayout.ABC; to_finder; to_app

say "五、没停就按回车"; fresh; start; size 1080 735; ctl 'speed=0&queue=0.3&think=0.5&words=40&gap=0.15'; choose_model 0; click role:AXTextArea 0.3; script $'200|listening|\n300|settled|明天下午三点开会。\n300|pending|记得带上'; mic 1.5; hand key 36; sleep 1.5; shot send-1; val "发出以后"; grep 收到提问 "$OUT/standin.log" | tail -1
echo "- 她答的时候接着说，点插话"; script $'200|listening|\n300|pending|还有一件事'; mic 1.2; shot send-2-answering; ax tree | grep -oE 'composer\.(steer|send|stop)' | sort -u | tr '\n' ' '; echo; click shion.desk.composer.steer 1; grep 收到提问 "$OUT/standin.log" | tail -1; val "插话以后"; sleep 6

say "六、说到一半换讨论"; hand key 45 cmd; sleep 0.8; click role:AXTextArea 0.3; script $'200|listening|\n300|pending|这是新讨论的话\n9000|settled|这是新讨论的话。'; mic 1.2; side=$(ax tree | grep -o 'shion.sidebar.talk.[0-9a-z-]*' | head -1); click "$side" 1; val "换到旧讨论"; shot switch-1; hand key 45 cmd; sleep 1; val "回到新讨论"; shot switch-2; wipe

say "七、速问"; script $'200|listening|\n300|settled|随手记一句。\n300|pending|回头再看'; hand key 49 alt; sleep 1.5; qclick shion.quick.dictate 1.5; full quick-1; qval() { echo "  $1：「$(qx value role:AXTextArea)」；听写 $(qx value shion.quick.dictate)"; }; qval "说到一半"
hand key 53; sleep 0.8; qval "第一次 Esc"; hand key 53; sleep 0.8; qval "第二次 Esc（收起了就是空的）"; hand key 49 alt; sleep 1.2; qval "再呼出"; full quick-2
echo "- 说到一半用 ⌥空格 收起"; script $'200|listening|\n300|pending|收起前说的'; qclick shion.quick.dictate 1.2; hand key 49 alt; sleep 1; hand key 49 alt; sleep 1.2; qval "再呼出"; hand key 0 cmd; hand key 51; sleep 0.3
echo "- 主窗正听着，又在速问里开"; hand key 53; sleep 0.6; to_app; click role:AXTextArea 0.3; script $'200|listening|\n600|pending|同一句话\n4000|settled|同一句话。'; mic 1; hand key 49 alt; sleep 1.2; qclick shion.quick.dictate 1; echo "  主窗 $(WIN=main ax value shion.desk.composer.dictate)，速问 $(qx value shion.quick.dictate)"; full quick-3-both; sleep 5; qval "速问里"; echo "  主窗里：「$(WIN=main ax value role:AXTextArea)」"
script ""
