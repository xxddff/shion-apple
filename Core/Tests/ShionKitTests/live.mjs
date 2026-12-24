// 联调用：起 shion-reborn 里真的服务端，只把模型换成离线替身，说什么由提问决定。LiveTests.swift 这样启动它：
//   node live.mjs <shion-reborn 的目录> <数据目录> <端口，0 是随便挑一个> [每秒几个字]
import { existsSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const [, , dir, home, port, speed = '60'] = process.argv;
const at = (path) => import(pathToFileURL(`${dir}/${path}`));
const { start } = await at('src/server.ts');
const { Devices } = await at('src/devices.ts');
const { createModels, fauxAssistantMessage, fauxProvider, fauxText, fauxToolCall } = await at('node_modules/@earendil-works/pi-ai/dist/index.js');

const models = createModels();
const fake = fauxProvider({ provider: 'sample', models: [{ id: 'local', name: '离线' }, { id: 'other', name: '另一个' }], tokensPerSecond: +speed, tokenSize: { min: 1, max: 2 } });
// 本机固定的几条查询，不联网。旧一点的服务端没有，就不查。
const search = existsSync(`${dir}/src/demo-search.ts`) ? await at('src/demo-search.ts') : null;
const answer = (context) => {
  const last = context.messages.findLast((m) => m.role === 'user');
  const parts = typeof last.content === 'string' ? [last.content] : last.content.filter((p) => p.type === 'text').map((p) => p.text);
  // 带来的文件跟在用户的话后面，每份一段 JSON。读得到的，把里面的暗号念出来
  const isFile = (part) => part.startsWith('{"attachment"');
  const text = parts.filter((part) => !isFile(part)).join('');
  const codes = parts.filter(isFile).map((part) => JSON.parse(part).text?.match(/暗号 (\d+)/)?.[1]).filter(Boolean);
  if (search && /先查/.test(text) && context.messages.at(-1).role === 'user') {
    const queries = search.sampleQueries.slice(0, 1 + (text.length % 2));
    return fauxAssistantMessage([fauxText('先查一下。'), ...queries.map((query) => fauxToolCall('demo_search', { query }))], { stopReason: 'toolUse' });
  }
  const count = text.match(/数到 (\d+)/);
  if (/答不出来/.test(text)) return fauxAssistantMessage('', { stopReason: 'error', errorMessage: 'offline failure' });
  return fauxAssistantMessage((count ? Array.from({ length: +count[1] }, (_, i) => `${i + 1}📝`).join(' ') : `收到：${text}`) + codes.map((code) => ` 暗号 ${code}`).join(''));
};
fake.setResponses(Array.from({ length: 100_000 }, () => answer));
models.setProvider(fake.provider);
const selections = ['local', 'other'].map((id) => ({ id, provider: 'sample', modelId: id, account: 'demo', billing: 'offline' }));
const service = await start({ home, models, registry: search?.demoRegistry(120), selections, port: +port });
const devices = new Devices(home);
console.log(`好了 ${service.port} ${devices.issueCode()}`);
devices.close();
process.once('SIGTERM', async () => { await service.close(); process.exit(); });
process.stdin.on('end', () => process.exit()).resume();
