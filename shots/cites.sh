# 回答里的出处：样子、点小标、长回答里点上面的、打开原件、复制、速问
detail() { ax tree | grep -E 'sourceDetail|sourceQuote|sourceError|sourceOpen' | sed 's/^ *//' | cut -c1-200 | head -8; echo "  Shion 的窗口：$(osascript -l JavaScript shots/windows.js | grep ShionReborn | cut -c1-120 | tr '\n' ';')"; }
badge() { # badge：第一段是“人数”加一个小标，算出它在哪，点下去
  local x y w h; read -r x y w h <<< "$("$tools/ax" find "$pid" '人数' | grep StaticText | head -1 | sed 's/.*@\([-0-9]*\),\([-0-9]*\) \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/')"
  echo "  “人数[1]”在 ${x:-?},${y:-?} ${w:-?}x${h:-?}"; [ -n "${x:-}" ] && hand click $((x + 41)) $((y + h / 2)); sleep 1.2
}
use plain; python3 shots/samples.py "$T/samples" > /dev/null; python3 shots/citesamples.py "$T/samples"
say "一、样子"
for round in "zh-Hans light cites-short 1080 930" "zh-Hans dark cites-short 1080 930" "ja light cites-short 803 760" "en dark cites-short 803 760" "zh-Hans light cites-running 1080 735" "zh-Hans light cites-long 1080 930"; do
  read -r TONGUE shade sample w h <<< "$round"; look "$shade"; start --shion-sample "$T/samples/$sample.jsonl"; size "$w" "$h"; shot "look-$sample-$TONGUE-$shade-$w"
done; ax tree > "$OUT/tree-long.txt"; TONGUE=zh-Hans; look light

say "二、短回答：点正文里的小标"; start --shion-sample "$T/samples/cites-short.jsonl"; size 1080 930; ax tree > "$OUT/tree-short.txt"; badge; shot click-short; detail; hand key 53; sleep 0.6; echo "按 Esc 之后："; detail
say "二半、窗口矮一点，正文和底下那排不在一屏"; size 1080 560; osascript -l JavaScript shots/scroll.js 700 300 3 20; sleep 1; shot click-low-0; badge; shot click-low-1; detail; hand key 53; sleep 0.5
say "三、长回答：滚到最上面，点第一个小标"; start --shion-sample "$T/samples/cites-long.jsonl"; size 1080 930; osascript -l JavaScript shots/scroll.js 700 400 3 60; sleep 1.2; shot click-long-0; badge; full click-long-1; detail; sleep 1; osascript -l JavaScript shots/scroll.js 700 400 -3 120; sleep 1; full click-long-2-bottom; detail; hand key 53; sleep 0.5
say "四、底下那排：点一条、打开原件"; ax press shion.talk.source.a1.3; sleep 1; full pill-popover; detail
say "五、复制"; start --shion-sample "$T/samples/cites-short.jsonl"; size 1080 930; ax press shion.talk.copy.a1; sleep 1; echo "--- 纯文字"; pbpaste; echo; echo "--- 带格式"; osascript -e 'get the clipboard as «class HTML»' | sed 's/^«data HTML//; s/»$//' | xxd -r -p | cut -c1-2600; echo

say "六、真的取原件"; id=$(shasum -a 256 "$things/会议记录.txt" | cut -d' ' -f1); n=$(stat -f %z "$things/会议记录.txt"); curl -s -X POST --data-binary "@$things/会议记录.txt" "http://127.0.0.1:8790/api/v1/files/$id?from=0&size=$n"; echo; ctl "cite=$id&words=6"
curl -s -X POST -d "{\"branchId\":\"B\",\"inputId\":\"Q1\",\"create\":true,\"text\":\"要招几人\",\"files\":[{\"id\":\"$id\",\"name\":\"会议记录.txt\",\"mediaType\":\"text/plain\"}],\"modelId\":\"openai/gpt-5.6\"}" http://127.0.0.1:8790/api/v1/sessions/S1/inputs; echo; sleep 3
fresh; start; size 1080 800; read -r x y w h <<< "$("$tools/ax" find "$pid" '要招几人' | head -1 | sed 's/.*@\([-0-9]*\),\([-0-9]*\) \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/')"; hand click $((x + 20)) $((y + h / 2)); sleep 2; shot real-0; a=$(ax tree | grep -o 'shion.talk.source.[^ ]*\.1' | head -1); a=${a#shion.talk.source.}; a=${a%.1}; echo "回答 $a"
ax press "shion.talk.source.$a.1"; sleep 1; full real-1-popover; ax press "shion.talk.sourceOpen.$a.1"; sleep 4; full real-2-opened; echo "前台 $(front)；$(osascript -l JavaScript shots/windows.js | grep -i textedit | head -2)"; pkill -x TextEdit; to_app
ax press "shion.talk.source.$a.2"; sleep 1; ax press "shion.talk.sourceOpen.$a.2"; sleep 2.5; full real-3-missing; detail

say "七、速问里"; hand key 53; sleep 0.5; hand key 49 alt; sleep 1.5; sys 'keystroke "how many"' > /dev/null; hand key 36; sleep 5; full quick-0; q=$(WIN=quick ax tree | grep -o 'shion.talk.source.[^ ]*\.1' | head -1); echo "小条 $q"; WIN=quick ax press "$q"; sleep 1; full quick-1-detail; WIN=quick ax tree | grep -E 'sourceDetail|sourceOpen' | sed 's/^ *//' | cut -c1-160
