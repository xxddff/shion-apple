// 屏幕上所有窗口，从前到后：层 | 进程名 | 进程号 | 窗口号 | 位置大小 | 标题。用法：osascript -l JavaScript windows.js
ObjC.import('CoreGraphics')
function run() {
  const all = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0)))
  return all.map(w => [w.kCGWindowLayer, w.kCGWindowOwnerName, w.kCGWindowOwnerPID, w.kCGWindowNumber,
    [w.kCGWindowBounds.X, w.kCGWindowBounds.Y, w.kCGWindowBounds.Width, w.kCGWindowBounds.Height].join(','), w.kCGWindowName || ''].join(' | ')).join('\n')
}
