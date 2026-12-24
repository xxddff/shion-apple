// 收下请求就再也不说话的服务器，也不关连接。node tools/silent.mjs <端口> <最多收多少字节，之后不再读>
import net from 'node:net'
const [, , port, most] = process.argv
net.createServer((socket) => { let got = 0; socket.on('error', () => {}); socket.on('data', (data) => { got += data.length; if (got >= Number(most)) socket.pause() }) }).listen(Number(port), '127.0.0.1')
