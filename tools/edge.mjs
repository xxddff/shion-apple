// 照 Cloudflare 文档上写的限制做的一层 HTTP 代理（不是真的 Cloudflare）。
// node tools/edge.mjs <监听> <目标> '{"limit":100000000,"buffer":false,"info":true}'
//   limit   正文超过这个数：看 Content-Length 当场回 413，不去问源站
//   buffer  先收完整个正文再转给源站（nginx 默认、Cloudflare 的 Full 模式就是这样）
//   info    1xx 要不要转给客户端
import http from 'node:http'
const [, , listen, target, rules = '{}'] = process.argv
const { limit = 100_000_000, buffer = false, info = true } = JSON.parse(rules)
const say = (event, more) => console.log(JSON.stringify({ t: Date.now(), edge: event, ...more }))
http.createServer({ requestTimeout: 0 }, async (req, res) => {
  const length = Number(req.headers['content-length'] ?? 0)
  if (length > limit) {
    say('413', { method: req.method, url: req.url, length })
    return res.writeHead(413, { Server: 'edge', Connection: 'close', 'Content-Type': 'text/html' }).end('<h1>413 Payload Too Large</h1>')
  }
  let body
  if (buffer) {
    const parts = []
    try { for await (const part of req) parts.push(part) } catch { return say('lost', { url: req.url, held: parts.reduce((sum, part) => sum + part.length, 0) }) }
    body = Buffer.concat(parts)
  }
  const up = http.request({ port: Number(target), host: '127.0.0.1', method: req.method, path: req.url, headers: req.headers }, (answer) => {
    res.writeHead(answer.statusCode, answer.headers); answer.pipe(res)
  })
  up.on('information', (hint) => { if (info && hint.statusCode !== 100) res.writeInformation(hint.statusCode, hint.headers) })
  up.on('error', () => { if (!res.headersSent) res.writeHead(502, { Connection: 'close' }).end(); else res.destroy() })
  req.on('error', () => up.destroy()); res.on('close', () => { if (!res.writableFinished) up.destroy() })
  if (body) up.end(body); else req.pipe(up)
}).listen(Number(listen), '127.0.0.1', () => say('listening', { listen, target, rules }))
