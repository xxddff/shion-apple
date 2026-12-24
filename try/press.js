// 点某个应用第一个窗口里的第几个按钮，从 0 数起，不算红黄绿三个。用法：osascript -l JavaScript press.js <进程名> <第几个>
function run(argv) {
  const ask = read => { try { return read() } catch (e) { return undefined } }
  const all = Application('System Events').processes.byName(argv[0]).windows[0].entireContents()
  const buttons = all.filter(e => ask(() => e.role()) === 'AXButton' && !ask(() => e.subrole()))
  if (!buttons[argv[1]]) return `只有 ${buttons.length} 个按钮`
  buttons[argv[1]].click(); return `点了第 ${argv[1]} 个`
}
