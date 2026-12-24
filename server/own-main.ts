import { serve } from '@hono/node-server'
import { Hono } from 'hono'
import { files } from './own.ts'
const [, , port, dir] = process.argv
const say = (event: string, more: object = {}) => console.log(JSON.stringify({ t: Date.now(), own: event, ...more }))
const app = new Hono()
app.use(async (c, next) => {
  const url = new URL(c.req.url), about = { id: url.pathname.slice(7, 15), from: url.searchParams.get('from'), body: c.req.header('content-length') }
  await next()
  say('answer', { ...about, status: c.res.status, ...(await c.res.clone().json().catch(() => ({}))) })
})
app.onError((error, c) => { say('error', { message: error.message, code: (error as any).code }); return c.json({ error: 'server' }, 500) })
app.route('/', files(dir))
serve({ fetch: app.fetch, port: Number(port), hostname: '127.0.0.1' }, () => say('listening', { port }))
