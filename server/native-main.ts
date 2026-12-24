import { serve } from '@hono/node-server'
import { Hono } from 'hono'
import { files } from './native.ts'
const [, , port, dir] = process.argv
const say = (event: string, more: object = {}) => console.log(JSON.stringify({ t: Date.now(), draft: event, ...more }))
const app = new Hono()
app.use(async (c, next) => { say('request', { method: c.req.method, headers: { 'upload-offset': c.req.header('upload-offset') } }); await next(); say('answer', { status: c.res.status, headers: { 'Upload-Offset': Number(c.res.headers.get('upload-offset')) } }) })
app.onError((error, c) => { say('broken', { message: error.message }); return c.json({ error: 'server' }, 500) })
app.route('/', files(dir))
serve({ fetch: app.fetch, port: Number(port), hostname: '127.0.0.1', serverOptions: { requestTimeout: 0 } }, () => say('listening', { port }))
