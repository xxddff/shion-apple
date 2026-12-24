// 找系统弹出的询问，念出上面的字，按要求点一个按钮。没有就打印空行。
// 用法：osascript -l JavaScript prompt.js <allow|deny|look>
function run(argv) {
  const events = Application('System Events'), ask = read => { try { return read() } catch (e) { return undefined } }
  const names = (ask(() => events.processes.name()) || []).filter(n => /UserNotificationCenter|universalAccessAuthWarn|CoreServicesUIAgent|replayd|SecurityAgent|tccd|UniversalControl|screencaptureui|ControlCenter|Notification/i.test(n))
  const out = []
  for (const name of names) {
    const windows = ask(() => events.processes.byName(name).windows()) || []
    for (const window of windows) {
      const all = ask(() => window.entireContents()) || []
      const words = all.map(e => ask(() => e.role()) === 'AXStaticText' ? ask(() => e.value()) : undefined).filter(Boolean)
      const buttons = all.filter(e => ask(() => e.role()) === 'AXButton')
      const labels = buttons.map(b => ask(() => b.title()) || ask(() => b.description()) || '')
      if (!labels.length) continue
      out.push(`${name}：${words.join(' / ')} ［${labels.join('｜')}］`)
      const want = argv[0] === 'allow' ? /^(Allow|OK|Allow For One Month|Continue)/ : /Don.t Allow|Deny|Cancel/
      const i = argv[0] === 'look' ? -1 : labels.findIndex(l => want.test(l))
      if (i >= 0) { buttons[i].click(); out.push(`点了 ${labels[i]}`) }
    }
  }
  return out.join('\n')
}
