#!/usr/bin/env bash
# 把托管的 macOS 运行器布置成真实的 @2x HiDPI 桌面环境：
# 1) 关闭「降低透明度」与「减弱动态效果」，让 macOS 26/27 真正的侧栏材质与 Liquid Glass 折射生效；
# 2) 隐藏闲置滚动条与 Dock，避免遮挡窗口布局；
# 3) 若主屏不足 1400pt 宽或不足 @2x HiDPI，则启动 1512x982 @2x 虚拟主屏并保持到作业结束。
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tmp_dir="${RUNNER_TEMP:-/tmp}"
bin="$tmp_dir/shion-vdisplay"
log="$tmp_dir/vdisplay.log"

defaults write com.apple.universalaccess reduceTransparency -bool false
defaults write com.apple.universalaccess reduceMotion -bool false
defaults write -g AppleShowScrollBars -string WhenScrolling
defaults write com.apple.dock autohide -bool true
killall Dock || true

clang -fobjc-arc -framework AppKit "$here/vdisplay.m" -o "$bin"

if "$bin" --probe; then
  echo "主屏已满足 >=1400pt @2x HiDPI，无需新建虚拟显示器。"
else
  : > "$log"
  RUNNER_TRACKING_ID="" nohup "$bin" 1512 982 </dev/null > "$log" 2>&1 &
  for _ in $(seq 40); do
    if grep -q "好了" "$log" 2>/dev/null; then
      break
    fi
    sleep 0.25
  done
  if ! grep -q "好了" "$log" 2>/dev/null; then
    echo "ERROR: 等待 1512x982 @2x 虚拟显示器上线超时（10s）：" >&2
    cat "$log" >&2 || true
    exit 1
  fi
  grep "好了" "$log"
  "$bin" --probe
fi
