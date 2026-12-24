// 和 shion-reborn 的服务端用同样的库、同样的写法：正文超过 256 KiB 就回 413。端口写在第一行
import { createServer } from 'node:http';
import { getRequestListener } from '@hono/node-server';
import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
const app = new Hono();
app.use('*', bodyLimit({ maxSize: 256 * 1024, onError: (c) => c.json({ code: 'body_too_large', params: {} }, 413) }));
app.post('*', async (c) => { const body = await c.req.text(); return c.json({ sessionId: 'S', branchId: 'B', inputId: String(body.length), phase: 'queued', deduplicated: false }, 202); });
const server = createServer(getRequestListener(app.fetch, { overrideGlobalObjects: false }));
server.listen(0, '127.0.0.1', () => console.log(server.address().port));
process.stdin.resume().on('end', () => process.exit(0));
