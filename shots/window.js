// 某个进程最大的普通窗口在哪：打印“窗口号 左 上 宽 高”，没有就打印空行。不用编译，也不要权限。
// 用法：osascript -l JavaScript scripts/window.js <进程号>
ObjC.import('CoreGraphics')
function run(argv) {
  const onScreenOnly = 1, noDesktop = 16
  const all = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(onScreenOnly | noDesktop, 0)))
  const area = w => w.kCGWindowBounds.Width * w.kCGWindowBounds.Height
  const [w] = all.filter(w => w.kCGWindowOwnerPID == argv[0] && w.kCGWindowLayer == 0).sort((a, b) => area(b) - area(a))
  return w ? [w.kCGWindowNumber, w.kCGWindowBounds.X, w.kCGWindowBounds.Y, w.kCGWindowBounds.Width, w.kCGWindowBounds.Height].join(' ') : ''
}
