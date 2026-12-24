// 在某个进程的窗口里找名字对得上的按钮点一下，并报出看到的字和按钮。用法：osascript -l JavaScript press.js <进程> <按钮名的正则>
function run(argv) {
  const ask = read => { try { const v = read(); return v == null ? '' : String(v) } catch (e) { return '' } }, out = []
  for (const window of Application('System Events').processes.byName(argv[0]).windows()) {
    const all = window.entireContents()
    out.push('窗口 ' + ask(() => window.name()) + '：' + all.map(e => ask(() => e.role()) === 'AXStaticText' ? ask(() => e.value()) : '').filter(Boolean).slice(0, 40).join(' / '))
    for (const e of all) {
      if (ask(() => e.role()) !== 'AXButton') continue
      const name = ask(() => e.title()) || ask(() => e.name()) || ask(() => e.description())
      if (name) out.push('按钮 ' + name)
      if (new RegExp(argv[1]).test(name)) { e.click(); return out.concat('点了 ' + name).join('\n') }
    }
  }
  return out.join('\n')
}
