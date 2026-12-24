// 自己那套方案的耐久试验：随机断线、丢回答、反复 kill -9 服务器和客户端、两个客户端同时送同一个文件。
// node tests/soak.mjs <秒数> <端口>    文件都放在 .tmp 里，核对完一个删一个，同时最多占一百多 MB
import { spawn } from 'node:child_process'
import { createHash, randomBytes } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { setTimeout as sleep } from 'node:timers/promises'
import { join } from 'node:path'
const self = import.meta.filename, sha = (data) => createHash('sha256').update(data).digest('hex')

// 和 Uploader.swift 里的 send 一步一步对得上
async function send(file, base) {
  const data = readFileSync(file), id = sha(data)
  let part = data.subarray(0, 0), from = 0, step = 1 << 20, wait = 20
  while (true) {
    try {
      const answer = await fetch(`${base}/files/${id}?from=${from}&size=${data.length}`, { method: 'POST', body: part, signal: AbortSignal.timeout(4000) })
      if (answer.status === 422) throw Object.assign(new Error('changed'), { fatal: true })
      if (answer.status !== 200) throw new Error(`status ${answer.status}`)
      const state = await answer.json()
      if (state.complete) return id
      if (part.length) { step = Math.min(step * 2, 16 << 20); wait = 20 }
      from = state.received
      part = data.subarray(from, Math.min(from + step, data.length))
    } catch (error) {
      if (error.fatal) throw error
      await sleep(wait); part = data.subarray(0, 0); step = Math.max(step / 2, 1 << 18); wait = Math.min(wait * 2, 400)
    }
  }
}
if (process.argv[2] === 'send') { await send(process.argv[3], process.argv[4]); process.exit(0) }

const [, , seconds, first = '8640'] = process.argv, port = Number(first), dir = `.tmp/soak-${port}`
rmSync(dir, { recursive: true, force: true }); mkdirSync(dir, { recursive: true })
const store = join(dir, 'store'), children = new Set(), count = { rounds: 0, serverKills: 0, clientKills: 0, crashes: 0, mismatch: 0, wrong: 0, leftover: 0, bytes: 0 }
const run = (...args) => { const child = spawn(process.execPath, args, { stdio: ['ignore', 'pipe', 'pipe'] }); children.add(child); child.on('exit', () => children.delete(child)); return child }
process.on('exit', () => children.forEach((child) => child.kill('SIGKILL')))
let server, errors = {}
const up = () => { const child = server = run(process.env.SERVER ?? 'server/own-main.ts', String(port), store); child.on('exit', (code, signal) => { if (!child.meant) { count.crashes++; console.log('服务器自己退出', code, signal) } })
  let rest = ''; server.stdout.on('data', (data) => { rest += data; const lines = rest.split('\n'); rest = lines.pop(); for (const line of lines) { const at = JSON.parse(line); if (at.status === 422) count.mismatch++; if (at.own === 'error') errors[at.code ?? at.message] = (errors[at.code ?? at.message] ?? 0) + 1 } }); server.stderr.on('data', (data) => process.stdout.write('stderr: ' + data)) }
up()
const chaos = run('tools/chaos.mjs', String(port + 1), String(port), JSON.stringify({ every: [50_000, 9_000_000] }))
const lossy = run('tools/chaos.mjs', String(port + 2), String(port), JSON.stringify({ every: [50_000, 30_000_000], dropFinalEvery: 3, stallEvery: 12 }))
const seen = {}
for (const proxy of [chaos, lossy]) proxy.stdout.on('data', (data) => { for (const m of String(data).matchAll(/"chaos":"(\w+)"/g)) seen[m[1]] = (seen[m[1]] ?? 0) + 1 })
await sleep(700)
const until = Date.now() + seconds * 1000
let stop = false
const killer = (async () => { while (!stop) { await sleep(300 + Math.random() * 1500); if (stop) break; server.meant = true; server.kill('SIGKILL'); count.serverKills++; await sleep(Math.random() * 500); up() } })()
async function round(n) {
  const size = n === 0 ? 0 : Math.random() < 0.5 ? Math.floor(Math.random() * 3_000_000) : 5_000_000 + Math.floor(Math.random() * 15_000_000)
  const file = join(dir, `f${n}`); writeFileSync(file, randomBytes(size)); const id = sha(readFileSync(file))
  // 两个客户端送同一个文件；其中一个会被 kill -9 几次再开
  const client = async (base, kills) => { for (;;) { const child = run(self, 'send', file, base); const done = new Promise((resolve) => child.on('exit', (code) => resolve(code)));
    if (kills-- > 0) { await sleep(100 + Math.random() * 600); if (child.exitCode === null) { child.kill('SIGKILL'); count.clientKills++ } }
    if (await done === 0) return } }
  await Promise.all([client(`http://127.0.0.1:${port + 1}`, 3), client(`http://127.0.0.1:${port + 2}`, 1)])
  const stored = join(store, id)
  if (sha(readFileSync(stored)) !== id) count.wrong++
  if (existsSync(stored + '.part')) count.leftover++
  rmSync(stored); rmSync(stored + '.part', { force: true }); rmSync(file); count.rounds++; count.bytes += size
}
let n = 0
await Promise.all(Array.from({ length: 3 }, async () => { while (Date.now() < until) await round(n++) }))
stop = true; await killer; await sleep(500)
const total = count.bytes; delete count.bytes
console.log(JSON.stringify({ ...count, MB: Math.round(total / 1e6), broken: seen, errors }))
rmSync(dir, { recursive: true, force: true })
process.exit(count.crashes || count.mismatch || count.wrong || count.leftover ? 1 : 0)
