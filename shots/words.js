// 某个进程每个窗口里的字和按钮。用法：osascript -l JavaScript words.js <进程名>
function run(argv) {
  const ask = read => { try { const v = read(); return v == null ? '' : String(v) } catch (e) { return '' } }
  return Application('System Events').processes.byName(argv[0]).windows().map(w =>
    '== ' + ask(() => w.name()) + ' ' + ask(() => w.position()) + ' ' + ask(() => w.size()) + '\n' + w.entireContents().map(e =>
      [ask(() => e.role()), ask(() => e.name()), ask(() => e.value()), ask(() => e.position()), ask(() => e.size())].join(' | ')).join('\n')).join('\n')
}
