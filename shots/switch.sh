# 拼到一半换讨论：拼音落在哪一段，另一段的草稿还在不在，撤销会不会串过去
keys() { sys "keystroke \"$1\"" > /dev/null; }
val() { echo "  $1：「$(ax value role:AXTextArea)」"; }
choose_model() { click shion.desk.composer.model 1; "$tools/ax" item "$pid" "$1" > "$T/item"; read -r ix iy _ < "$T/item"; hand click "$ix" "$iy"; sleep 0.8; }
nihao() { "$tools/ime" com.apple.inputmethod.SCIM com.apple.inputmethod.SCIM.ITABC > /dev/null; to_finder; to_app; click role:AXTextArea 0.5; hand key 119; for k in 45 34 4 0 31; do hand key $k; sleep 0.05; done; sleep 0.5; }
abc() { "$tools/ime" com.apple.keylayout.ABC > /dev/null; to_finder; to_app; }
for kind in ${KINDS:-plain}; do use $kind; say "【${kind}】拼到一半换讨论"; ctl 'words=3&think=0.2&queue=0.1'
  fresh; start; size 1080 735; choose_model 0; click role:AXTextArea 0.3; keys "first"; hand key 36; sleep 2; hand key 45 cmd; sleep 0.8; click role:AXTextArea 0.3; keys "second"; hand key 36; sleep 2
  ids=($(ax tree | grep -o 'shion.sidebar.talk.[0-9A-Za-z-]*' | awk '!seen[$0]++' | head -2)); b=${ids[0]} a=${ids[1]}
  click role:AXTextArea 0.3; keys "for B"; sleep 0.8; val "乙的草稿"; click "$a" 1; click role:AXTextArea 0.3; keys "for A"; sleep 0.8; val "甲的草稿"
  nihao; val "在甲里拼 nihao，没选字"; shot "switch-$kind-1"; click "$b" 1; val "点到乙"; shot "switch-$kind-2"; hand key 49; sleep 0.8; val "在乙里按空格"; shot "switch-$kind-3"; hand key 53; sleep 0.3; abc
  click "$a" 1; val "回到甲"; click "$b" 1; val "再到乙"; click role:AXTextArea 0.3; hand key 6 cmd; sleep 0.5; val "在乙里按 ⌘Z"; hand key 6 cmd; sleep 0.5; val "再按一次 ⌘Z"; click "$a" 1; val "甲"; start; val "重开以后看着的这段"
  echo "- 焦点还在输入框：$(ax focused | cut -c1-24)"
done
