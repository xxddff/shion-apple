// facts about @tus/server + FileStore that decide "not stored twice" and "survives kill -9"
import { spawn } from 'node:child_process'
import { createHash, randomBytes } from 'node:crypto'
import { mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { setTimeout as sleep } from 'node:timers/promises'
import { Server } from '@tus/server'
import { FileStore } from '@tus/file-store'
const T = { 'Tus-Resumable': '1.0.0' }, dir = '.tmp/facts'; rmSync(dir, { recursive: true, force: true }); mkdirSync(dir, { recursive: true })
const sha = (d) => createHash('sha256').update(d).digest('hex')
// 1. content-derived id through namingFunction: what does a second creation do to a finished file?
const data = randomBytes(200_000), id = sha(data)
const tus = new Server({ path: '/files', datastore: new FileStore({ directory: dir }), namingFunction: (_, m) => m.sha256 })
const call = (method, path, headers = {}, body) => tus.handleWeb(new Request('http://x' + path, { method, headers: { ...T, ...headers }, body, duplex: 'half' }))
const create = () => call('POST', '/files', { 'Upload-Length': String(data.length), 'Upload-Metadata': 'sha256 ' + Buffer.from(id).toString('base64') })
await create(); await call('PATCH', '/files/' + id, { 'Upload-Offset': '0', 'Content-Type': 'application/offset+octet-stream' }, data)
console.log('1. finished file:', statSync(`${dir}/${id}`).size, 'bytes'); const again = await create()
console.log('   same file announced again ->', again.status, '; the finished file is now', statSync(`${dir}/${id}`).size, 'bytes')
// 2. kill -9 in the middle of a PATCH
rmSync(dir, { recursive: true }); const start = () => spawn(process.execPath, ['server/tus.mjs', '8711', dir], { stdio: 'ignore' })
let server = start(); await sleep(900); const big = randomBytes(20_000_000)
const at = (await fetch('http://127.0.0.1:8711/files', { method: 'POST', headers: { ...T, 'Upload-Length': String(big.length) } })).headers.get('location')
const slow = new ReadableStream({ async pull(c) { this.n ??= 0; await sleep(5); if (this.n >= big.length) return c.close(); c.enqueue(big.subarray(this.n, this.n += 200_000)) } })
const going = fetch('http://127.0.0.1:8711' + at, { method: 'PATCH', headers: { ...T, 'Upload-Offset': '0', 'Content-Type': 'application/offset+octet-stream' }, body: slow, duplex: 'half' }).catch((e) => 'broken')
await sleep(250); server.kill('SIGKILL'); await going; server = start(); await sleep(900)
const head = await fetch('http://127.0.0.1:8711' + at, { method: 'HEAD', headers: T }), offset = Number(head.headers.get('upload-offset'))
const rest = await fetch('http://127.0.0.1:8711' + at, { method: 'PATCH', headers: { ...T, 'Upload-Offset': String(offset), 'Content-Type': 'application/offset+octet-stream' }, body: big.subarray(offset) })
const file = `${dir}/${at.split('/').pop()}`
console.log('2. after kill -9 the server says', offset, 'bytes; finishing ->', rest.status, '; checksum', sha(readFileSync(file)) === sha(big) ? 'right' : 'WRONG')
// 3. a wrong byte: does anything notice?
console.log('3. checksum extension offered:', (await fetch('http://127.0.0.1:8711/files', { method: 'OPTIONS', headers: T })).headers.get('tus-extension'))
server.kill('SIGKILL'); rmSync(dir, { recursive: true, force: true }); process.exit()
