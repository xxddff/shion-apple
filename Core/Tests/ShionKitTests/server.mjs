// 测试用的假服务端，只用 Node 自带的东西。TestServer.swift 这样启动它：node server.mjs 凭据
// 端口由系统挑，写在第一行。标准输入一关就退出，所以测试进程不管怎么没的，都不会把它留在后台。
//
// 地址的第一段选情形，比如 http://127.0.0.1:端口/409/api/v1/sessions/S1/inputs：
//   ok        照协议回，并把收到的东西原样放进回执，给测试核对
//   409       用这个状态码回一个 Problem；3xx 指向 ok，跟过去就会成功
//   html401   用这个状态码回一页网页，里面故意抄一遍凭据
//   proxy401-… 前面的代理挡下握手，用它自己的说法要登录，说法见 challenges；empty401 什么都不说
//   other401  看得懂的 401，但不是配对失效
//   silent    收下，一直不回
//   cut       收下就断
import http from 'node:http';
import { createHash } from 'node:crypto';

const token = process.argv[2];
const unpaired = 'Bearer realm="shion", error="invalid_token"';
const challenges = {
  basic: 'Basic realm="Shion"', bearer: 'Bearer realm="shion"', other: 'Bearer realm="shion", error="insufficient_scope"', split: 'Bearer realm="shion", Basic realm="x", error="invalid_token"',
  both: `Basic realm="代理", ${unpaired}`,
};
const files = new Map();
const parse = (url) => url.match(/^\/([^/]+)(\/api\/v1\/(.*))$/)?.slice(1) ?? [];

const server = http.createServer(async (request, response) => {
  const [scene, path, name] = parse(request.url);
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  const body = Buffer.concat(chunks), { authorization = '', 'x-proxy': proxy = '' } = request.headers;
  const reply = (status, value) => response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(value));

  if (scene === 'silent') return;
  if (scene === 'cut') return request.socket.destroy();
  if (scene?.startsWith('html')) return response.writeHead(+scene.slice(4), { 'content-type': 'text/html' }).end(`<h1>请先登录</h1>${authorization}`);
  if (scene?.startsWith('3')) return response.writeHead(+scene, { location: `/ok${path}` }).end();
  if (scene === '401') return reply(401, { code: 'unpaired', params: {} });
  if (scene === 'other401') return reply(401, { code: 'clock_skew', params: {} });
  if (scene !== 'ok') return reply(+scene, { code: `problem-${scene}`, params: { status: scene } });

  if (name === 'pair') return reply(200, { deviceId: JSON.parse(body).deviceName, deviceToken: [JSON.parse(body).code, authorization, proxy].join('|') });
  const words = name.match(/^files\/([0-9a-f]{64})\/transcript(?:\?source=(\w+))?$/);
  if (words && request.method === 'GET' && authorization === `Bearer ${token}`) return reply(200, { fileId: words[1], transcript: { state: 'done' }, segments: [{ startMs: 0, endMs: 1, text: `要的是 ${words[2] ?? '全部'}` }] });
  if (words && request.method === 'POST' && authorization === `Bearer ${token}`) return reply(202, { state: 'failed', problem: { code: JSON.parse(body).source, params: { requestId: JSON.parse(body).requestId } } });
  // 文件：按编号一段段接，回收到多少；GET 原样还回来
  const file = name.match(/^files\/([0-9a-f]{64})(\?from=(\d+)&size=(\d+))?$/);
  if (file) {
    if (authorization !== `Bearer ${token}`) return reply(401, { code: 'unpaired', params: {} });
    const had = files.get(file[1]);
    if (request.method === 'GET' && file[1] === 'b'.repeat(64)) return response.writeHead(200, { 'content-type': 'application/octet-stream' }).end('不是这一份');
    if (request.method === 'GET') return had ? response.writeHead(200, { 'content-type': 'application/octet-stream' }).end(had) : reply(404, { code: 'file_missing', params: {} });
    if (request.headers['content-type'] !== 'application/octet-stream') return reply(400, { code: 'invalid_request', params: {} });
    const now = +file[3] === (had?.length ?? 0) ? Buffer.concat([had ?? Buffer.alloc(0), body]) : had;
    files.set(file[1], now);
    if (now.length < +file[4]) return reply(200, { received: now.length, complete: false });
    if (createHash('sha256').update(now).digest('hex') !== file[1]) { files.delete(file[1]); return reply(422, { code: 'file_mismatch', params: {} }); }
    return reply(200, { received: now.length, complete: true });
  }
  const [, session, verb] = name.match(/^sessions\/([^/]*)\/(inputs|stop)$/) ?? [];
  if (request.method !== 'POST' || authorization !== `Bearer ${token}`) return reply(401, { code: 'unpaired', params: {} });
  if (verb === 'inputs') return reply(202, { sessionId: session, branchId: request.headers['content-type'], inputId: body.toString('base64'), runId: proxy, phase: 'queued', deduplicated: false });
  if (verb === 'stop') return reply(200, { ...JSON.parse(body), branchId: undefined, stopApplied: true, outcome: 'stopping', activeRunId: session });
  reply(404, { code: 'unavailable', params: {} });
});

// ---- WebSocket ----

const frame = (opcode, payload, final = true) => {
  const body = Buffer.from(payload), long = body.length > 65535, head = Buffer.alloc(body.length < 126 ? 2 : long ? 10 : 4);
  head[0] = (final ? 0x80 : 0) | opcode;
  head[1] = body.length < 126 ? body.length : long ? 127 : 126;
  if (long) head.writeBigUInt64BE(BigInt(body.length), 2); else if (head.length === 4) head.writeUInt16BE(body.length, 2);
  return Buffer.concat([head, body]);
};
const [CONTINUE, TEXT, BINARY, CLOSE, PING, PONG] = [0, 1, 2, 8, 9, 10];
const closeCodes = new Map();      // 连接的名字 → 等它的关闭码
const closeCode = (name) => closeCodes.get(name) ?? closeCodes.set(name, Promise.withResolvers()).get(name);

server.on('upgrade', (request, socket) => {
  const [scene, path] = parse(request.url);
  const refuse = (status, extra = '', type = 'application/json') => socket.end(`HTTP/1.1 ${status} No\r\n${extra}Content-Type: ${type}\r\nContent-Length: 31\r\nConnection: close\r\n\r\n{"code":"unpaired","params":{}}`);
  socket.on('error', () => {});
  if (scene === 'silent') return;
  if (scene === 'cut') return socket.destroy();
  if (scene.startsWith('html')) return refuse(scene.slice(4), '', 'text/html; charset=utf-8');
  const ask = (challenge) => refuse(401, `WWW-Authenticate: ${challenge}\r\n`);
  if (scene.startsWith('proxy401-')) return ask(challenges[scene.slice(9)]);
  if (scene === 'empty401') return socket.end('HTTP/1.1 401 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');
  if (scene.startsWith('3')) return refuse(scene, `Location: /ok${path}\r\n`);
  if (scene === '401' || (scene === 'ok' && request.headers.authorization !== `Bearer ${token}`)) return ask(unpaired);
  if (/^\d+$/.test(scene)) return refuse(scene);
  const accept = createHash('sha1').update(request.headers['sec-websocket-key'] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
  socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${scene === 'liar' ? 'x' : accept}\r\n\r\n`);
  socket.setNoDelay();

  let name = '', muted = false, lingering = false, ponged = Promise.withResolvers();
  // 客户端发来的每条文字都是一个命令，格式是“命令 参数”
  const commands = {
    say: (text) => socket.write(frame(TEXT, text)),
    big: (count) => socket.write(frame(TEXT, '好'.repeat(count))),
    mute: () => { muted = true; },                                  // 以后不回 pong
    binary: () => socket.write(frame(BINARY, [1, 2, 3])),
    drop: (last) => { if (last) socket.write(frame(TEXT, last)); setTimeout(() => socket.destroy(), 100); },
    close: () => { lingering = true; socket.write(frame(CLOSE, [0x03, 0xe9])); },     // 说了 1001 要关，却一直不断开
    name: (text) => { name = text; },
    closed: async (other) => socket.write(frame(TEXT, String(await closeCode(other).promise))),
    // 五个字节一片，正好把汉字从中间切开；每片一个字节一个字节地写；中间插一个 ping，等到回应才往下发
    pieces: async (text) => {
      const body = Buffer.from(text), parts = [];
      for (let at = 0; at < body.length; at += 5) parts.push(body.subarray(at, at + 5));
      for (const [index, part] of parts.entries()) {
        const bytes = frame(index ? CONTINUE : TEXT, part, index === parts.length - 1);
        for (const byte of bytes) { socket.write(Buffer.from([byte])); await new Promise(setImmediate); }
        if (index === 0) { ponged = Promise.withResolvers(); socket.write(frame(PING, '在吗')); if (await ponged.promise !== '在吗') return socket.destroy(); }
      }
    },
  };

  let buffer = Buffer.alloc(0);
  socket.on('data', (data) => {
    buffer = Buffer.concat([buffer, data]);
    for (;;) {
      if (buffer.length < 2) return;
      const short = buffer[1] & 127, head = short < 126 ? 2 : short === 126 ? 4 : 10;
      if (!(buffer[1] & 128)) return socket.end(frame(CLOSE, [0x03, 0xea]));      // 客户端发的必须加掩码
      if (buffer.length < head + 4) return;
      const size = short < 126 ? short : short === 126 ? buffer.readUInt16BE(2) : Number(buffer.readBigUInt64BE(2));
      if (buffer.length < head + 4 + size) return;
      const opcode = buffer[0] & 15, mask = buffer.subarray(head, head + 4);
      const body = Buffer.from(buffer.subarray(head + 4, head + 4 + size)).map((byte, index) => byte ^ mask[index % 4]);
      buffer = buffer.subarray(head + 4 + size);
      if (opcode === CLOSE) { closeCode(name).resolve(body.readUInt16BE(0)); if (!lingering) socket.end(frame(CLOSE, body)); }
      if (opcode === PING && !muted) socket.write(frame(PONG, body));
      if (opcode === PONG) ponged.resolve(body.toString());
      if (opcode === TEXT) { const [, command, rest] = body.toString().match(/^(\w+) ?([^]*)$/); commands[command](rest); }
    }
  });
});

server.listen(0, '127.0.0.1', () => console.log(server.address().port));
process.stdin.on('end', () => process.exit()).resume();
