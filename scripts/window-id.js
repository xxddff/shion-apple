// 不用编译就能拿到窗口号：osascript -l JavaScript scripts/window-id.js <进程号>
ObjC.import('CoreGraphics')
function run(argv) {
  const onScreenOnly = 1, noDesktop = 16
  const all = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(onScreenOnly | noDesktop, 0)))
  const area = w => w.kCGWindowBounds.Width * w.kCGWindowBounds.Height
  const mine = all.filter(w => w.kCGWindowOwnerPID == argv[0] && w.kCGWindowLayer == 0).sort((a, b) => area(b) - area(a))
  return mine.length ? mine[0].kCGWindowNumber : ''
}
