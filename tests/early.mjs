// 服务器不读正文就先回答时，会不会把老实送完正文的客户端卡住。node tests/early.mjs [slow]
import net from 'node:net'
import http from 'node:http'
import { spawn } from 'node:child_process'
import { createHash, randomBytes } from 'node:crypto'
import { mkdirSync, rmSync, writeFileSync } from 'node:fs'
import { setTimeout as sleep } from 'node:timers/promises'
const dir = '.tmp/early'; rmSync(dir, { recursive: true, force: true }); mkdirSync(dir, { recursive: true })
const body = randomBytes(16_000_000), id = createHash('sha256').update(body).digest('hex')
// 老实的客户端：照 Content-Length 把正文全送出去，一边留意什么时候有回答
const honest = (port, method, path, headers) => new Promise((resolve) => {
  const began = Date.now(), socket = net.connect(port, '127.0.0.1'), at = {}
  const done = (how) => { socket.destroy(); resolve({ how, answered: at.answer ?? null, status: at.status, bodySent: at.sent ?? null }) }
  socket.setTimeout(6000, () => done('卡住了，六秒没有动静'))
  socket.on('data', (data) => { at.answer ??= Date.now() - began; at.status ??= String(data).slice(9, 12); if (at.sent) done('好') })
  socket.on('error', (error) => done(error.code)); socket.on('close', () => done('对方关了'))
  socket.write(`${method} ${path} HTTP/1.1\r\nHost: x\r\nContent-Length: ${body.length}\r\n${Object.entries(headers).map(([k, v]) => `${k}: ${v}\r\n`).join('')}\r\n`)
  socket.write(body, () => { at.sent = Date.now() - began; if (at.answer) done('好') })
})
// 前面再放一层限速，像真的网络：回答到的时候正文还没送完
const slow = (listen, target) => spawn(process.execPath, ['tools/chaos.mjs', String(listen), String(target), '{"rate":20000000}'], { stdio: 'ignore' })
const proxies = [slow(8951, 8941), slow(8952, 8942), slow(8953, 8943)], PORTS = process.argv[2] === 'slow' ? 10 : 0
const own = spawn(process.execPath, ['server/own-main.ts', '8941', dir + '/own'], { stdio: 'ignore' }), tus = spawn(process.execPath, ['server/tus.mjs', '8942', dir + '/tus'], { stdio: 'ignore' })
const { Server } = await import('@tus/server'), { FileStore } = await import('@tus/file-store')
const alone = new Server({ path: '/files', datastore: new FileStore({ directory: dir + '/alone' }), relativeLocation: true }), aloneServer = http.createServer((q, r) => alone.handle(q, r)).listen(8943)
await sleep(1200)
await fetch(`http://127.0.0.1:8941/files/${id}?from=0&size=${body.length}`, { method: 'POST', body })
console.log('自己那套，文件早就齐了还送 16 MB：', await honest(8941 + PORTS, 'POST', `/files/${id}?from=0&size=${body.length}`, {}))
console.log('自己那套，from 超过已有的（不收）：', await honest(8941 + PORTS, 'POST', `/files/${'0'.repeat(64)}?from=5&size=${body.length + 5}`, {}))
const T = { 'Tus-Resumable': '1.0.0' }
for (const [name, port] of [['tus 接在 Hono 上，位置不对回 409', 8942], ['tus 自己单独起，位置不对回 409', 8943]]) {
  const at = (await fetch(`http://127.0.0.1:${port}/files`, { method: 'POST', headers: { ...T, 'Upload-Length': '99000000' } })).headers.get('location')
  console.log(name + '：', await honest(port + PORTS, 'PATCH', at, { ...T, 'Upload-Offset': 5, 'Content-Type': 'application/offset+octet-stream' }))
}
own.kill(); tus.kill(); proxies.forEach((proxy) => proxy.kill()); aloneServer.close(); rmSync(dir, { recursive: true, force: true }); process.exit()
