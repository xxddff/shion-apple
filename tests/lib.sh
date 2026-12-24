# 起停服务器和看日志的小工具。只停自己起的进程。
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p build out
PIDS=()
start() { # 名字 命令...
  local name=$1; shift
  "$@" > "out/$name.log" 2>&1 &
  PIDS+=($!); eval "PID_${name//-/_}=$!"
}
stop_all() { for pid in "${PIDS[@]:-}"; do [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null; done; PIDS=(); true; }
trap stop_all EXIT
wait_port() { for _ in $(seq 100); do nc -z 127.0.0.1 "$1" 2>/dev/null && return 0; sleep 0.05; done; echo "端口 $1 没起来"; return 1; }
title() { printf '\n======== %s\n' "$*"; }
random_file() { [ -f "$1" ] || head -c "$2" /dev/urandom > "$1"; }
digest() { shasum -a 256 "$1" | command cut -c1-64; }
sha() { digest "$1" | command cut -c1-16; }
bytes() { wc -c < "$1" | tr -d ' '; }
# 几个试验一起跑，各写各的结果，跑完按顺序印出来。试验的名字不能和系统命令重名，不然会自己叫自己
together() {
  local part job
  for part in "$@"; do type -P "$part" > /dev/null && { echo "试验名 $part 和系统命令重名"; exit 1; }; done
  for part in "$@"; do (trap stop_all EXIT; "$part") > "out/result-$part.txt" 2>&1 & done
  for job in $(jobs -p); do wait "$job"; done
  for part in "$@"; do grep -v 'Killed: 9' "out/result-$part.txt"; done
}
# 给会自己不退出的命令加个时限：limit 秒 命令...
limit() { perl -e 'my $s = shift; my $p = fork // die; if (!$p) { exec @ARGV } $SIG{ALRM} = sub { print "（到时限，杀掉）\n"; kill 9, $p }; alarm $s; waitpid $p, 0; exit($? >> 8)' "$@"; }
