// 联调用：起 shion-reborn 里真的服务端，只把模型换成离线替身，说什么由提问决定。LiveTests.swift 这样启动它：
//   node live.mjs <shion-reborn 的目录> <数据目录> <端口，0 是随便挑一个> [每秒几个字]
import { pathToFileURL } from 'node:url';
const [, , dir, home, port, speed = '60'] = process.argv;
const at = (path) => import(pathToFileURL(`${dir}/${path}`));
const { start } = await at('src/server.ts');
const { Devices } = await at('src/devices.ts');
const { createModels, fauxAssistantMessage, fauxProvider } = await at('node_modules/@earendil-works/pi-ai/dist/index.js');

const models = createModels();
const fake = fauxProvider({ provider: 'sample', models: [{ id: 'local', name: '离线' }, { id: 'other', name: '另一个' }], tokensPerSecond: +speed, tokenSize: { min: 1, max: 2 } });
const answer = (context) => {
  const last = context.messages.findLast((m) => m.role === 'user');
  const text = typeof last.content === 'string' ? last.content : last.content.filter((p) => p.type === 'text').map((p) => p.text).join('');
  const count = text.match(/数到 (\d+)/);
  if (/答不出来/.test(text)) return fauxAssistantMessage('', { stopReason: 'error', errorMessage: 'offline failure' });
  return fauxAssistantMessage(count ? Array.from({ length: +count[1] }, (_, i) => `${i + 1}📝`).join(' ') : `收到：${text}`);
};
fake.setResponses(Array.from({ length: 100_000 }, () => answer));
models.setProvider(fake.provider);
const selections = ['local', 'other'].map((id) => ({ id, provider: 'sample', modelId: id, account: 'demo', billing: 'offline' }));
const service = await start({ home, models, selections, port: +port });
const devices = new Devices(home);
console.log(`好了 ${service.port} ${devices.issueCode()}`);
devices.close();
process.once('SIGTERM', async () => { await service.close(); process.exit(); });
process.stdin.on('end', () => process.exit()).resume();
