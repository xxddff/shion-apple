// 走一遍用的工具：跑命令、看、点、拍、记。每条命令都有时限，一步坏了不连累后面。
import { spawnSync } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';

export const HOME = homedir(), OUT = process.env.OUT, W = process.env.W, PW = process.env.PW;
export const APPNAME = 'ShionReborn', APP = '/Applications/ShionReborn.app', ID = 'org.shion.reborn.mac';
for (const dir of [W, `${OUT}/pics`, `${OUT}/texts`, `${OUT}/logs`]) mkdirSync(dir, { recursive: true });

const t0 = Date.now(), pace = +(process.env.PACE ?? 1);                  // 在 Linux 上排演时走快些
export const clock = () => { const s = Math.round((Date.now() - t0) / 1000); return `${String(Math.floor(s / 60)).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`; };
const stars = [];
export const say = (text) => { const line = `${clock()} ${text}`; console.log(line); appendFileSync(`${OUT}/steps.txt`, line + '\n'); if (String(text).startsWith('★')) stars.push(line); };
/// 要紧的几句，最后再合在一起念一遍。
export const recap = () => { say(''); say('==== 要紧的几句'); for (const line of stars) { console.log(line); appendFileSync(`${OUT}/steps.txt`, line + '\n'); } };
export const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms * pace);

export function run(cmd, args = [], { timeout = 12000, env, cwd } = {}) {
  const r = spawnSync(cmd, args, { timeout, env: { ...process.env, ...env }, cwd, encoding: 'utf8', maxBuffer: 64 << 20, killSignal: 'SIGKILL' });
  return { ok: r.status === 0, out: `${r.stdout ?? ''}${r.stderr ?? ''}`.trim(), why: r.error ? r.error.code ?? String(r.error) : r.signal ?? r.status };
}
export const sh = (line, more) => run('bash', ['-c', line], more);
export const ui = (...args) => run(`${W}/ui`, args.map(String), { timeout: 25000 });
export function until(test, seconds, gap = 250) {
  const end = Date.now() + seconds * 1000 * pace;
  for (;;) { const got = test(); if (got) return got; if (Date.now() > end) return undefined; sleep(gap); }
}

// 谁在跑
export const pidOf = (name) => run('pgrep', ['-nx', name]).out.split('\n').pop() || '0';
export const app = () => pidOf(APPNAME);
export const finder = () => pidOf('Finder');
export const windows = () => ui('windows').out.split('\n').filter(Boolean).map((l) => {
  const [layer, owner, pid, id, box, title] = l.split(' | '); const [x, y, w, h] = (box ?? '').split(' ').map(Number);
  return { layer: +layer, owner, pid, id, x, y, w, h, title };
});
/// 系统弹在最前面、等人答的那一个：要密码的、问钥匙串的、问麦克风的、门卫的。
export const guard = () => {
  const all = windows().filter((x) => x.w > 180 && x.w < 1000 && x.h > 90 && x.pid !== app());
  return all.find((x) => x.layer > 7 && !/Dock|Window Server|程序坞|控制中心|Control Cent|Spotlight|聚焦|SystemUIServer|TextInput|文本输入|^通知中心|^Notification ?Center/.test(x.owner))
    ?? all.find((x) => /SecurityAgent|coreaut|UserNotificationCenter|CoreServicesUIAgent/i.test(x.owner));
};
/// 弹窗上写着什么：字和按钮。
export const words = (w) => ui('see', w.pid).out.split('\n').filter((l) => /StaticText|Button|TextField/.test(l)).map((l) => l.trim().replace(/ \([-\d, x]+\)$/, '').replace(/#\S+ /, '')).join(' ¦ ');

// 键盘
const K = { return: 36, delete: 51, esc: 53, a: 0, q: 12, w: 13, down: 125 };
export const key = (name, ...mods) => ui('key', K[name], ...mods);
export const type = (text) => ui('type', text);
export const retype = (text) => { key('a', 'cmd'); sleep(120); key('delete'); sleep(120); type(text); };

// 拍。整屏一张小的，看全貌；主窗口一张 2 倍的，看细处。顺手把窗口里的字也存下来。
let count = 0;
const region = (pid) => {
  const mine = windows().filter((w) => w.pid === pid && w.w > 200 && w.h > 50 && w.layer < 20).sort((a, b) => b.w * b.h - a.w * a.h)[0];
  if (!mine) return;
  const x = Math.max(0, mine.x - 24), y = Math.max(0, mine.y - 16);
  return [x, y, mine.w + mine.x - x + 24, mine.h + mine.y - y + 24].join(',');
};
export function shot(name, { near = true } = {}) {
  const base = `${String(++count).padStart(3, '0')}-${name}`, full = `${W}/full.png`;
  run('screencapture', ['-x', full]);
  run('sips', ['-Z', '1512', '-s', 'format', 'jpeg', '-s', 'formatOptions', '82', full, '--out', `${OUT}/pics/${base}.jpg`]);
  const box = near ? region(app()) : undefined;
  if (box) { run('screencapture', ['-x', '-R', box, `${OUT}/pics/${base}-near.png`]); writeFileSync(`${OUT}/texts/${base}.txt`, ui('see', app()).out + '\n'); }
  say(`［图 ${base}］`);
}

// 点。点不到就说，不停下来
export const click = (want, who = app()) => { const r = ui('click', who, want); say(r.ok ? r.out.split('\n').join(' ') : `点不到 ${want}：${r.out.slice(0, 200)}`); return r.ok; };
export const has = (want, who = app()) => ui('find', who, want).ok;
export const wait = (want, seconds, who = app()) => { const r = run(`${W}/ui`, ['wait', who, want, String(seconds)], { timeout: (seconds + 12) * 1000 }); say(r.out.slice(0, 300) || `等 ${want} 没跑完：${r.why}`); return r.ok; };

// 一节一节走。超过时限的，后面几步不做了
export function section(title, seconds, body) {
  const began = Date.now(); say(''); say(`==== ${title}`);
  const step = (what, act) => {
    if (Date.now() - began > seconds * 1000) throw new Error(`这一节 ${seconds} 秒到了，停在：${what}`);
    say(`— ${what}`);
    try { return act(); } catch (error) { say(`  这一步出错：${error.message}`); try { shot('出错'); } catch {} }
  };
  try { body(step); } catch (error) { say(`!!! ${error.stack?.split('\n').slice(0, 3).join(' ') ?? error}`); try { shot('停下'); } catch {} }
  say(`==== 用了 ${Math.round((Date.now() - began) / 1000)} 秒`);
}

// App
export function launch() {
  run('open', [APP]);
  const ok = until(() => { const p = app(); return p !== '0' && windows().some((w) => w.pid === p && w.layer === 0 && w.w > 300); }, 15);
  sleep(1200); say(ok ? '打开了' : '15 秒内没看到窗口');
  return ok;
}
export function quit() {
  if (app() === '0') return;
  run('open', [APP]); sleep(500); key('q', 'cmd');
  if (!until(() => app() === '0', 6)) { say('⌘Q 之后还在，强行结束'); run('pkill', ['-x', APPNAME]); sleep(1500); }
}
export { existsSync, readFileSync, writeFileSync };
