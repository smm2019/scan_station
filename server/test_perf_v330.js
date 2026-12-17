// ㉞v330 性能治理验收（用户实诉"网络正常但打开任何界面慢、健康分90+糊弄"→彻底解决+参数可自定义）：
// 覆盖：①备份免读盘（内存态脱敏，不再 readFileSync+parse 主库）②健康分体感延迟三分项+曲线项真扣分
// ③大响应gzip（开关/阈值/客户端协商/小响应不压）④参数接线（合并窗/副本节流/备份间隔份数/OPS窗口）
// ⑤数据治理（seenIn/seenOut/ledgerTomb/agvArch 超期先写档后删，幂等）。
// 夹具：test_conc_kit_v172 startInstance（生产库隔离副本，断外联）；治理段用 vm 抽函数+冻结夹具，零写生产。
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const zlib = require('zlib');
const http = require('http');
const kit = require('./test_conc_kit_v172');
/* 原始 http GET（取未经 fetch 自动解压的原始字节，验 gzip 魔数与压缩比） */
function rawGet(port, p, ae) { return new Promise((res, rej) => { http.get({ host: '127.0.0.1', port, path: p, headers: { 'Accept-Encoding': ae } }, (r) => { const c = []; r.on('data', (d) => c.push(d)); r.on('end', () => res({ status: r.statusCode, headers: r.headers, buf: Buffer.concat(c) })); }).on('error', rej); }); }

const SRC = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8').replace(/\r\n/g, '\n');
const PORT = Number(process.env.PERF_V330_PORT || 8431);
const PW = 'Pv330#Pass1';
let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? '✅' : '❌'} ${n}${i !== undefined ? '  [' + String(i).slice(0, 120) + ']' : ''}`); };

// 括号配对抽取（与 v174e 同法）：从声明起点到首个括号平衡点
function grab(name) {
  const pats = ['function ' + name + '(', 'const ' + name + ' =', 'const ' + name + '='];
  let st = -1; for (const p of pats) { const i = SRC.indexOf(p); if (i >= 0) { st = i; break; } }
  if (st < 0) throw new Error('找不到 ' + name);
  let depth = 0, seen = false, i = st, inS = null, esc = false, inLC = false, inBC = false, inRE = false;
  for (; i < SRC.length; i++) {
    const ch = SRC[i], nx = SRC[i + 1];
    if (inLC) { if (ch === '\n') inLC = false; continue; }
    if (inBC) { if (ch === '*' && nx === '/') { inBC = false; i++; } continue; }
    if (inS) { if (esc) esc = false; else if (ch === '\\') esc = true; else if (ch === inS) inS = null; continue; }
    if (inRE) { if (esc) esc = false; else if (ch === '\\') esc = true; else if (ch === '[') { i = SRC.indexOf(']', i); if (i < 0) return SRC.slice(st, i); } else if (ch === '/') inRE = false; continue; }
    if (ch === '/' && nx === '/') { inLC = true; i++; continue; }
    if (ch === '/' && nx === '*') { inBC = true; i++; continue; }
    if (ch === '"' || ch === "'" || ch === '`') { inS = ch; continue; }
    if (ch === '/' && seen === false) { inRE = true; continue; }
    if (ch === '{') { depth++; seen = true; }
    else if (ch === '}') { depth--; if (seen && depth === 0) return SRC.slice(st, i + 1); }
    else if (ch === ';' && depth === 0 && !seen) return SRC.slice(st, i + 1);
  }
  throw new Error('收尾未找到 ' + name);
}

console.log('--- A 源码静态断言：治理改动确实接线（防"实现了但没接上"）---');
C('A1 备份免读盘：backupDb 内不再 readFileSync(DB_FILE)', (() => { const s = grab('backupDb'); return !/readFileSync\(DB_FILE/.test(s) && /Object\.assign\(\{\}, db\)/.test(s); })());
C('A2 备份脱敏边界保留（salt/passHash/三pwd/token/sessions）', (() => { const s = grab('backupDb'); return /delete y\.salt; delete y\.passHash/.test(s) && /delete _bk\.rcsConfig\.pwd/.test(s) && /delete _bk\.wmasConfig\.pwd/.test(s) && /delete _bk\.mesAccConfig\.pwd/.test(s) && /delete _bk\.rcsToken; delete _bk\.rcsTokenExp; delete _bk\.sessions/.test(s); })());
C('A3 备份自调度读 backupMin（非固定 setInterval）', /backupLoop[\s\S]{0,200}P\(\)\.backupMin/.test(SRC) && !/setInterval\(backupDb, 10 \* 60 \* 1000\)/.test(SRC));
C('A4 备份份数读 backupKeep', /all\.length > P\(\)\.backupKeep/.test(SRC));
C('A5 合并窗两处读 saveDebounceMs', (SRC.match(/P\(\)\.saveDebounceMs/g) || []).length >= 2);
C('A6 副本节流两处读 safeCopySec', (SRC.match(/P\(\)\.safeCopySec \* 1000/g) || []).length >= 2);
C('A7 gzip 走异步 zlib.gzip（无 gzipSync）', /zlib\.gzip\(body, \(err, gz\)/.test(SRC) && !/gzipSync/.test(SRC));
C('A8 gzip 三条件闸（开关+64KB+客户端协商）', /P\(\)\.httpGzip && body\.length > 65536 && \/\\bgzip\\b\/i\.test\(_ae\)/.test(SRC));
C('A9 健康分曲线项走 cut 真扣分', /cut\(10, '延迟曲线\(近'/.test(SRC));
C('A10 体感延迟三分项全在且阈值参数化', /cut\(10, '体感延迟·中位'/.test(SRC) && /cut\(10, '体感延迟·尾部'/.test(SRC) && /cut\(10, '体感延迟·超时'/.test(SRC) && /_hp\.healthP50Ms/.test(SRC) && /_hp\.healthP99Ms/.test(SRC) && /_hp\.healthPov/.test(SRC));
C('A11 OPS 窗口参数化（消费点全改 opsKeepDays()）', /function opsKeepDays\(\)/.test(SRC) && (SRC.match(/opsKeepDays\(\)/g) || []).length >= 5 && !/opsLoadDays\(OPS_KEEP_DAYS\)/.test(SRC) && !/_opsReadFiles\(OPS_KEEP_DAYS\)/.test(SRC));
C('A12 治理四集合接线（seenIn/seenOut/ledgerTomb/agvArch）', /move\('seenIn', db\.seenIn/.test(SRC) && /move\('seenOut', db\.seenOut/.test(SRC) && /mon\}-ledgerTomb\.json/.test(SRC) && /mon\}-agvArch\.json/.test(SRC));
C('A13 agvArch 滚动裁剪读参数（下限30）', /Math\.max\(30, Number\(P\(\)\.agvArchKeepDays\) \|\| 90\)/.test(SRC));
C('A14 性能治理组入 PARAM_GROUPS', /'数据保留', '性能治理', '看门狗'/.test(SRC));

console.log('\n--- B 治理函数 vm 抽测：先写档后删+幂等（冻结夹具，零写生产）---');
{
  // 抽 archiveOld 整体，注入受控环境：固定"当前时刻"=18点后，参数走注入 P()
  const TDIR = path.join(__dirname, '_perf_v330_arch');
  fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
  const NOW = Date.parse('2026-12-17T19:00:00+08:00');
  const D864 = 864e5;
  const mkDb = () => ({
    scanlog: { sOld: { t: NOW - 200 * D864 }, sNew: { t: NOW - 2 * D864 } },
    outbound: { oOld: { at: '2026-01-01T00:00:00Z' }, oNew: { at: new Date(NOW - 2 * D864).toISOString() } },
    issuedArchive: {},
    carEvents: [{ ts: NOW - 200 * D864 }, { ts: NOW - D864 }],
    requisitions: [],
    notifications: [],
    seenIn: { SI_OLD: { t: NOW - 120 * D864 }, SI_NEW: { t: NOW - 5 * D864 }, SI_NOT: { t: 0 } },
    seenOut: { SO_OLD: { at: NOW - 120 * D864 }, SO_NEW: { at: NOW - 5 * D864 } },
    ledgerTomb: [{ c: 'T_OLD', t: NOW - 120 * D864, rec: NOW - 120 * D864 }, { c: 'T_NEW', t: NOW - 5 * D864, rec: NOW - 5 * D864 }],
    agvArch: [{ code: 'A_OLD', wmsTask: 'W1', finAt: NOW - 120 * D864, at: NOW - 121 * D864 }, { code: 'A_NEW', wmsTask: 'W2', finAt: NOW - 5 * D864, at: NOW - 6 * D864 }],
    params: {},
  });
  const params = { archDays: 90, reqArchDays: 365, seenKeepDays: 90, tombKeepDays: 90, agvArchKeepDays: 90, opsKeepDays: 180 };
  let db = mkDb();
  let saved = 0;
  const ctx = vm.createContext({
    Object, Array, String, Number, Math, JSON, RegExp, Set, Map, Date, Error, Number,
    console: { log() {} },
    fs, path,
    DATA_DIR: TDIR,
    P: () => params,
    db,
    save: () => { saved++; },
    logErr: () => {},
    opsDigestTick: () => {},
    _archLast: '',
  });
  // archiveOld 引用外层 let _archLast / db —— 用闭包包装注入
  vm.runInContext('let _archLast = "";\n' + grab('archiveOld') + '\nthis.__arch = archiveOld;', ctx);
  // 固定 Date：vm 内 Date 被替换为受控构造（只影响 new Date() 与 Date.now）
  const RealDate = Date;
  class FakeDate extends RealDate { constructor(...a) { if (a.length === 0) super(NOW); else super(...a); } static now() { return NOW; } }
  ctx.Date = FakeDate;
  ctx.db = db;
  vm.runInContext('__arch();', ctx);
  const archDir = path.join(TDIR, 'archive');
  const mon = '2026-12';
  const rd = (f) => { try { return JSON.parse(fs.readFileSync(path.join(archDir, f), 'utf8')); } catch (_) { return null; } };
  C('B1 seenIn 超期外移（SI_OLD 进档，SI_NEW/SI_NOT 留库）', !!rd(mon + '-seenIn.json') && !!rd(mon + '-seenIn.json').SI_OLD && !db.seenIn.SI_OLD && !!db.seenIn.SI_NEW && !!db.seenIn.SI_NOT);
  C('B2 seenOut 超期外移（SO_OLD 进档）', !!rd(mon + '-seenOut.json') && !!rd(mon + '-seenOut.json').SO_OLD && !db.seenOut.SO_OLD && !!db.seenOut.SO_NEW);
  C('B3 墓碑超期外移（T_OLD 进档，T_NEW 留库）', (() => { const a = rd(mon + '-ledgerTomb.json'); return Array.isArray(a) && a.some((x) => x.c === 'T_OLD') && !db.ledgerTomb.some((x) => x.c === 'T_OLD') && db.ledgerTomb.some((x) => x.c === 'T_NEW'); })());
  C('B4 AGV归档超期外移（A_OLD 进档，A_NEW 留库）', (() => { const a = rd(mon + '-agvArch.json'); return Array.isArray(a) && a.some((x) => x.code === 'A_OLD') && !db.agvArch.some((x) => x.code === 'A_OLD') && db.agvArch.some((x) => x.code === 'A_NEW'); })());
  C('B5 既有 scanlog/outbound 归档不受影响', !db.scanlog.sOld && !!db.scanlog.sNew && !db.outbound.oOld && !!db.outbound.oNew);
  C('B6 治理触发 save()（moved>0）', saved >= 1);
  // 幂等：同日再跑一次（_archLast 已记当日）→ 零搬移零写档变化
  const before = fs.readdirSync(archDir).sort().join(',');
  const snap = JSON.stringify({ seenIn: db.seenIn, seenOut: db.seenOut, tomb: db.ledgerTomb, arch: db.agvArch });
  vm.runInContext('__arch();', ctx);
  C('B7 同日幂等（_archLast 闸：再跑零搬移）', fs.readdirSync(archDir).sort().join(',') === before && JSON.stringify({ seenIn: db.seenIn, seenOut: db.seenOut, tomb: db.ledgerTomb, arch: db.agvArch }) === snap);
  // 跨日幂等：重置 _archLast 再跑（档案已含旧条目，按 c|t / wmsTask|code 去重不重复追加）
  vm.runInContext('_archLast = ""; __arch();', ctx);
  const tombArr = rd(mon + '-ledgerTomb.json');
  const archArr = rd(mon + '-agvArch.json');
  C('B8 跨日重跑去重（墓碑/AGV归档不重复追加）', tombArr.filter((x) => x.c === 'T_OLD').length === 1 && archArr.filter((x) => x.code === 'A_OLD').length === 1);
  fs.rmSync(TDIR, { recursive: true, force: true });
}

console.log('\n--- C 真实实例：参数接线 + gzip + 健康分新项（隔离副本，生产库零写入）---');
process.env.SELFTEST_NO_SHGATE = '1'; /* 与门禁 runner 同口径：豁免自愈闸，防 503 挡业务请求 */
(async () => {
  let h = null;
  try {
    h = await kit.startInstance({
      port: PORT, tag: 'pv330', keepDir: '1', users: [{ username: 'pv330_adm', role: 'admin', password: PW, name: 'v330管理员' }],
      mutate: (d) => {
        d.params = d.params || {};
        d.params.httpGzip = 1; d.params.saveDebounceMs = 120; d.params.safeCopySec = 5;
        d.params.backupMin = 10; d.params.backupKeep = 144;
        d.params.healthP50Ms = 10; d.params.healthP99Ms = 300; d.params.healthPov = 1;
        d.params.seenKeepDays = 90; d.params.tombKeepDays = 90; d.params.opsKeepDays = 180; d.params.agvArchKeepDays = 90;
        /* 制造 >64KB 流水响应：灌 3000 条合成流水（副本内，测毕即弃） */
        d.scanlog = d.scanlog || {};
        const now = Date.now();
        for (let i = 0; i < 3000; i++) d.scanlog['PV330K' + i + '|' + i] = { code: 'PV330K' + i, pn: '88PV330' + (i % 50), nm: '性能治理测试物料名称较长以撑大响应体' + i, t: now - i * 1000, q: 1, gl: 'NB03-A-01-01', op: 'pv330', batch: 'B330', lot: 'L330' };
        d.scanlogCount = Object.keys(d.scanlog).length;
      },
    });
    let bootOk = false;
    for (let i = 0; i < 120 && !bootOk; i++) { const hb = await h.req('GET', '/api/health'); if (hb.status === 200 && hb.json && hb.json.boot && hb.json.boot.ready === true) bootOk = true; else await kit.sleep(500); }
    C('C0 启动自愈就绪', bootOk);
    const tok = await h.login('pv330_adm', PW);

    // C1 参数组与键下发
    const gp = await h.req('GET', '/api/admin/params', tok);
    const items = (gp.json && gp.json.items) || [];
    const find = (k) => items.find((x) => x.k === k);
    C('C1 性能治理组在 groups 且 12 键全下发', (gp.json.groups || []).includes('性能治理') && ['saveDebounceMs', 'safeCopySec', 'backupMin', 'backupKeep', 'httpGzip', 'healthP50Ms', 'healthP99Ms', 'healthPov', 'tombKeepDays', 'seenKeepDays', 'opsKeepDays', 'agvArchKeepDays'].every((k) => !!find(k)));
    C('C2 新键默认值=原硬编码（零行为变化）', find('saveDebounceMs').def === 120 && find('safeCopySec').def === 5 && find('backupMin').def === 10 && find('backupKeep').def === 144 && find('httpGzip').def === 1 && find('opsKeepDays').def === 180);
    C('C3 性能治理组 risk=core（改错可致丢账/停产，须核心权限）', find('saveDebounceMs').risk === 'core' && find('httpGzip').risk === 'core');

    // C4 gzip：大响应+协商→压；小响应→不压；无协商→不压；关开关→不压（原始http字节，防fetch自动解压误判）
    const big = await rawGet(PORT, '/api/scanlog?limit=20000', 'gzip');
    C('C4a 大响应+gzip协商→Content-Encoding:gzip 且魔数1f8b可解回原JSON', big.headers['content-encoding'] === 'gzip' && big.buf.slice(0, 2).toString('hex') === '1f8b' && (() => { try { const j = JSON.parse(zlib.gunzipSync(big.buf).toString('utf8')); return j.ok === true && Array.isArray(j.items) && j.items.length >= 3000; } catch (_) { return false; } })());
    const bigId = await rawGet(PORT, '/api/scanlog?limit=20000', 'identity');
    C('C4b 压缩后体积显著小于原文（实测压缩比<0.5）+Vary头', big.buf.length < bigId.buf.length * 0.5 && big.headers['vary'] === 'Accept-Encoding');
    C('C4c 客户端不支持gzip→原样直发（旧端零影响）', !bigId.headers['content-encoding'] && (() => { try { return JSON.parse(bigId.buf.toString('utf8')).ok === true; } catch (_) { return false; } })());
    const small = await rawGet(PORT, '/api/health', 'gzip');
    C('C4d 小响应(<64KB)不压', !small.headers['content-encoding']);
    const sv = await h.req('POST', '/api/admin/params', tok, { values: { httpGzip: 0 } });
    C('C4e 关 gzip 开关 200 即时生效', sv.status === 200 && sv.json.ok);
    const bigOff = await rawGet(PORT, '/api/scanlog?limit=20000', 'gzip');
    C('C4f 开关关→大响应也不压', !bigOff.headers['content-encoding']);
    await h.req('POST', '/api/admin/params', tok, { values: { httpGzip: 1 } });

    // C5 健康分新项
    await kit.sleep(31000); /* 等首拍曲线（30秒节拍） */
    const hs = await h.req('GET', '/api/admin/healthscore', tok);
    const names = (hs.json.items || []).map((x) => x.name);
    C('C5a 体感延迟三分项在面板', ['体感延迟·中位', '体感延迟·尾部', '体感延迟·超时'].every((n) => names.includes(n)));
    C('C5b 延迟曲线项仍在（名称锚不断）', names.some((n) => /^延迟曲线\(/.test(n)));
    const byName = {}; for (const x of hs.json.items || []) byName[x.name] = x;
    C('C5c 红灯项全带 fix（无裸红灯）', (hs.json.items || []).filter((x) => !x.ok && !x.fix).length === 0);
    C('C5d score 与红项自洽（下界核算）', typeof hs.json.score === 'number' && hs.json.score <= 100 && hs.json.score >= 100 - (hs.json.items || []).filter((x) => x.ok === false).length * 25);
    // 阈值调宽→体感项转绿（参数真接线）
    await h.req('POST', '/api/admin/params', tok, { values: { healthP50Ms: 1000, healthP99Ms: 5000, healthPov: 120 } });
    const hs2 = await h.req('GET', '/api/admin/healthscore', tok);
    const bn2 = {}; for (const x of hs2.json.items || []) bn2[x.name] = x;
    C('C5e 阈值调宽→体感三分项转绿（阈值参数真生效）', bn2['体感延迟·中位'].ok === true && bn2['体感延迟·尾部'].ok === true && bn2['体感延迟·超时'].ok === true);

    // C6 备份免读盘行为证明：往副本注入凭据→停→同目录重启（listen 回调即跑启动备份）→验备份脱敏且 live db 凭据未被备份改动
    const tdir6 = h.tdir;
    await h.stop(); h = null; /* 先停（退出钩子落盘完毕），再往静止文件注入凭据——运行中注入会被内存态覆盖 */
    await kit.sleep(500);
    { const d6 = JSON.parse(fs.readFileSync(path.join(tdir6, 'db.json'), 'utf8')); d6.rcsConfig = { host: '192.0.2.1:8080', pwd: 'SECRET-RCS' }; d6.wmasConfig = { host: '192.0.2.1:8081', pwd: 'SECRET-WMAS' }; d6.params = d6.params || {}; d6.params.backupKeep = 144; fs.writeFileSync(path.join(tdir6, 'db.json'), JSON.stringify(d6)); }
    /* 同目录重启：kit 的 tag 目录即 tdir，用 keepDir 保留；直接 spawn 复用目录更稳——用 startInstance 同 tag 会清目录，故手工 spawn */
    const cp = require('child_process');
    const child6 = cp.spawn(process.execPath, [path.join(__dirname, 'server.js')], { cwd: __dirname, env: { SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1', ...process.env, PORT: String(PORT), HOST: '127.0.0.1', DATA_DIR: tdir6 }, stdio: ['ignore', 'pipe', 'pipe'] });
    let up6 = false; for (let i = 0; i < 60 && !up6; i++) { await kit.sleep(300); try { up6 = (await fetch('http://127.0.0.1:' + PORT + '/api/health')).ok; } catch (_) {} }
    C('C6a 同目录重启就绪（启动备份已跑）', up6);
    /* 等启动备份落盘（bootDone backup 后 enqueueWrite 异步收尾），最多 15 秒 */
    const bkDir = path.join(tdir6, 'backups');
    let bks = [];
    for (let i = 0; i < 30; i++) { await kit.sleep(500); bks = fs.existsSync(bkDir) ? fs.readdirSync(bkDir).filter((f) => /^db-.*\.json$/.test(f)) : []; if (bks.length) break; }
    C('C6b 启动备份已生成（免读盘链路可用）', bks.length >= 1);
    if (bks.length) {
      const bk = JSON.parse(fs.readFileSync(path.join(bkDir, bks.sort().pop()), 'utf8'));
      C('C6c 备份脱敏：无 salt/passHash/凭据明文/sessions', !(bk.users || []).some((x) => x.salt || x.passHash) && !(bk.rcsConfig && bk.rcsConfig.pwd) && !(bk.wmasConfig && bk.wmasConfig.pwd) && !bk.sessions && !bk.rcsToken);
      C('C6d 备份业务数据完整（users 仍在，仅去凭据）', Array.isArray(bk.users) && bk.users.length >= 1);
    }
    const live6 = JSON.parse(fs.readFileSync(path.join(tdir6, 'db.json'), 'utf8'));
    /* 主库凭据重启后按既有静态加密设计转 enc1:（loadDb 解密→save 再加密，非本次改动）；
       备份浅拷贝隔离的证明=备份无凭据而主库凭据仍在（明文或 enc1 密文均可，绝不被备份删空） */
    const _lp = String((live6.rcsConfig && live6.rcsConfig.pwd) || '');
    const _lp2 = String((live6.wmasConfig && live6.wmasConfig.pwd) || '');
    C('C6e 备份未改动 live db（凭据仍在主库：明文或enc1密文，浅拷贝隔离）', (_lp === 'SECRET-RCS' || _lp.indexOf('enc1:') === 0) && (_lp2 === 'SECRET-WMAS' || _lp2.indexOf('enc1:') === 0), 'rcs=' + _lp.slice(0, 16) + ' wmas=' + _lp2.slice(0, 16) + ' cfg=' + JSON.stringify(live6.rcsConfig || null).slice(0, 60));
    kit.killTree(child6.pid); await kit.sleep(350);
    try { fs.rmSync(tdir6, { recursive: true, force: true }); } catch (_) {}
  } catch (e) {
    C('异常', false, String(e && e.message).split('\n')[0]);
  } finally {
    if (h) { try { await h.stop(); } catch (_) {} }
    console.log('\n结果: ' + (total - fail) + ' 通过 / ' + fail + ' 失败  （隔离副本，生产库零写入，零外联）');
    process.exit(fail ? 1 : 0);
  }
})();
