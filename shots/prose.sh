# #22 的公式、表格、步骤、整条复制：照样例画，两种宽度、深浅色、一倍屏
use plain; python3 shots/samples.py "$T/samples"
say "一、公式和表格"
for round in "light hats 1080 930" "light more 1080 930" "light wide 1080 930" "light tables 1080 930" "light steps 1080 930" "light hats 803 731" "light tables 803 731" "light wide 803 731" "dark hats 1080 930" "dark tables 1080 930"; do
  read -r shade sample w h <<< "$round"; look "$shade"; start --shion-sample "$T/samples/$sample.jsonl"; size "$w" "$h"; shot "prose-$sample-$shade-$w"
done
say "二、整条复制"; look light; start --shion-sample "$T/samples/hats.jsonl"; size 1080 930; ax press shion.talk.copy.a1; sleep 1; osascript -e 'clipboard info'; pbpaste | head -c 600; echo
say "三、回答里带着出处的小标，现在画成什么样"; start --shion-sample "$PWD/protocol/fixtures/09-citations.jsonl"; size 1080 930; shot prose-cites
say "四、一倍屏"; pkill vdisplay; sleep 5; for sample in hats more tables; do start --shion-sample "$T/samples/$sample.jsonl"; size 1000 720; shot "prose-$sample-1x"; done
