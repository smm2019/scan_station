// ㉖v132 预约到料口径 · 实例证明（㉖v333 重写：用户拍板「一楼扫过码就可以自动开单」，推翻 v132 旧口径）
// 新口径：来料区(NB04)登记即计到料/进度/自动开单；防双计=去重键托号优先（转入只改位、托号不变，跨日转入不重计）；
//   无托号行退化 boxKeyOf（位+件/单码），与旧口径同语义。拣选/发料仍排除 NB04（locRecv 不动）——单先开、转入后即可发。
// 承重前提（沿用 v132 已坐实）：ledgerPut 用推送行 t，转入=新采集时刻刷新 t；断料预警走 partBoxCounts（含 NB04，零改动）。
// 证明面：
// S1 预订2框：推2框到 NB04（够数）→ 立即自动开单、qty=件数换算(2×300=600)、got=2、通知带一楼待转入提示
// S2 同托号转入2框到 NB02 → 不重复开单、got 不双计（仍2）
// S3 跨日（独立预订 PN3 qty=1）：前天登记 NB04（t=旧）→ 不计；今天转入 NB02（t=今天）→ got=1 且开单
// S3b 跨日同托（PN4 qty=1）：今天登记 NB04 → got=1 开单；明天时刻转入（t=新一天）→ got 仍1（托号去重防双计）
// S4 断料预警口径不变：partBoxCounts 无 locRecv 排除；到料循环不再排除 NB04 且托号优先去重
// S5 纯提醒型预约：NB04 阶段即发「今日首次」通知（watchSeen 落键）
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto');
const SRC = path.join(__dirname, 'data'), TDIR = path.join(__dirname, 'data_e2e_bookrecv_v132');
const PORT = 8398, BASE = 'http://127.0.0.1:' + PORT;
fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(SRC, 'db.json'), path.join(TDIR, 'db.json'));
fs.copyFileSync(path.join(SRC, 'secret.key'), path.join(TDIR, 'secret.key'));
const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
const salt = crypto.randomBytes(16).toString('hex');
const hashPw = (pw, s) => crypto.scryptSync(String(pw), s, 32).toString('hex');
const now = Date.now();
db0.users.push({ id: 'u_v2mt', username: 'v132_mt', name: 'V132预订人', role: 'material', enabled: true, createdAt: now, mustChangePw: false, salt, passHash: hashPw('E2e#V2!mt', salt) });
db0.users.push({ id: 'u_v2wh', username: 'v132_wh', name: 'V132仓管', role: 'warehouse', enabled: true, createdAt: now, mustChangePw: false, salt, passHash: hashPw('E2e#V2!wh', salt) });
const PN = '88V132BK001', PN2 = '88V132BK002', PN3 = '88V132BK003', PN4 = '88V132BK004';
db0.watchlist = (db0.watchlist || []).concat([
  { userId: 'u_v2mt', partNo: PN, itemName: 'V132预订甲', qty: 2, auto: true, due: '', at: now - 1000, got: 0, filledReq: '' },
  { userId: 'u_v2mt', partNo: PN2, itemName: 'V132预订乙', qty: 0, auto: true, due: '', at: now - 1000, got: 0, filledReq: '' }, // 纯提醒型
  { userId: 'u_v2mt', partNo: PN3, itemName: 'V132预订丙', qty: 1, auto: true, due: '', at: now - 1000, got: 0, filledReq: '' }, // 跨日旧t场景
  { userId: 'u_v2mt', partNo: PN4, itemName: 'V132预订丁', qty: 1, auto: true, due: '', at: now - 1000, got: 0, filledReq: '' }, // 跨日同托防双计
]);
db0.params = Object.assign(db0.params || {}, { reqHoursOn: 0, receivingOn: 1 }); // 来料区启用：否则 NB04 行被停用闸正确拒（v120b）
// ㉖v333 S3 夹具：跨日旧t行只能预置——ledger/sync 语义=「登记时刻以到达为准」，推 t=前天 的行上账即被刷成当下，
//   走推送构造不出「账上挂着旧t」的形态（12-18 实测 S3b got=1 假失败根因）。直接从真实账本挑空 NB04 格预置。
const _occ0 = new Set(db0.ledger.map((x) => String(x.l || '').toUpperCase()));
const _rr0 = Math.max(1, Number(db0.params.recvRows) || 1), _rc0 = Math.max(5, Number(db0.params.recvCols) || 720);
let _seedLoc = '';
for (let r = 1; r <= _rr0 && !_seedLoc; r++) for (let g = 1; g <= _rc0 && !_seedLoc; g++) { const k = `NB04-A-${String(r).padStart(2, '0')}-${String(g).padStart(3, '0')}`; if (!_occ0.has(k)) _seedLoc = k; }
if (!_seedLoc) { console.log('FAIL! 夹具找不到空 NB04 格'); process.exit(1); }
const _seedT = new Date(now).setHours(0, 0, 0, 0) - 2 * 36e5; // 昨日22点：必须早于今日0点——「2小时前」仍是今天，一楼即计口径下本就计入（12-18 S3b 假失败根因）
db0.ledger.push({ c: 'V132B00003', l: _seedLoc, p: PN3, n: 'V132预订丙', q: 200, b: 'B261108', t: _seedT, mv: '登记', src: '来料区', pid: 'T132C', by: 'V132预订人', rec: _seedT });
fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(db0));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function post(p, tk, body) { const r = await fetch(BASE + p, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(tk ? { Authorization: 'Bearer ' + tk } : {}) }, body: JSON.stringify(body) }); return (await r.json().catch(() => ({}))); }
async function get(p, tk) { const r = await fetch(BASE + p, { headers: tk ? { Authorization: 'Bearer ' + tk } : {} }); return (await r.json().catch(() => ({}))); }
let fail = 0, total = 0;
const chk = (n, got, want) => { total++; const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) fail++; console.log(`${ok ? 'PASS' : 'FAIL!'} [${n}] got=${String(JSON.stringify(got)).slice(0, 150)} want=${String(JSON.stringify(want)).slice(0, 150)}`); };
const chkT = (n, c, why) => { total++; if (!c) fail++; console.log(`${c ? 'PASS' : 'FAIL!'} [${n}]${c ? '' : ' ←' + (why || '')}`); };
(async () => {
  const srv = cp.spawn(process.execPath, [path.join(__dirname, 'server.js')], { env: { SELFTEST_NO_LIVE: '1', ...process.env, PORT: String(PORT), HOST: '127.0.0.1', DATA_DIR: TDIR }, stdio: ['ignore', 'pipe', 'pipe'] });
  const log = []; srv.stdout.on('data', (b) => log.push(String(b))); srv.stderr.on('data', (b) => log.push(String(b)));
  // ㉖v333 就绪=启动自愈全部完成（health.boot.ready===true）：生产账本 24MB 拷贝使 BOOT_STEPS 巡检变慢，
  //   只等 HTTP 200 会在自愈期登录/落账全被 503 selfheal 拦（12-18 实测 13 处假失败的根因）。仿 v322/v330 轮询。
  let up = false; for (let i = 0; i < 240 && !up; i++) { await sleep(500); try { const h = await (await fetch(BASE + '/api/health')).json(); up = !!(h && h.boot && h.boot.ready === true); } catch (_) {} }
  if (!up) { console.log('FAIL! 服务未就绪（boot.ready 120s 未达成）'); srv.kill(); process.exit(1); }
  console.log('隔离实例已就绪 (PORT ' + PORT + ') —— v333 一楼到料即计证明（v132 重写）');
  try {
    const wh = (await post('/api/login', null, { username: 'v132_wh', password: 'E2e#V2!wh' })).token;
    const mt = (await post('/api/login', null, { username: 'v132_mt', password: 'E2e#V2!mt' })).token;
    const occ = new Set(db0.ledger.map((x) => String(x.l || '').toUpperCase()));
    const freeRack = []; for (const z of ['A', 'B']) for (let r = 16; r >= 1 && freeRack.length < 5; r--) for (const f of ['4F', '3F']) { const k = `NB02-${z}-${String(r).padStart(2, '0')}-${f}`; if (!occ.has(k)) freeRack.push(k); }
    // ㉖v333 来料格也从真实账本挑空格（生产库 NB04-A-01-021~025 已被占，硬编码撞位 locConflict 假失败，12-18 实测）
    const _rr = Math.max(1, Number(db0.params.recvRows) || 1), _rc = Math.max(5, Number(db0.params.recvCols) || 720); // 范围闸同源（recvSlotOk：排≤recvRows、格≤recvCols）
    const freeRecv = []; for (let r = 1; r <= _rr && freeRecv.length < 5; r++) for (let g = 1; g <= _rc && freeRecv.length < 5; g++) { const k = `NB04-A-${String(r).padStart(2, '0')}-${String(g).padStart(3, '0')}`; if (!occ.has(k)) freeRecv.push(k); }
    if (freeRack.length < 4 || freeRecv.length < 5) { console.log('FAIL! 夹具选位不足 rack=' + freeRack.length + ' recv=' + freeRecv.length); srv.kill(); process.exit(1); }
    const reqsOf = async (pn) => { const j = await get('/api/requisitions', mt); const list = Array.isArray(j) ? j : (j.reqs || j.list || []); return list.filter((r) => (r.items || []).some((i) => String(i.partNo || '').toUpperCase() === (pn || PN))); };
    const wlOf = async (pn) => { const j = await get('/api/watchlist', mt); return ((j.list || []).find((x) => String(x.partNo).toUpperCase() === pn) || {}); };
    // ===== S1 两框登记到 NB04（够预订数）→ 立即计到料并自动开单 =====
    const s1 = await post('/api/ledger/sync', wh, { items: [
      { c: 'V132A00001', l: freeRecv[0], p: PN, n: 'V132预订甲', q: 300, b: 'B261109', t: now, mv: '登记', src: '来料区', pid: 'T132A' },
      { c: 'V132A00002', l: freeRecv[1], p: PN, n: 'V132预订甲', q: 300, b: 'B261109', t: now, mv: '登记', src: '来料区', pid: 'T132B' },
    ] });
    chkT('S1a 两框 NB04 登记上账', s1.added >= 2, JSON.stringify(s1).slice(0, 160));
    await sleep(1500);
    const r1 = await reqsOf(PN);
    chk('S1b 一楼登记够数即自动开单 1 张', r1.length, 1);
    chk('S1c 开单件数=600（2框×300，件数换算口径不变）', r1[0] && r1[0].items[0].qty, 600);
    const w1 = await wlOf(PN);
    chk('S1d 预约 got=2 且已履行', [Number(w1.got) || 0, !!w1.filledReq], [2, true]);
    chkT('S1e 服务日志有该零件开单记录', log.join('').includes(PN + ' 够数自动开单'), '');
    { const dd = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
      const nt = (dd.notifications || []).find((n) => n.to === 'u_v2wh' && n.type === 'req_new' && String(n.text || '').includes(PN));
      chkT('S1f 仓管通知带一楼待转入提示', !!nt && /一楼待转入/.test(nt.text || ''), nt ? (nt.text || '').slice(0, 120) : '无通知'); }
    // ===== S2 同托号转入两框到 NB02 → 不重复开单、got 不双计 =====
    const s2 = await post('/api/ledger/sync', wh, { items: [
      { c: 'V132A00001', l: freeRack[0], p: PN, n: 'V132预订甲', q: 300, b: 'B261109', t: Date.now(), mv: 'AGV', src: '来料区转入', pid: 'T132A' },
      { c: 'V132A00002', l: freeRack[1], p: PN, n: 'V132预订甲', q: 300, b: 'B261109', t: Date.now(), mv: 'AGV', src: '来料区转入', pid: 'T132B' },
    ] });
    chkT('S2a 两框转入落位（added+updated≥2；NB04 登记若撞位被拒则转入为首推 added）', s2.ok === true && (Number(s2.added) || 0) + (Number(s2.updated) || 0) >= 2, JSON.stringify(s2).slice(0, 160));
    await sleep(1500);
    chk('S2b 转入后仍只有 1 张单（不重复开）', (await reqsOf(PN)).length, 1);
    chk('S2c 转入不双计（got 仍2）', Number((await wlOf(PN)).got) || 0, 2);
    // ===== S3 跨日旧t（PN3）：夹具预置前天 NB04 行（sync 会刷新到达时刻，推不出旧t形态）→ 不计；今天转入计入并开单 =====
    { const dd = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
      const seed = (dd.ledger || []).find((x) => x.c === 'V132B00003');
      chkT('S3a 跨日框已在账（夹具位在一楼、t=2小时前）', !!seed && /^NB04-/.test(String(seed.l || '')) && Number(seed.t) <= now - 36e5, JSON.stringify(seed || {}).slice(0, 140)); }
    chk('S3b 旧t行不计今日到料（PN3 got=0，前序扫描已多轮）', Number((await wlOf(PN3)).got) || 0, 0);
    const s3c = await post('/api/ledger/sync', wh, { items: [{ c: 'V132B00003', l: freeRack[2], p: PN3, n: 'V132预订丙', q: 200, b: 'B261108', t: Date.now(), mv: 'AGV', src: '来料区转入', pid: 'T132C' }] });
    chkT('S3c 跨日框今天转入（t=今天）落位成功', s3c.ok === true && (Number(s3c.added) || 0) + (Number(s3c.updated) || 0) >= 1, JSON.stringify(s3c).slice(0, 140));
    await sleep(1500);
    chk('S3d 跨日转入计入今日到料（PN3 got=1）', Number((await wlOf(PN3)).got) || 0, 1);
    chk('S3e 跨日转入够数开单 1 张', (await reqsOf(PN3)).length, 1);
    // ===== S3b 跨日同托（PN4）：今天 NB04 计1开单；明天时刻转入不双计 =====
    const s4a = await post('/api/ledger/sync', wh, { items: [{ c: 'V132D00004', l: freeRecv[3], p: PN4, n: 'V132预订丁', q: 100, b: 'B261109', t: Date.now(), mv: '登记', src: '来料区', pid: 'T132D' }] });
    chkT('S3f 同托框今天 NB04 登记', s4a.added >= 1, JSON.stringify(s4a).slice(0, 140));
    await sleep(1500);
    chk('S3g 一楼即计并开单（PN4 got=1、1张单）', [Number((await wlOf(PN4)).got) || 0, (await reqsOf(PN4)).length], [1, 1]);
    const s4b = await post('/api/ledger/sync', wh, { items: [{ c: 'V132D00004', l: freeRack[3], p: PN4, n: 'V132预订丁', q: 100, b: 'B261109', t: now + 24 * 36e5, mv: 'AGV', src: '来料区转入', pid: 'T132D' }] });
    chkT('S3h 同托框跨日转入（t=明天）落位成功', s4b.ok === true && (Number(s4b.added) || 0) + (Number(s4b.updated) || 0) >= 1, JSON.stringify(s4b).slice(0, 140));
    await sleep(1500);
    chk('S3i 跨日同托转入不双计（PN4 got 仍1、仍1张单）', [Number((await wlOf(PN4)).got) || 0, (await reqsOf(PN4)).length], [1, 1]);
    // ===== S4 口径锚：partBoxCounts 含 NB04；到料循环不再排除 NB04 且托号优先去重 =====
    const src = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8');
    const _p0 = src.indexOf('function partBoxCounts'); const pbc = src.slice(_p0, src.indexOf('}', src.indexOf('return m;', _p0)) + 1); // ㉖v255 窗口=函数体精确边界
    chk('S4a partBoxCounts 不排除 NB04（断料预警/在架统计口径零改动）', /locRecv/.test(pbc), false);
    chkT('S4b 到料循环不再排除 NB04（v333 一楼即计）', !/if \(\(x\.t \|\| 0\) < t0\.getTime\(\) \|\| locRecv\(x\.l\)\) continue/.test(src), '');
    chkT('S4c 到料去重键托号优先（跨日转入防双计）', /const _pid = String\(x\.pid \|\| ''\)\.toUpperCase\(\); const kk = p \+ '\|' \+ \(_pid \? 'P\|' \+ _pid : boxKeyOf\(x\)\)/.test(src), '');
    // ===== S5 纯提醒型预约：NB04 阶段即发今日首次通知 =====
    const s5 = await post('/api/ledger/sync', wh, { items: [{ c: 'V132C00005', l: freeRecv[4], p: PN2, n: 'V132预订乙', q: 50, b: 'B261109', t: Date.now(), mv: '登记', src: '来料区', pid: 'T132E' }] });
    chkT('S5a 纯提醒型零件 NB04 登记', s5.added >= 1, JSON.stringify(s5).slice(0, 140));
    await sleep(1500);
    { const dd = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
      const dayKey = new Date().toISOString().slice(0, 10);
      chkT('S5b 一楼即发今日首次通知（watchSeen 落 PN2 今日键）', Object.keys(dd.watchSeen || {}).some((k) => k.startsWith(PN2) && k.endsWith('|' + dayKey)), JSON.stringify(Object.keys(dd.watchSeen || {})).slice(0, 160)); }
  } catch (e) { console.log(e.stack); chkT('X 异常 ' + e.message, false); }
  const uncaught = log.join('').split('\n').filter((s) => /uncaught|referenceerror|typeerror/i.test(s));
  chkT('Z 服务日志无未捕获异常', uncaught.length === 0, uncaught.join('\n').slice(0, 200));
  srv.kill('SIGKILL'); fs.rmSync(TDIR, { recursive: true, force: true });
  console.log(`\n===== v333 一楼到料即计实例证明（v132 重写） ${total - fail}/${total} PASS =====`);
  process.exit(fail ? 1 : 0);
})();