// 故意弄坏连接的 TCP 代理。node tools/chaos.mjs <监听> <目标> '<规则 JSON>'
//   rate          每秒最多往服务器送多少字节
//   cuts          [n, ...] 第 1、2… 条带正文的连接，送到 n 字节就断（用完之后不再断）
//   every         每条连接都在 [min, max] 之间随机断
//   stall         [n, ...] 送到 n 字节就不动了，也不关（像合上盖子、换了网络）
//   dropFinal     前几个 2xx 最终回答不给客户端，直接断
//   dropFinalEvery / stallEvery   每几个回答丢一个 / 每几条连接卡住一条
import net from 'node:net'
const [, , listen, target, rules = '{}'] = process.argv
const { rate = Infinity, cuts = [], every, stall = [], dropFinal = 0, dropFinalEvery, stallEvery } = JSON.parse(rules)
let dropped = 0, answers = 0, connections = 0
const say = (event, more) => console.log(JSON.stringify({ t: Date.now(), chaos: event, ...more }))
net.createServer({ noDelay: true }, (client) => {
  const server = net.connect({ port: Number(target), host: '127.0.0.1', noDelay: true })
  let sent = 0, counted = false, limit = every ? Math.floor(every[0] + Math.random() * (every[1] - every[0])) : Infinity, freeze = Infinity
  if (stallEvery && ++connections % stallEvery === 0) freeze = Math.floor(limit / 2)
  const began = Date.now()
  let budgetFrom = 0, budgetAt = began
  const end = (how) => { if (!client.destroyed) say(how, { sent }); client.resetAndDestroy(); server.destroy() }
  client.on('data', (data) => {
    // 只有带正文的连接才占用一条规则，查进度的小请求不算
    if (!counted && sent + data.length > 4096) { counted = true; if (cuts.length) limit = cuts.shift(); if (stall.length) freeze = stall.shift() }
    if (sent >= freeze) return
    const room = Math.min(limit, freeze) - sent
    const part = data.length > room ? data.subarray(0, room) : data
    server.write(part); sent += part.length
    if (sent >= limit) return setTimeout(() => end('cut'), 5)
    if (sent >= freeze) { say('stall', { sent }); client.pause(); return }
    if (sent - budgetFrom > rate * 0.02 && rate !== Infinity) {
      const due = budgetAt + (sent - budgetFrom) / rate * 1000 - Date.now()
      budgetFrom = sent; budgetAt = Date.now() + Math.max(0, due)
      if (due > 0) { client.pause(); setTimeout(() => client.resume(), due) }
    }
  })
  server.on('data', (data) => {
    if (sent >= freeze) return
    if (dropped < dropFinal && /^HTTP\/1\.1 2\d\d|\r\n\r\nHTTP\/1\.1 2\d\d/.test(data.toString('latin1')) && sent > 4096) { dropped++; return end('dropFinal') }
    if (dropFinalEvery && /HTTP\/1\.1 2\d\d/.test(data.toString('latin1')) && ++answers % dropFinalEvery === 0) return end('dropFinal')
    client.write(data)
  })
  client.on('end', () => server.end()); server.on('end', () => { if (sent < freeze) client.end() })
  client.on('error', () => server.destroy()); server.on('error', () => client.destroy())
  client.on('close', () => { if (sent < freeze) server.destroy() }); server.on('close', () => { if (sent < freeze) client.destroy() })
}).listen(Number(listen), '127.0.0.1', () => say('listening', { listen, target, rules }))
