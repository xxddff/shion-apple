// 收文件。编号就是内容的 SHA-256，磁盘上的 .part 有多长，就是到了多少。
//   POST /files/<sha256>?from=<从第几个字节起>&size=<总长>   正文：从那里起的一段，可以是空的
//   -> 200 {received, complete}   422 收齐了但内容对不上编号，已删
import { createHash } from 'node:crypto'
import { constants, createReadStream, mkdirSync } from 'node:fs'
import { open, rename, rm, stat, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { Hono } from 'hono'

export function files(dir: string, largest = 4 * 1024 ** 3) {
  mkdirSync(dir, { recursive: true })
  const length = async (path: string) => (await stat(path).catch(missing))?.size
  return new Hono().post('/files/:id{[0-9a-f]{64}}', async (c) => {
    const id = c.req.param('id'), done = join(dir, id), part = `${done}.part`
    const from = Number(c.req.query('from')), size = Number(c.req.query('size'))
    if (!Number.isSafeInteger(from) || !Number.isSafeInteger(size) || from < 0 || from > size) return c.json({ error: 'range' }, 400)
    if (size > largest) return c.json({ error: 'too large' }, 413)
    const had = await length(part) ?? 0   // 先看 .part 再看成品：反过来的话，中间正好改了名就会从头再收一遍
    if (await length(done) !== undefined) return c.json({ received: size, complete: true })

    // 中间不能空着，所以 from 不能超过已有的；往回重叠没关系：编号相同内容就相同，同一个位置写的总是同样的字节。
    // 所以不用上锁，几条连接同时写、旧连接迟到都不要紧；只是不能清空别人写过的（所以不用 'w'）。
    if (from <= had && c.req.raw.body && c.req.header('content-length') !== '0') {
      const file = await open(part, had ? 'r+' : constants.O_CREAT | constants.O_WRONLY)
      await pipeline(Readable.fromWeb(c.req.raw.body as any), file.createWriteStream({ start: from, flush: true }))
    }
    const received = await length(part) ?? 0
    if (received < size) return c.json({ received, complete: false })

    if (!size) await writeFile(part, '')   // 空文件没有正文，也就还没有 .part
    const hash = createHash('sha256')
    await pipeline(createReadStream(part), hash)
    if (hash.digest('hex') !== id) { await rm(part, { force: true }); return c.json({ error: 'digest' }, 422) }
    await rename(part, done)
    // 回答 complete 之后 Mac 就会删掉它那一份，所以改名也要先落盘
    const folder = await open(dir); await folder.sync().finally(() => folder.close())
    return c.json({ received, complete: true })
  })
}

const missing = (error: NodeJS.ErrnoException) => { if (error.code !== 'ENOENT') throw error; return undefined }
