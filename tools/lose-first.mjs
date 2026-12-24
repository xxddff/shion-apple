// 只丢掉服务器说的第一句话，之后原样转。node tools/lose-first.mjs <监听> <目标>
import net from 'node:net'
const [, , listen, target] = process.argv
let lost = false
net.createServer((client) => {
  const server = net.connect(Number(target), '127.0.0.1')
  client.on('data', (data) => server.write(data))
  server.on('data', (data) => { if (!lost) { lost = true; client.resetAndDestroy(); return server.destroy() } client.write(data) })
  client.on('close', () => server.destroy()); server.on('close', () => client.destroy())
  client.on('error', () => {}); server.on('error', () => {})
}).listen(Number(listen), '127.0.0.1')
