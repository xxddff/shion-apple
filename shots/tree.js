// 窗口里每个元素的角色、位置、大小、文字，看侧栏的行在不在。用法：osascript -l JavaScript scripts/tree.js <进程名>
function run(argv) {
  const window = Application('System Events').processes.byName(argv[0]).windows[0]
  const ask = read => { try { const v = read(); return v == null ? '' : String(v) } catch (e) { return '' } }
  return window.entireContents().map(e =>
    [ask(() => e.role()), ask(() => e.position()), ask(() => e.size()), ask(() => e.value()), ask(() => e.description())].join(' | ')).join('\n')
}
