# 几个脚本都要用的两样。要先有 $out（小 App 在哪）和 $shots（日志放哪）。
press() {                                                           # 等系统的询问框，截图，按“允许”。press <截图名>
  for _ in $(seq 60); do
    found=$(osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to get {name of every button, value of every static text} of window 1' 2>/dev/null)
    if [ -n "$found" ]; then
      echo "询问框：$found"; screencapture -x "$shots/$1.png"
      osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' > /dev/null 2>&1; return
    fi
    sleep 0.5
  done
  echo "半分钟没见到询问框"; screencapture -x "$shots/$1-none.png"
}
run() {                                                             # run <App> <输出名> <参数…>
  local app=$1 name=$2; shift 2
  open -n -W --stdout "$shots/$name.txt" --stderr "$shots/$name.err" "$out/$app.app" --args "$@"
  sed "s/^/[${name}] /" "$shots/$name.txt"; [ ! -s "$shots/$name.err" ] || sed "s/^/[${name}!] /" "$shots/$name.err" | head -5
}
