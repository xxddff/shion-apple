// 把光标移到 (x, y)，滚几下。用法：osascript -l JavaScript scroll.js <x> <y> <每次几行，正数往上> <几次>
ObjC.import('CoreGraphics')
function run([x, y, lines, times]) {
  const at = $.CGPointMake(+x, +y)
  $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent(null, $.kCGEventMouseMoved, at, 0)); delay(0.2)
  for (let i = 0; i < +times; i++) { const e = $.CGEventCreateScrollWheelEvent2(null, $.kCGScrollEventUnitLine, 1, +lines, 0, 0); $.CGEventSetLocation(e, at); $.CGEventPost($.kCGHIDEventTap, e); delay(0.03) }
}
