// 按 IETF 草案收文件的服务器，几个互通版本都会说，顺手把每个请求记下来。
// 环境变量 RATE：每秒最多收多少字节（不经过代理时放慢用）
// node server/draft.mjs <端口> <目录> [same|none|<版本号>]   最后一个：104 里报哪个版本
import http from 'node:http'
import fs from 'node:fs'
import { join } from 'node:path'
import { randomUUID, createHash } from 'node:crypto'
import { pipeline } from 'node:stream/promises'
import { setTimeout as sleep } from 'node:timers/promises'
const RATE = Number(process.env.RATE ?? Infinity)
async function* slowly(source) { for await (const data of source) { yield data; if (RATE !== Infinity) await sleep(data.length / RATE * 1000) } }
const [, , port, dir, answer = 'same'] = process.argv
fs.mkdirSync(dir, { recursive: true })
const say = (event, more) => console.log(JSON.stringify({ t: Date.now(), draft: event, ...more }))
const size = (path) => fs.statSync(path, { throwIfNoEntry: false })?.size
const sha = (path) => createHash('sha256').update(fs.readFileSync(path)).digest('hex').slice(0, 16)
// 同一份上传同时只留一个请求：新的来了先掐掉旧的，等它把手上的字节写完，再报进度。
// 少了这一步，客户端问到的进度会比接着发的时候旧，得到 409，系统就不再重试了。
const busy = new Map()
async function takeOver(id) { const old = busy.get(id); if (old) { old.req.destroy(); await old.written } }
const interesting = /^(upload-|content-|expect|transfer-|user-agent|repr-|want-|if-)/

const server = http.createServer(async (req, res) => {
  const version = Number(req.headers['upload-draft-interop-version'] ?? 0)
  const headers = Object.fromEntries(Object.entries(req.headers).filter(([key]) => interesting.test(key)))
  say('request', { method: req.method, url: req.url, headers })
  const old = version < 5
  const complete = (yes) => old ? { 'Upload-Incomplete': yes ? '?0' : '?1' } : { 'Upload-Complete': yes ? '?1' : '?0' }
  const common = { 'Upload-Draft-Interop-Version': String(version) }
  let id = req.url.match(/^\/uploads\/([0-9a-f-]+)$/)?.[1]
  const part = () => join(dir, id + '.part'), done = () => join(dir, id)
  if (id) await takeOver(id)
  const finish = (status, headers) => { say('answer', { status, headers }); res.writeHead(status, headers).end() }

  if (req.method === 'HEAD' && id) {
    if (size(done()) !== undefined) return finish(204, { ...common, ...complete(true), 'Upload-Offset': size(done()), 'Cache-Control': 'no-store' })
    if (size(part()) === undefined) return finish(404, common)
    return finish(204, { ...common, ...complete(false), 'Upload-Offset': size(part()), 'Cache-Control': 'no-store' })
  }
  if (req.method === 'PATCH' && id) {
    const offset = Number(req.headers['upload-offset'])
    if (size(part()) !== offset) return finish(size(part()) === undefined ? 404 : 409, { ...common, 'Upload-Offset': size(part()) ?? 0 })
  } else {
    id = randomUUID()
    fs.writeFileSync(part(), '')
    const told = answer === 'same' ? version : Number(answer)
    if (version && answer !== 'none') {
      res.writeInformation(104, { 'Upload-Draft-Interop-Version': String(told), Location: `http://${req.headers.host}/uploads/${id}` })
      say('104', { version: told, id })
    }
  }
  const start = size(part())
  const last = old ? req.headers['upload-incomplete'] !== '?1' : req.headers['upload-complete'] !== '?0'
  const file = fs.createWriteStream(part(), { flags: 'r+', start })
  busy.set(id, { req, written: new Promise((resolve) => file.once('close', resolve)) })
  try {
    await pipeline(req, slowly, file)
  } catch (error) {
    return say('broken', { id, start, have: size(part()), error: error.code })
  } finally {
    if (busy.get(id)?.req === req) busy.delete(id)
  }
  const have = size(part())
  if (last) { fs.renameSync(part(), done()); say('stored', { id, bytes: have, sha: sha(done()) }) }
  finish(201, { ...common, ...complete(last), 'Upload-Offset': have, Location: `http://${req.headers.host}/uploads/${id}` })
})
server.requestTimeout = 0
server.listen(Number(port), '127.0.0.1', () => say('listening', { port, answer }))
