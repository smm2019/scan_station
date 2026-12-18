// ㊱v334 检验/盘点到台沉淀旁证 · 真实函数+隔离实例取证（12-18 N26L120120@CK-09 现场复刻）
// 现场：任务 0099 已终态送达 CK-09（沉淀 sp/ep 全吻合），随后有人点「人工占用/标记有货」
//   （无框码覆盖快照+30分钟锁台）→ 检验工单唯一判据"快照出现本框标签"永等不到 → 卡「下架途中」。
// 修法：①inspArriveSink 纯函数（方向out/起终点吻合/fin≥下发-60s/取消终态不作证，与出库 v69c 同口径）
//   ②检验/盘点 toStation 与假 stuck 自愈分支双通道（快照 OR 沉淀）③队列回收旁证放行 insp/count
//   ④人工占用保留原快照框码 + 占用/清台补 pushOps 审计。
// 分层：A组 vm 抽真实函数直测四守卫；B组 隔离实例真跑状态机（RCS mock 全程空快照=证据只可能来自沉淀）。
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto'), http = require('http'), vm = require('vm');
const TDIR = path.join(__dirname, 'data_e2e_inspsink_v334');
const PORT = 8491, MPORT = 8492, BASE = 'http://127.0.0.1:' + PORT;
let fail = 0, total = 0;
const chkT = (n, c, why) => { total++; if (!c) fail++; console.log(`${c ? 'PASS' : 'FAIL!'} [${n}]${c ? '' : ' ←' + (why || '')}`); };
const src = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8');
function grab(name) { const s0 = src.indexOf('function ' + name + '('); if (s0 < 0) throw new Error('未找到 ' + name); const s = s0 >= 6 && src.slice(s0 - 6, s0) === 'async ' ? s0 - 6 : s0; let d = 0; for (let j = src.indexOf('{', s0); j < src.length; j++) { if (src[j] === '{') d++; else if (src[j] === '}') { d--; if (!d) return src.slice(s, j + 1); } } throw new Error(name + ' 未闭合'); }
// ---- A组：inspArriveSink 纯函数直测（四守卫逐条） ----
const NOW = Date.now();
const mkDb = (tasks) => ({ agvTasks: tasks });
const ctx = {}; vm.createContext(ctx); ctx.db = mkDb({});
vm.runInContext(grab('inspArriveSink'), ctx);
const SINK = (rec) => { return vm.runInContext('inspArriveSink', ctx).call(ctx, rec); };
const REC = { code: 'S334A', from: 'NB02-D-01-4F', station: 'NB02-CK-09', taskNo: 'AGV-TEST-0099', at: NOW - 300000 };
const GOOD = { ck: 'out', sp: 'NB02-D-01-4F', ep: 'NB02-CK-09', fin: NOW - 60000, st: 2 };
ctx.db = mkDb({ 'AGV-TEST-0099': GOOD });
chkT('A1 直查任务号命中：终态+起终点吻合→返回fin', SINK(REC) === GOOD.fin, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-OTHER-0001': GOOD });
chkT('A2 任务号不中→方向+起终点+时间窗反查命中', SINK(REC) === GOOD.fin, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-TEST-0099': Object.assign({}, GOOD, { st: 3 }) });
chkT('A3 守卫④取消终态(st≠2)不作送达证据', SINK(REC) === 0, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-TEST-0099': Object.assign({}, GOOD, { ep: 'NB02-CK-05' }) });
chkT('A4 守卫②终点不符（他趟串单）不采', SINK(REC) === 0, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-TEST-0099': Object.assign({}, GOOD, { sp: 'NB02-A-01-1F' }) });
chkT('A5 守卫②起点不符不采', SINK(REC) === 0, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-TEST-0099': Object.assign({}, GOOD, { ck: 'in' }) });
chkT('A6 守卫①方向in（归位腿）不采', SINK(REC) === 0, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-TEST-0099': Object.assign({}, GOOD, { fin: NOW - 400000 }) });
chkT('A7 守卫③完成早于下发-60s（上一趟旧沉淀）不采', SINK(REC) === 0, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-TEST-0099': Object.assign({}, GOOD, { st: undefined }) });
chkT('A8 存量旧记录无st字段不误杀', SINK(REC) === GOOD.fin, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-OLD-0001': Object.assign({}, GOOD, { fin: NOW - 200000 }), 'AGV-NEW-0002': Object.assign({}, GOOD, { fin: NOW - 60000 }) });
chkT('A9 多趟吻合取最近fin', SINK(REC) === NOW - 60000, String(SINK(REC)));
ctx.db = mkDb({ 'AGV-TEST-0099': GOOD });
chkT('A10 缺起点/终点不崩返回0', SINK({ code: 'X', from: '', station: 'NB02-CK-09', at: NOW }) === 0 && SINK({ code: 'X', from: 'NB02-D-01-4F', station: '', at: NOW }) === 0, '');
// ---- 源码锚：状态机双通道+队列放行+人工占用保证据留痕 ----
chkT('A11 锚:检验toStation双通道', src.includes("? inspArriveSink(q) : 0; // ㊱v334 快照没抓到到站→沉淀旁证兜底"));
chkT('A12 锚:盘点toStation双通道', src.includes('const _snkC = (!s || s.state'));
chkT('A13 锚:队列回收旁证放行insp/count', src.includes("q.type === 'outbound' || q.type === 'insp' || q.type === 'count') && q.station && q.sentAt"));
chkT('A14 锚:人工占用保留框码+留痕', src.includes('codes: _oldC.slice()') && src.includes("pushOps(u, '站台人工占用', stn") && src.includes("pushOps(u, '站台人工清台', stn"));
// ---- B组：隔离实例（RCS mock 全程空快照，证据只可能来自本地沉淀） ----
fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(__dirname, 'data', 'db.json'), path.join(TDIR, 'db.json'));
fs.copyFileSync(path.join(__dirname, 'data', 'secret.key'), path.join(TDIR, 'secret.key'));
const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
const salt = crypto.randomBytes(8).toString('hex'), hp = (p, s) => crypto.scryptSync(p, s, 32).toString('hex');
db0.users = (db0.users || []).filter((u) => u.role === 'admin');
db0.users.push({ id: 'u_ad', username: 'u_ad', name: '管理员', role: 'admin', enabled: true, salt, passHash: hp('E2e#S4!a', salt) });
db0.users.push({ id: 'u_wh', username: 'u_wh', name: '仓管甲', role: 'warehouse', enabled: true, salt, passHash: hp('E2e#S4!w', salt) });
db0.params = Object.assign(db0.params || {}, { pollSec: 3, agvDispatchMode: 'dry', countAutoDeploy: 0 });
db0.rcsConfig = { host: '127.0.0.1:' + MPORT, account: 't', pwd: 'enc1:x' };
db0.rcsToken = 'TKV334'; db0.rcsTokenExp = Date.now() + 3600e3;
const T0 = Date.now();
const mkInsp = (id, code, stn, taskNo, state, extra) => Object.assign({ id, code, from: 'NB02-D-01-4F', station: stn, palletType: '托盘', part: 'P334', nm: '测试件', uid: 'u_wh', by: '仓管甲', note: '', state, at: T0 - 300000, updAt: T0 - 300000, taskNo }, extra || {});
const mkCnt = (id, code, stn, taskNo, state) => ({ id, code, from: 'NB02-D-02-4F', station: stn, f: '托盘', part: 'P334', nm: '测试件', uid: 'u_wh', by: '仓管甲', state, at: T0 - 300000, taskNo, outQueued: 0 });
db0.inspects = [
  mkInsp('i334a', 'S334A', 'NB02-CK-09', 'AGV-334-0099', 'toStation'), // 主案：送达+人工占用锁台→应转 atStation
  mkInsp('i334b', 'S334B', 'NB02-CK-08', 'AGV-334-0098', 'toStation', { from: 'NB02-D-03-4F' }), // 守卫④：本趟取消终态且无其他有效沉淀→不得转（起终点与主案错开防串单；防 v120 假到站复发）
  mkInsp('i334c', 'S334C', 'NB02-CK-10', 'AGV-334-0097', 'stuck', { err: 'AGV 超30分钟未接令', retAt: 0 }), // 假 stuck 自愈：沉淀在→纠正 atStation
  mkInsp('i334d', 'S334D', 'NB02-CK-11', 'AGV-334-0096', 'toStation'), // 无任何沉淀→保持 toStation（不得凭空到站）
];
db0.counts = [mkCnt('c334a', 'S334E', 'NB02-CK-12', 'AGV-334-0095', 'toStation')];
db0.agvQueue = [
  { id: 'q334a', inspId: 'i334a', type: 'insp', code: 'S334A', fromLoc: 'NB02-D-01-4F', station: 'NB02-CK-09', wmsTask: 'AGV-334-0099', state: '已下发', at: T0 - 300000, sentAt: T0 - 290000, updAt: T0 - 290000, trace: ['WMAS建任务AGV-334-0099下发成功'] },
  { id: 'q334b', inspId: 'i334b', type: 'insp', code: 'S334B', fromLoc: 'NB02-D-03-4F', station: 'NB02-CK-08', wmsTask: 'AGV-334-0098', state: '已下发', at: T0 - 300000, sentAt: T0 - 290000, updAt: T0 - 290000, trace: [] },
];
db0.agvTasks = {
  'AGV-334-0099': { ck: 'out', sp: 'NB02-D-01-4F', ep: 'NB02-CK-09', fin: T0 - 60000, st: 2, car: 5, dur: 291 },
  'AGV-334-0098': { ck: 'out', sp: 'NB02-D-03-4F', ep: 'NB02-CK-08', fin: T0 - 50000, st: 3, car: 6, dur: 100 }, // 取消终态
  'AGV-334-0097': { ck: 'out', sp: 'NB02-D-01-4F', ep: 'NB02-CK-10', fin: T0 - 40000, st: 2, car: 7, dur: 200 },
  'AGV-334-0095': { ck: 'out', sp: 'NB02-D-02-4F', ep: 'NB02-CK-12', fin: T0 - 30000, st: 2, car: 8, dur: 180 },
};
// 人工占用现场复刻：CK-09 无框码占用+30分钟锁（旧版正是这条把到台证据锁死）
db0.rcsStations = {
  'NB02-CK-09': { station: 'NB02-CK-09', state: '有货', label: '人工占用', manual: true, ts: T0 - 30000, since: '' },
  'NB02-CK-12': { station: 'NB02-CK-12', state: '有货', codes: ['S334E'], ts: T0 - 20000, since: '' }, // B11 前提：占用前快照有盘点框码（空快照占用保留空=正确行为，不构成断言场景）
};
db0.rcsManual = { 'NB02-CK-09': T0 - 30000 };
db0.rcsCleared = {}; db0.rcsDone = {}; db0.rcsRun = []; db0.ops = []; db0.notifications = []; db0.locReserve = {};
db0.sessions = {}; // 生产账本携带海量旧会话，重置防启动清理/自踢逻辑干扰测试令牌
db0.ledger = [
  { c: 'S334A', l: 'NB02-D-01-4F', q: 60, f: '托盘', p: 'P334', n: '测试件', t: T0 - 3600e3 },
  { c: 'S334B', l: 'NB02-D-03-4F', q: 60, f: '托盘', p: 'P334', n: '测试件', t: T0 - 3600e3 },
  { c: 'S334C', l: 'NB02-D-01-4F', q: 60, f: '托盘', p: 'P334', n: '测试件', t: T0 - 3600e3 },
  { c: 'S334D', l: 'NB02-D-01-4F', q: 60, f: '托盘', p: 'P334', n: '测试件', t: T0 - 3600e3 },
  { c: 'S334E', l: 'NB02-D-02-4F', q: 60, f: '托盘', p: 'P334', n: '测试件', t: T0 - 3600e3 },
];
fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(db0));
const mock = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  const send = (o) => { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(o)); };
  if (u.pathname === '/login') return send({ code: 0, data: { token: 'TKV334' } });
  if (u.pathname === '/task/getTaskInfo') return send({ code: 0, data: '[]' }); // 全程空：无在途
  if (u.pathname === '/task/getDoneTaskList') return send({ code: 0, data: '[]' }); // 全程空：快照永远抓不到到站
  if (u.pathname === '/agv/debug/getLockResourceListForStatus') return send({ code: 0, data: { zoneLocks: { zoneList: [] }, landmarkLocks: { landmarkOwners: {} } } });
  send({ code: 0, data: [] });
});
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let srv = null;
(async () => {
  // v332 教训防线：代理壳下 kill 杀不净孙进程→上轮孤儿实例占着端口，本轮健康探活探到的是旧实例（内存旧夹具），整批假红。
  // 启动前探测 PORT：有应答=残留，netstat 定位 PID 单杀（只杀本测试端口，不碰生产 8099）。
  try {
    await fetch(BASE + '/api/health', { signal: AbortSignal.timeout(1500) });
    const ns = cp.execSync('netstat -ano', { encoding: 'utf8' });
    const ln = ns.split('\n').find((l) => l.includes(':' + PORT + ' ') && l.includes('LISTENING'));
    const pid = ln && ln.trim().split(/\s+/).pop();
    if (pid && /^\d+$/.test(pid)) { console.log('清理残留测试实例 PID=' + pid); try { cp.execSync('taskkill /PID ' + pid + ' /F'); } catch (_) {} await sleep(2000); }
  } catch (_) { /* 无应答=端口干净 */ }
  await new Promise((r, j) => { mock.once('error', j); mock.listen(MPORT, '127.0.0.1', r); });
  srv = cp.spawn(process.execPath, [path.join(__dirname, 'server.js')], { env: { SELFTEST_NO_LIVE: '1', ...process.env, PORT: String(PORT), HOST: '127.0.0.1', DATA_DIR: TDIR }, stdio: ['ignore', 'ignore', 'ignore'] });
  // 就绪=boot.ready（只等 HTTP 200 会在启动自愈期取数假失败，v255 教训）
  let ready = false;
  for (let i = 0; i < 240 && !ready; i++) { await sleep(500); try { const h = await (await fetch(BASE + '/api/health')).json(); ready = !!(h && h.boot && h.boot.ready); } catch (_) {} }
  if (!ready) { console.log('FAIL! 服务未就绪'); try { srv.kill('SIGKILL'); } catch (_) {} mock.close(); fs.rmSync(TDIR, { recursive: true, force: true }); process.exit(1); }
  const tok = async (u) => { const j = await (await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ username: u, password: 'E2e#S4!' + (u === 'u_wh' ? 'w' : 'a') }) })).json(); if (!j.token) console.log('DEBUG login ' + u + ' → ' + JSON.stringify(j).slice(0, 300)); return j.token; };
  const tkW = await tok('u_wh');
  const api = (p, o = {}) => fetch(BASE + p, { headers: { Authorization: 'Bearer ' + (o.t || tkW), 'Content-Type': 'application/json' }, method: o.method || 'GET', body: o.body ? JSON.stringify(o.body) : undefined }).then((r) => r.json());
  try {
    await sleep(17000); // ≥1轮检验/盘点状态机（15秒环）
    const disk = () => JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    let d = disk();
    const gi = (id) => (d.inspects || []).find((x) => x.id === id) || {};
    chkT('★B1 主案复刻：送达+人工占用锁台→检验转atStation（旧版永卡toStation）', gi('i334a').state === 'atStation', gi('i334a').state + ' ' + (gi('i334a').err || ''));
    chkT('B2 到台时刻取沉淀fin非当前时刻', gi('i334a').arriveAt === d.agvTasks['AGV-334-0099'].fin, String(gi('i334a').arriveAt));
    chkT('★B3 守卫④：取消终态不得假到站（v120防线不回归）', gi('i334b').state === 'toStation', gi('i334b').state);
    chkT('★B4 假stuck自愈：沉淀在→纠正atStation清err', gi('i334c').state === 'atStation' && !gi('i334c').err, gi('i334c').state + ' ' + (gi('i334c').err || ''));
    chkT('B5 无沉淀不得凭空到站', gi('i334d').state === 'toStation', gi('i334d').state);
    const gc = (d.counts || []).find((x) => x.id === 'c334a') || {};
    chkT('★B6 盘点同款：toStation→atStation', gc.state === 'atStation', gc.state);
    const qa = (d.agvQueue || []).find((x) => x.id === 'q334a') || {};
    const qb = (d.agvQueue || []).find((x) => x.id === 'q334b') || {};
    chkT('B7 队列insp项旁证：已下发→到站/完成+trace留痕', ['到站', '完成'].includes(qa.state) && (qa.trace || []).some((t) => /沉淀旁证/.test(t)), qa.state + ' ' + JSON.stringify(qa.trace || []));
    chkT('B8 队列守卫④：取消终态项不得被旁证推进', qb.state === '已下发', qb.state);
    chkT('B9 到台通知已发（req_arrive）', (d.notifications || []).some((n) => /检验框已到站台/.test(n.text || '') && /S334A/.test(n.text || '')), String((d.notifications || []).length));
    // 人工占用端点：保留框码 + 留痕（间隔期后重登一次，防启动自愈清理会话误伤）
    const tkW2 = await tok('u_wh');
    const cl1 = await api('/api/rcs/clear', { method: 'POST', t: tkW2, body: { station: 'NB02-CK-12', state: '有货' } });
    chkT('B10 人工占用端点ok', cl1.ok === true, JSON.stringify(cl1).slice(0, 100));
    await sleep(1200); // save 落盘有延迟，读盘断言前等一拍（实测 ops 尾部滞后）
    d = disk();
    chkT('★B11 占用保留原快照框码（盘点框S334E证据不断）', JSON.stringify(((d.rcsStations || {})['NB02-CK-12'] || {}).codes || []) === '["S334E"]', JSON.stringify((d.rcsStations || {})['NB02-CK-12'] || {}).slice(0, 150));
    chkT('B12 占用留痕进ops', (d.ops || []).some((o) => /站台人工占用/.test(o.act || '') && /CK-12/.test(o.obj || '')), (d.ops || []).map((o) => o.act).join(','));
    const cl2 = await api('/api/rcs/clear', { method: 'POST', t: tkW2, body: { station: 'NB02-CK-12', state: '空闲' } });
    await sleep(1200);
    d = disk();
    chkT('B13 清台留痕进ops', cl2.ok === true && (d.ops || []).some((o) => /站台人工清台/.test(o.act || '')), (d.ops || []).map((o) => o.act).join(','));
    console.log(`\n===== v334 检验/盘点到台沉淀旁证：${total - fail}/${total} PASS =====`);
  } catch (e) { fail++; console.log('FAIL! 异常', e && e.stack || e); }
  finally {
    try { srv.kill('SIGKILL'); } catch (_) {}
    try { const ns = cp.execSync('netstat -ano', { encoding: 'utf8' }); const ln = ns.split('\n').find((l) => l.includes(':' + PORT + ' ') && l.includes('LISTENING')); const pid = ln && ln.trim().split(/\s+/).pop(); if (pid && /^\d+$/.test(pid)) cp.execSync('taskkill /PID ' + pid + ' /F'); } catch (_) {} // 代理壳下 srv.kill 可能杀不到真 node，按端口兜底补杀
    mock.close(); try { fs.rmSync(TDIR, { recursive: true, force: true }); } catch (_) {}
    process.exit(fail ? 1 : 0); // 显式退出：close 永不触发（v332 假超时教训）
  }
})();