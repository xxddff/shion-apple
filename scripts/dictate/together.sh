# 两版一起听同一段声音：Hear 是现在这版，Old 是上一版。早早退了就重新打开，一分钟没动静就关掉重来。
# 环境变量 QUIET= 空着：没定的字也一次次写出来。OTHER：和哪一个比。
# 用法：source 之后 together <名字> <wav> <几秒>；要先有 $out（小 App 在哪）和 $shots（日志放哪）。
together() {
  local name=$1 wav=$2 long=$3; finish=$((SECONDS + long + 12))
  keep Hear "$name" & local a=$!; keep "${OTHER:-Old}" "$name" & local b=$!
  sleep 5; afplay "$wav"; wait $a $b
}
keep() {
  local app=$1 name=$2 n=0 log opened lines last now
  while [ $((finish - SECONDS)) -gt 10 ]; do
    n=$((n + 1)); log="$shots/$name-$app-$n.txt"; lines=0; last=$SECONDS
    open -n -W --stdout "$log" --stderr "${log%.txt}.err" "$out/$app.app" --args --mic $((finish - SECONDS)) ${QUIET---quiet} --in zh_CN,ja_JP,en_US & opened=$!
    while kill -0 $opened 2> /dev/null; do
      sleep 2; now=$(cat "$log" 2> /dev/null | wc -l)
      [ "$now" = "$lines" ] || { lines=$now; last=$SECONDS; }
      [ $((SECONDS - last)) -lt 60 ] || { echo "$app 第 $n 次开的，一分钟没动静，关掉"; pkill -f "$out/$app.app/Contents/MacOS/Hear"; sleep 3; }
    done
    [ $((finish - SECONDS)) -le 10 ] || echo "$app 第 $n 次开的，提早没了，最后写的：$(tail -1 "$log")"
  done
}
