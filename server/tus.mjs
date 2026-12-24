// @tus/server 照它自己文档的样子接到 Hono 上，另外把每个请求记下来。node server/tus.mjs <端口> <目录>
import { serve } from '@hono/node-server'
import { Hono } from 'hono'
import { Server } from '@tus/server'
import { FileStore } from '@tus/file-store'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
const [, , port, dir] = process.argv
const say = (event, more) => console.log(JSON.stringify({ t: Date.now(), tus: event, ...more }))
const tus = new Server({
  path: '/files', datastore: new FileStore({ directory: dir }), relativeLocation: true,
  onUploadFinish: async (_, upload) => { say('stored', { id: upload.id.slice(0, 8), bytes: upload.offset, sha: createHash('sha256').update(readFileSync(upload.storage.path)).digest('hex').slice(0, 16), name: upload.metadata?.name }); return {} },
})
const app = new Hono()
app.use('/files/*', async (c) => {
  const answer = await tus.handleWeb(c.req.raw)
  say('answer', { method: c.req.raw.method, id: new URL(c.req.url).pathname.slice(7, 15), from: c.req.header('upload-offset'), body: c.req.header('content-length'), status: answer.status, offset: answer.headers.get('upload-offset') ?? undefined })
  return answer
})
serve({ fetch: app.fetch, port: Number(port), hostname: '127.0.0.1' }, () => say('listening', { port }))
