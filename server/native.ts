// 给系统自带的续传用的服务器：只说互通版本 6（macOS 15.1 到 27.0 说的那版，草案 04/05）。
// 另外要应用自己在建立时带上 Shion-Digest: <sha256>，不然认不出重复的和中途改过的文件，草案和系统都不管这个。
//   POST /files（带整个文件） -> 104 + Location，最后 201      HEAD /files/<上传号> -> 204 + Upload-Offset      PATCH /files/<上传号> 接着送
import { createHash, randomUUID } from 'node:crypto'
import { createReadStream, createWriteStream, mkdirSync } from 'node:fs'
import { open, readFile, rename, rm, stat, writeFile } from 'node:fs/promises'
import type { IncomingMessage, ServerResponse } from 'node:http'
import { join } from 'node:path'
import { pipeline } from 'node:stream/promises'
import { Hono } from 'hono'

type Node = { Bindings: { incoming: IncomingMessage; outgoing: ServerResponse } }
export function files(dir: string) {
  mkdirSync(dir, { recursive: true })
  const length = async (path: string) => (await stat(path).catch(missing))?.size
  // 一份上传同时只许一个请求在写：新的来了先掐掉旧的，等它写完，不然报出去的进度马上就旧了，系统拿到 409 就放弃
  const writing = new Map<string, { req: IncomingMessage; done: Promise<unknown> }>()
  const takeOver = async (upload: string) => { const old = writing.get(upload); old?.req.destroy(); await old?.done.catch(() => {}) }
  const say = { 'Upload-Draft-Interop-Version': '6', 'Cache-Control': 'no-store' }

  async function receive(c: any, upload: string, digest: string, from: number) {
    const part = join(dir, `${upload}.part`), { incoming: req, outgoing } = c.env
    if (req.headers['upload-draft-interop-version'] === '6' && !outgoing.headersSent && c.req.method === 'POST')
      outgoing.writeInformation(104, { ...say, Location: `/files/${upload}` })
    const done = pipeline(req, createWriteStream(part, { flags: 'r+', start: from, flush: true }))
    writing.set(upload, { req, done })
    await done.finally(() => writing.get(upload)?.req === req && writing.delete(upload))
    if (req.headers['upload-complete'] === '?0') return c.body(null, 201, { ...say, Location: `/files/${upload}`, 'Upload-Complete': '?0', 'Upload-Offset': String(await length(part)) })
    const hash = createHash('sha256'); await pipeline(createReadStream(part), hash)
    if (hash.digest('hex') !== digest) { await rm(part, { force: true }); return c.json({ error: 'digest' }, 422, say) }
    const size = await length(part)
    await rename(part, join(dir, digest)); const folder = await open(dir); await folder.sync().finally(() => folder.close())
    return c.json({ id: digest }, 201, { ...say, Location: `/files/${upload}`, 'Upload-Complete': '?1', 'Upload-Offset': String(size) })
  }

  return new Hono<Node>()
    .post('/files', async (c) => {
      const digest = c.req.header('shion-digest') ?? ''
      if (!/^[0-9a-f]{64}$/.test(digest)) return c.json({ error: 'digest needed' }, 400)
      if (await length(join(dir, digest)) !== undefined) return c.json({ id: digest }, 200, say)
      const upload = randomUUID()
      await writeFile(join(dir, `${upload}.digest`), digest); await writeFile(join(dir, `${upload}.part`), '')
      return receive(c, upload, digest, 0)
    })
    .on(['GET', 'PATCH'], '/files/:upload{[0-9a-f-]{36}}', async (c) => {   // Hono 把 HEAD 当 GET 分派
      const upload = c.req.param('upload'), digest = await readFile(join(dir, `${upload}.digest`), 'utf8').catch(missing)
      if (!digest) return c.body(null, 404, say)
      await takeOver(upload)
      const whole = await length(join(dir, digest)), have = whole ?? await length(join(dir, `${upload}.part`)) ?? 0
      const state = { ...say, 'Upload-Complete': whole === undefined ? '?0' : '?1', 'Upload-Offset': String(have) }
      if (c.req.method === 'HEAD') return c.body(null, 204, state)
      if (whole !== undefined || Number(c.req.header('upload-offset')) !== have) return c.body(null, 409, state)
      return receive(c, upload, digest, have)
    })
}

const missing = (error: NodeJS.ErrnoException) => { if (error.code !== 'ENOENT') throw error; return undefined }
