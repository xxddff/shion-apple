// 一张固定的自签证书管不管用：换版以后，钥匙串、麦克风、门卫各怎么说。先拿临时签名做对照，再换固定签名，每一步拍下来。
// 环境变量：OUT 放结果，W 放临时的（sign.sh 签好的几份也在里面），PW 是试验钥匙串的密码，当场生成
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { appendFileSync, mkdirSync, openSync } from 'node:fs';
import { APP, APPNAME, ID, OUT, PW, W, app, click, existsSync, finder, guard, has, key, launch, quit, readFileSync, recap, retype, run, say, section, sh, shot, sleep, type, ui, until, wait, windows, words, writeFileSync } from './kit.mjs';

const HERE = new URL('.', import.meta.url).pathname.replace(/\/$/, ''), PORT = process.env.PORT ?? '18990';
const NAME = { temp: '临时签名', fixed: '固定签名', short: '几分钟就过期的证书签的' }, VERSION = { 1: '甲', 2: '乙', 3: '丙' };
const oneLine = (text) => text.trim().split('\n').join('⏎');
/// 签名是谁的，从装着的那一份上现读，免得哪一步没签成、名目却写错了。
const signer = (path) => { const out = run('codesign', ['-d', '--verbose=4', path], { timeout: 20000 }).out; return `签名 ${/Signature=adhoc/.test(out) ? '临时' : out.match(/Authority=(.*)/)?.[1] ?? '没有'}，指纹 ${(out.match(/^CDHash=(.*)$/m)?.[1] ?? '没有').slice(0, 12)}`; };

// ———— 替身服务端：照公开的协议应答，记下连上来的带没带对凭据
const talk = `${OUT}/logs/standin.txt`, pipe = openSync(talk, 'a');
const standin = spawn('python3', ['-u', `${HERE}/standin.py`, PORT], { stdio: ['ignore', pipe, pipe], detached: true }); standin.unref();
const links = () => (readFileSync(talk, 'utf8').match(/连上了，凭据对/g) ?? []).length;
// ———— 系统自己的日志，只留和这几个程序有关的
const logs = [];
function listen(file, predicate) {
  const child = spawn('sudo', ['/usr/bin/log', 'stream', '--info', '--debug', '--style', 'compact', '--predicate', predicate], { stdio: ['ignore', openSync(`${W}/${file}`, 'a'), 'ignore'], detached: true });
  child.on('error', () => {}); child.unref(); logs.push(child);
}

// ———— 真的 App：装、开、配对
function put(kind, n) {
  quit(); run('rm', ['-rf', APP]);
  const r = run('ditto', [`${W}/${kind}/${n}/${APPNAME}.app`, APP], { timeout: 60000 }), info = (k) => run('plutil', ['-extract', k, 'raw', '-o', '-', `${APP}/Contents/Info.plist`]).out;
  say(r.ok ? `装上${NAME[kind]}的${VERSION[n]}版：第 ${info('CFBundleVersion')} 次构建，${info('ShionBuildRevision').slice(0, 7)}，${signer(APP)}` : `没装上：${r.out}`);
}
/// 打开 App，看系统问不问。问了就拍下来，返回弹窗；没问就等它自己连上，再多看三秒。
function open(what) {
  const before = links(); spawn('open', [APP], { stdio: 'ignore', detached: true }).on('error', () => {}).unref();
  const first = until(() => guard() ?? (links() > before && 'in'), 20), asked = first?.pid ? first : (sleep(3000), guard());
  sleep(1200); shot(what, { near: !asked });
  say(asked ? `★ ${what}：系统问了　${words(asked)}` : `★ ${what}：${first ? '系统没问，App 自己读到凭据，连上了' : '20 秒里没问，也没连上'}`);
  return asked;
}
/// 填密码，点“始终允许”。问几次答几次，最多三次。
function always(w) {
  const before = links();
  for (let i = 1; i <= 3 && w; i++) { type(PW); sleep(300); say(ui('click', w.pid, '^(始终允许|Always Allow)$').out); sleep(2500); w = guard(); if (w) say(`又问了一次：${words(w)}`); }
  say(until(() => links() > before, 10) ? '点了“始终允许”，App 连上了' : '点了“始终允许”，还没连上');
}
const deny = (w) => { say(ui('click', w.pid, '^(拒绝|Deny)$').out); sleep(1200); if (guard()) { sh('sudo pkill -9 -x SecurityAgent'); sleep(1200); } };
function pair(name) {
  launch(); click('#shion.sidebar.pairingStatus') || click('#shion.desk.floatingPairing'); if (!until(() => has('@AXSheet'), 4)) say('配对那一页没打开');
  for (const [field, text] of [['address', `http://127.0.0.1:${PORT}`], ['code', 'trial-only-trial-only-']]) { click(`#shion.pairing.${field}`); sleep(200); retype(text); sleep(200); }
  click('#shion.pairing.submit'); wait('已成功配对', 15); sleep(500); shot(name); click('#shion.pairing.done'); sleep(700);
}
/// 钥匙串里那一条的名单：谁不用问就能读、分在哪一区。只看名单，不读内容。
function acl(name, service = ID) {
  const all = run('security', ['dump-keychain', '-a', 'trial.keychain-db'], { timeout: 15000 }).out;
  const mine = all.split(/^keychain: /m).find((b) => b.includes(`"svce"<blob>="${service}"`)); if (!mine) return say(`钥匙串里没有 ${service} 这一条`);
  writeFileSync(`${OUT}/logs/acl-${name}.txt`, mine);
  for (const entry of mine.split(/^ +entry \d+:/m).slice(1)) {
    const may = entry.match(/authorizations \(\d+\): *(.*)/)?.[1] ?? '', about = (entry.match(/description: *([\s\S]*?)\n\s*applications/)?.[1] ?? '').trim();
    if (/partition_id/.test(may)) {
      const text = /^(0x)?[0-9a-f\s]{40,}$/i.test(about) ? Buffer.from(about.replace(/^0x|\s/gi, ''), 'hex').toString('utf8') : about, list = [...text.matchAll(/<string>(.*?)<\/string>/g)].map((m) => m[1]);
      say(`  名单上的分区：${list.length ? list.join('、') : text.slice(0, 400)}`);
    } else if (/decrypt/.test(may)) say(`  名单上的程序：${entry.slice(entry.indexOf('applications')).replace(/\s+/g, ' ').trim().slice(0, 900)}`);
  }
}

// ======================================================================

section('准备', 120, (step) => {
  step('这台机器', () => {
    for (const line of ['sw_vers', 'csrutil status', 'spctl --status']) say(`$ ${line} → ${oneLine(sh(line + ' 2>&1').out)}`);
    say(`打开门卫：${oneLine(sh('sudo spctl --global-enable 2>&1; spctl --status 2>&1').out)}`);
  });
  step('默认钥匙串换成密码已知的，和登录钥匙串放在同一个文件夹里', () =>
    say(oneLine(sh(`security create-keychain -p ${PW} trial.keychain-db 2>&1; security list-keychains -d user -s trial.keychain-db login.keychain-db 2>&1; security default-keychain -d user -s trial.keychain-db 2>&1; security set-keychain-settings trial.keychain-db 2>&1; security lock-keychain trial.keychain-db; security unlock-keychain -p ${PW} trial.keychain-db 2>&1 && echo 密码对得上; security default-keychain; security list-keychains`).out)));
  step('系统语言换成简体中文', () => {
    sh('defaults write -g AppleLanguages -array zh-Hans-CN en-US; defaults write -g AppleLocale -string zh_CN; killall cfprefsd; sleep 1; killall Finder Dock SystemUIServer ControlCenter 2>/dev/null; pkill -9 -f "CoreServicesUIAgent[.]app/"; pkill -9 -x UserNotificationCenter; launchctl kickstart -k gui/$(id -u)/com.apple.coreservices.uiagent; sleep 3', { timeout: 30000 });
    shot('桌面');
  });
  listen('securityd.log', 'process == "securityd" OR process == "SecurityAgent"'); listen('tcc.log', 'subsystem == "com.apple.TCC"');
  say(until(() => existsSync(talk) && /开在/.test(readFileSync(talk, 'utf8')), 8) ? '替身服务端开了' : '替身服务端没开起来');
});

section('对照：临时签名，换一版，再换一版', 260, (step) => {
  step('甲版，配对', () => { put('temp', 1); pair('临时签名甲-配好'); acl('1-临时签名甲配好'); quit(); });
  step('换成乙版，打开', () => { put('temp', 2); const w = open('临时签名甲换乙'); if (w) always(w); acl('2-临时签名乙'); quit(); });
  step('再换成丙版，打开', () => { put('temp', 3); const w = open('临时签名乙换丙'); if (w) always(w); acl('3-临时签名丙'); quit(); });
});

section('固定签名：从临时签名的包升上来，再换两版', 300, (step) => {
  step('换成固定签名的甲版', () => { put('fixed', 1); const w = open('临时签名换到固定签名甲'); if (w) always(w); acl('4-固定签名甲'); quit(); });
  step('同一版，退出再打开', () => { const w = open('固定签名甲再开一次'); if (w) always(w); quit(); });
  step('换成固定签名的乙版', () => { put('fixed', 2); const w = open('固定签名甲换乙'); if (w) always(w); acl('5-固定签名乙'); quit(); });
  step('再换成固定签名的丙版', () => { put('fixed', 3); const w = open('固定签名乙换丙'); if (w) always(w); acl('6-固定签名丙'); quit(); });
});

section('固定签名：第一次装就是它，配好再换版', 180, (step) => {
  step('删掉旧的那条，用甲版重新配对', () => { say(oneLine(run('security', ['delete-generic-password', '-s', ID, 'trial.keychain-db']).out).slice(0, 120)); put('fixed', 1); pair('固定签名甲-配好'); acl('7-固定签名甲配好'); quit(); });
  step('换成乙版，打开', () => { put('fixed', 2); const w = open('固定签名甲配好换乙'); if (w) always(w); acl('8-固定签名乙'); quit(); });
});

// ———— 只问麦克风的小 App。换版就是换掉同一个位置上的那一份
let heard = 0, asks = 0;
function mic(kind, n, what) {
  const at = '/Applications/MicTry.app', file = `${W}/mic-${++asks}.txt`, said = () => existsSync(file) ? readFileSync(file, 'utf8').trim() : '';
  run('rm', ['-rf', at]); run('ditto', [`${W}/mic/${kind}${n}.app`, at]); const by = signer(at); if (kind !== 'temp' && !/Shion Trial/.test(by)) return say(`${what}：这份没签成（${by}），不看了`); spawn('open', ['-n', at, '--args', file], { stdio: 'ignore', detached: true }).on('error', () => {}).unref();
  const first = until(() => guard() ?? (/回答/.test(said()) && 'done'), 20);
  if (first?.pid) { sleep(1000); shot(`麦克风-${what}`, { near: false }); say(`弹窗：${words(first)}`); say(ui('click', first.pid, '^(允许|好|Allow|OK)$').out); until(() => /回答/.test(said()), 8); }
  say(`★ 麦克风，${what}（${by}）：${first?.pid ? '系统问了，点了允许' : first ? '系统没问' : '20 秒里没有动静'}　〔${oneLine(said()) || '小 App 什么都没写'}〕`);
  run('pkill', ['-x', 'MicTry']); sleep(800);
  const rows = sh(`sudo sqlite3 "$HOME/Library/Application Support/com.apple.TCC/TCC.db" "select client, client_type, auth_value, auth_reason, coalesce(hex(csreq), '') from access where service='kTCCServiceMicrophone' and client like '%mictry%'"`).out;
  for (const row of rows.split('\n').filter(Boolean)) {
    const [client, , value, reason, hex] = row.split('|'); if (hex === undefined) { say(`  权限库：${row}`); continue; }
    writeFileSync(`${W}/csreq`, Buffer.from(hex, 'hex')); say(`  权限库记着：${client} 给了 ${value}（2 是允许），缘由 ${reason}，认的是：${oneLine(run('csreq', ['-r', `${W}/csreq`, '-t']).out)}`);
  }
  const all = existsSync(`${W}/tcc.log`) ? readFileSync(`${W}/tcc.log`, 'utf8') : '', fresh = all.slice(heard).split('\n').filter((l) => /mictry/i.test(l)); heard = all.length;
  appendFileSync(`${OUT}/logs/tcc.txt`, `######## ${what}\n${fresh.join('\n')}\n`);
  for (const line of fresh.filter((l) => /code requirement|csreq/i.test(l)).slice(0, 3)) say(`  系统日志：${line.slice(0, 420)}`);
}
section('麦克风：一路换版，看还问不问', 260, (step) => {
  say(oneLine(sh('tccutil reset Microphone org.example.mictry 2>&1').out));
  for (const [kind, n, what] of [['temp', 1, '临时签名甲，头一回'], ['temp', 2, '临时签名甲换乙'], ['fixed', 1, '临时签名换到固定签名甲'], ['fixed', 2, '固定签名甲换乙'], ['fixed', 1, '固定签名换回甲']]) step(what, () => mic(kind, n, what));
  step('快过期的证书签的甲，先给上', () => { say(oneLine(sh('tccutil reset Microphone org.example.mictry 2>&1').out)); mic('short', 1, '快过期的证书签的甲，头一回'); });
});

// ———— 从网上下载来的样子
const mark = () => `0083;${Math.floor(Date.now() / 1000).toString(16)};Safari;${randomUUID().toUpperCase()}`;
const tidy = () => { sh(`osascript -e 'tell application "Finder" to close every window' 2>&1`, { timeout: 8000 }); sleep(500); };
function drag() {                                                       // 在访达开着的那个窗口里，把 App 拖到“应用程序”上
  const mount = windows().find((w) => w.pid === finder() && w.layer === 0 && w.w > 100 && w.w < 1500 && /Shion Reborn/.test(w.title)); if (!mount) return say('没见到 DMG 的窗口');
  const at = (id) => { const m = ui('see', finder()).out.split('\n').find((l) => l.includes(`Image #${id} `))?.match(/\((-?\d+),(-?\d+) (\d+)x(\d+)\)/); if (m) { const [x, y, w, h] = m.slice(1).map(Number); return [x + w / 2, y + h / 2]; } };
  const from = at(APPNAME), to = at('Applications'); if (from && to) ui('drag', ...from, ...to); else say('没找到图标');
}
section('门卫：下载来的安装包，双击打开', 300, (step) => {
  for (const kind of ['fixed', 'temp']) {
    const stage = `${W}/dmg-${kind}`, dmg = `${stage}.dmg`, volume = '/Volumes/Shion Reborn';
    step(`${NAME[kind]}：做成 DMG，带上“从网上下载”的标记，拖进“应用程序”`, () => {
      quit(); run('rm', ['-rf', APP]); mkdirSync(stage, { recursive: true }); run('ditto', [`${W}/${kind}/3/${APPNAME}.app`, `${stage}/${APPNAME}.app`], { timeout: 60000 }); run('ln', ['-s', '/Applications', `${stage}/Applications`]);
      const made = run('hdiutil', ['create', '-volname', 'Shion Reborn', '-srcfolder', stage, '-ov', '-format', 'UDZO', dmg], { timeout: 90000 }); if (!made.ok) say(made.out);
      run('xattr', ['-w', 'com.apple.quarantine', mark(), dmg]); tidy(); run('open', [dmg]); until(() => existsSync(`${volume}/${APPNAME}.app`), 40); sleep(3500); drag();
      if (!until(() => existsSync(`${APP}/Contents/MacOS/${APPNAME}`) && run('codesign', ['--verify', '--deep', APP], { timeout: 30000 }).ok, 25)) { say('没拖成，改用命令拷'); run('rm', ['-rf', APP]); run('ditto', [`${volume}/${APPNAME}.app`, APP], { timeout: 60000 }); }
      if (!run('xattr', ['-p', 'com.apple.quarantine', APP]).ok) { say('标记没跟过来，补上'); run('xattr', ['-w', 'com.apple.quarantine', mark(), APP]); }
      say(`App 上的标记：${run('xattr', ['-p', 'com.apple.quarantine', APP]).out}`); tidy(); run('hdiutil', ['detach', volume], { timeout: 30000 });
      const r = run('spctl', ['-a', '-t', 'exec', '-vv', APP], { timeout: 40000 }); say(`★ ${NAME[kind]}，spctl -a -t exec -vv：${oneLine(r.out)}（退出码 ${r.why}）`);
    });
    step(`${NAME[kind]}：在“应用程序”里双击它`, () => {
      run('open', ['-R', APP]); sleep(3000); shot(`门卫-${NAME[kind]}-双击前`, { near: false });
      let r = ui('double', finder(), `#${APPNAME}`); if (!r.ok) r = ui('double', finder(), `^${APPNAME}$`); say(r.out || '没双击成');
      const w = until(() => guard() ?? (windows().some((x) => x.pid === app() && x.w > 300 && x.layer === 0) && { owner: '它自己' }), 20); sleep(1200); shot(`门卫-${NAME[kind]}-双击以后`, { near: false });
      say(`★ ${NAME[kind]}，双击打开：${w?.pid ? words(w) : w ? '直接开了，没拦' : '什么都没出来'}`);
      if (w?.pid) { say(ui('click', w.pid, '^(完成|好|Done|OK)$').out); sleep(1000); } else quit();
    });
    tidy(); run('rm', ['-rf', APP]);
  }
});

section('小程序：同一个写法，再试“任何程序都能读”的一条', 150, (step) => {
  const tool = (kind, n, verb) => { const r = run(`${W}/key/${kind}${n}`, [verb], { timeout: 6000 }), w = guard(); return [oneLine(r.out) || '没回来', w]; };
  for (const kind of ['temp', 'fixed']) for (const [verb, how] of [['add', '照常写的'], ['open', '写成任何程序都能读的']]) step(`${NAME[kind]}，甲${how}，乙去读`, () => {
    say(`甲是${signer(`${W}/key/${kind}1`)}，乙是${signer(`${W}/key/${kind}2`)}`); say(`甲写：${tool(kind, 1, verb)[0]}`); acl(`小程序-${kind}-${verb}`, 'org.example.keytry');
    const [text, w] = tool(kind, 2, 'read'); if (w) shot(`小程序-${NAME[kind]}-${how}`, { near: false });
    say(`★ 小程序，${NAME[kind]}，${how}，乙去读：${w ? `系统问了　${words(w)}` : `系统没问　${text}`}`); if (w) deny(w);
    say(`甲删：${tool(kind, 1, 'delete')[0]}`);
  });
  step('数据保护钥匙串', () => { for (const kind of ['temp', 'fixed']) say(`★ 数据保护钥匙串，${NAME[kind]}：${tool(kind, 1, 'modern')[0]}`); });
});

section('证书过期以后', 700, (step) => {
  if (!existsSync(`${W}/short-end`)) return say('没有那张证书');
  const left = +readFileSync(`${W}/short-end`, 'utf8') * 1000 + 5000 - Date.now(); say(left > 0 ? `还有 ${Math.round(left / 1000)} 秒过期，等着` : `已经过期 ${Math.round(-left / 1000)} 秒`); if (left > 0) sleep(left);
  step('签过的还验得过吗', () => say(`★ 过期以后 codesign --verify：${oneLine(run('codesign', ['--verify', '--strict', '--verbose=2', `${W}/mic/short1.app`], { timeout: 20000 }).out)}`));
  step('装着的那一版再打开', () => mic('short', 1, '证书过期以后，装着的甲再开'));
  step('换成过期之前签的乙', () => mic('short', 2, '证书过期以后，甲换乙'));
});

for (const [from, to, about] of [['securityd.log', 'securityd.txt', /partition|org\.shion|keytry|ShionReborn/i]]) if (existsSync(`${W}/${from}`)) writeFileSync(`${OUT}/logs/${to}`, readFileSync(`${W}/${from}`, 'utf8').split('\n').filter((l) => about.test(l)).slice(-600).join('\n') + '\n');
quit(); for (const child of [...logs, standin]) { try { process.kill(child.pid); } catch {} }
sh('sudo pkill -x log; security delete-keychain trial.keychain-db');
recap(); say('走完了');
