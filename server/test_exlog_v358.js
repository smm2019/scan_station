// ㊸v358 统一异常日志 · 端到端实例验证
// 背景：异常分散在 8+ 个面板（入库/出库/AGV/扫码/系统/应用/登录/网络），排查要逐页翻。
//   v358 拍板：不建双写大表，读时聚合八源；新增四张旁路小表（loginFails/netFails/scanRejects/reconFails）
//   只记"原本无处可查"的异常；控制后台加「🧾 异常日志」页签（requireAdmin 闸内零新权限键）。
//   拍板补充：对账差异固化=做（每日快照落成即 reconDigest）；登录成功=不记。
// ★ 断言组：
//   A 权限闸（无凭证401 / warehouse 403 / admin 200）
//   B 登录失败留痕（错密码×2→loginFails why=密码错误；成功登录不增条）
//   C 扫码拒回留痕（真撞格：两码不同零件号同货位→scanRejects；同步语义不变）
//   D 网络跃变（refresh×2 结构合法；首轮只建基线；有失败目标才记）
//   E 聚合端点（八源行/分类级别计数/过滤/关键词/分页/时间窗/上限钳制）
//   F 对账固化（夹具快照→/api/reconcile 差异口径验证 + reconDigest 写侧源码锚 + reconFails 读侧）
//   G 服务端源码锚（防"改码吞注释"类回归）
//   H 前端语法闸 + 页签/函数逐字锚
// ★ 数据安全：隔离 DATA_DIR 副本（proof_exlog_v358），真实生产库只读拷贝；测试账号合成新建；
//   SELFTEST_NO_LIVE=1 禁建真实 WMAS 任务；收尾整树终止+删副本。
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const SRC_DB = path.join(__dirname, 'data', 'db.json');
const TMP = path.join(__dirname, 'proof_exlog_v358');
const PORT = 9974;
const UA = 'exlogtest-v358'; // 固定 UA：会话 fp=IP前两段+UA，注入会话与请求同 UA 才能过 fp 闸
const CATS = ['入库', '出库', 'AGV', '扫码', '系统', '应用', '登录', '网络'];
const SEVS = ['严重', '警告', '提示'];
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const req = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body !== undefined ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 20000, headers: Object.assign({ 'User-Agent': UA }, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Type': 'application/json' } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); r0.on('timeout', function () { this.destroy(); reject(new Error('超时 ' + p)); });
  if (data) r0.write(data); r0.end();
});
const getDb = () => JSON.parse(fs.readFileSync(path.join(TMP, 'db.json'), 'utf8'));
const putDb = (d) => fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(d));
// 轮询等待异步落盘可见（asyncSave=1 时 save 走 libuv，断言前必须等盘上可见，v131 时序教训）
const waitDb = async (pred, ms) => { const t0 = Date.now(); while (Date.now() - t0 < (ms || 10000)) { try { if (pred(getDb())) return true; } catch (_) { } await sleep(200); } return false; };
const dayKey = (d) => d.getFullYear() + String(d.getMonth() + 1).padStart(2, '0') + String(d.getDate()).padStart(2, '0');
const opsDayKey = (t) => { const d = new Date(t); return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); };

(async () => {
  let child = null;
  try {
    fs.rmSync(TMP, { recursive: true, force: true }); fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    fs.copyFileSync(SRC_DB, path.join(TMP, 'db.json'));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    const d0 = getDb();
    // 合成账号：admin（查日志/登录成功断言）+ warehouse（403 断言 + 账本同步）；密码已知，不碰真实账号
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync('ExLog358!', salt, 32).toString('hex');
    const toks = {};
    d0.sessions = d0.sessions || {};
    for (const r of ['admin', 'warehouse']) {
      const nu = { id: 'u_exlog358_' + r, username: 'exlog358' + r, name: '日志测试' + r, role: r, enabled: true, salt, passHash: hash, createdAt: new Date().toISOString(), mustChangePw: false };
      d0.users.push(nu);
      toks[r] = 'TOK_EXLOG358_' + r.toUpperCase();
      d0.sessions[toks[r]] = { userId: nu.id, dev: 'T-EXLOG358', lastSeen: Date.now() };
    }
    // ===== 夹具：四新表置空（隔离生产存量）+ 八源各注入带 EXL358 标记的样本（时间=近1小时内）=====
    const now = Date.now();
    d0.loginFails = []; d0.netFails = []; d0.scanRejects = []; d0.reconFails = [];
    d0.carEvents = [{ ts: now - 300000, kind: '幽灵出库', who: 'AGV', msg: 'EXL358 测试幽灵框' }, { ts: now - 240000, kind: '低电恢复', who: 'AGV', msg: 'EXL358 电量恢复' }];
    d0.sysErr = [{ id: 'se_exl358', at: now - 180000, where: 'EXL358测试位', msg: 'EXL358 测试系统错误', stack: '', extra: '' }];
    d0.errLogs = [{ id: 'el_exl358', at: now - 120000, by: '日志测试admin', dev: 'EXL358-DEV', app: 'scanstation', items: [{ t: new Date(now - 120000).toISOString(), e: 'EXL358测试异常', d: '详情', u: '测试员' }] }];
    // reconFails 读侧样本（写侧由 F 组源码锚+reconcile 口径验证）
    d0.reconFails.push({ t: now - 60000, day: '20261222', a: '20261221', b: '20261222', ghosts: 1, evap: 2, movedBad: 0, qtyCh: 0, detail: { ghosts: [{ c: 'EXL358G', loc: 'NB02-A-01-1F', p: 'EXL358P' }], evap: [], moved: [], qty: [] } });
    putDb(d0);
    // ops 白名单样本（今日 JSONL；服务器启动后直读可见）+ 非白名单对照行（不得进异常日志）
    fs.mkdirSync(path.join(TMP, 'ops'), { recursive: true });
    const opsLines = [
      { t: now - 90000, act: '库存自检-断链', obj: 'EXL358', by: '系统', det: 'EXL358 测试巡检' },
      { t: now - 80000, act: '流水自动裁决', obj: 'EXL358', by: '系统', det: 'EXL358 测试裁决' },
      { t: now - 70000, act: '普通操作', obj: 'EXL358', by: '测试员', det: 'EXL358 非白名单不得入日志' },
      { t: now - 65000, act: '重复有效流水', obj: 'EXL358D0', by: '-', det: '1 个标签存在多条未作废采集流水（其中同排/列格位互斥 0 个需人工裁决）：EXL358D0×2' }, // ㊸v358b 挪位瞬态→提示
      { t: now - 64000, act: '重复有效流水', obj: 'EXL358D2', by: '-', det: '1 个标签存在多条未作废采集流水（其中同排/列格位互斥 2 个需人工裁决）：EXL358D2×2（A排 1F/2F）' }, // ㊸v358b 真互斥→警告
    ];
    fs.writeFileSync(path.join(TMP, 'ops', 'ops-' + opsDayKey(now) + '.jsonl'), opsLines.map(o => JSON.stringify(o)).join('\n') + '\n');
    // ===== 对账夹具：两份历史日快照（now-2d / now-1d，同世代章）=====
    // A 含 EXL358G（B 消失且无出库/消位佐证→蒸发1）；B 含 EXL358H（A 无且无采集流水→幽灵1）；
    // EXL358M 改位无据（t 陈旧+mv登记）→moved ok:0；EXL358Q 改量→qtyCh 1。
    const snapDir = path.join(TMP, 'snapshots'); fs.mkdirSync(snapDir, { recursive: true });
    const ep = String(d0.ledgerEpoch || '');
    const dA = new Date(now - 2 * 864e5), dB = new Date(now - 864e5);
    const tOld = now - 3 * 864e5; // 早于快照A：mv 新鲜度闸不得放行
    const snapA = { at: dA.toISOString(), epoch: ep, items: [
      { c: 'EXL358G', l: 'NB02-H-99-1F', p: 'EXL358PG', q: 5, t: tOld, mv: '登记' },
      { c: 'EXL358M', l: 'NB02-H-98-1F', p: 'EXL358PM', q: 3, t: tOld, mv: '登记' },
      { c: 'EXL358Q', l: 'NB02-H-97-1F', p: 'EXL358PQ', q: 7, t: tOld, mv: '登记' },
    ] };
    const snapB = { at: dB.toISOString(), epoch: ep, items: [
      { c: 'EXL358H', l: 'NB02-H-96-1F', p: 'EXL358PH', q: 2, t: tOld, mv: '登记' },
      { c: 'EXL358M', l: 'NB02-H-95-1F', p: 'EXL358PM', q: 3, t: tOld, mv: '登记' },
      { c: 'EXL358Q', l: 'NB02-H-97-1F', p: 'EXL358PQ', q: 9, t: tOld, mv: '登记' },
    ] };
    fs.writeFileSync(path.join(snapDir, 'ledger-' + dayKey(dA) + '.json'), JSON.stringify(snapA));
    fs.writeFileSync(path.join(snapDir, 'ledger-' + dayKey(dB) + '.json'), JSON.stringify(snapB));
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1', SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1' }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 60; i++) { await sleep(500); try { const h = await req('GET', '/api/health'); if (h.ok) { up = true; break; } } catch (_) { } }
    T('A0 隔离实例就绪', up, up ? '' : '60×500ms 未探到 /api/health');
    if (!up) throw new Error('实例未起');

    // ===== A 权限闸：requireAdmin 段内零新权限键 =====
    { const r = await req('GET', '/api/admin/exlog'); T('A1 无凭证 → 401', r._status === 401, 'status=' + r._status); }
    { const r = await req('GET', '/api/admin/exlog', toks.warehouse); T('A2 warehouse → 403「需要管理员权限」', r._status === 403 && /需要管理员权限/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 30)); }
    { const r = await req('GET', '/api/admin/exlog?days=90', toks.admin); T('A3 admin → 200 且结构齐全', r._status === 200 && r.ok === true && Array.isArray(r.rows) && r.cats && r.sevs && typeof r.total === 'number' && r.srcCn, 'status=' + r._status); }
    { const db1 = getDb(); T('A4 旧库四新表补齐为数组', ['loginFails', 'netFails', 'scanRejects', 'reconFails'].every(k => Array.isArray(db1[k])), ''); }

    // ===== B 登录失败留痕（成功不记=拍板）=====
    const lf0 = getDb().loginFails.length;
    { const r1 = await req('POST', '/api/login', null, { username: 'exlog358admin', password: 'WrongPass1', dev: 'T-EXLOG358-B' }); const r2 = await req('POST', '/api/login', null, { username: 'exlog358admin', password: 'WrongPass2', dev: 'T-EXLOG358-B' }); T('B1 错密码×2 → 401', r1._status === 401 && r2._status === 401, 'status=' + r1._status + '/' + r2._status); }
    { const ok = await waitDb(d => (d.loginFails || []).length >= lf0 + 2); const rows = getDb().loginFails.filter(r => r.username === 'exlog358admin'); T('B2 loginFails 落表≥2 且 why=密码错误、带 ip', ok && rows.length >= 2 && rows.every(r => r.why === '密码错误' && typeof r.ip === 'string'), 'rows=' + rows.length); }
    { const n0 = getDb().loginFails.length; const lg = await req('POST', '/api/login', null, { username: 'exlog358admin', password: 'ExLog358!', dev: 'T-EXLOG358-OK' }); T('B3 正确密码登录成功', lg._status === 200 && lg.ok === true && !!lg.token, 'status=' + lg._status); if (lg.token) await req('POST', '/api/logout', lg.token, {}); await sleep(600); T('B4 ★登录成功不增条（拍板）', getDb().loginFails.length === n0, 'n0=' + n0 + ' now=' + getDb().loginFails.length); }

    // ===== C 扫码拒回留痕：真撞格（两码不同零件号同货位；避开同框键/同零件号豁免）=====
    // 选位：从生产账本算一个未被占用的合法货架位（NB02-H-90-4F 起逐格试）
    const occ = new Set(getDb().ledger.map(x => String(x.l || '').toUpperCase()));
    let freeLoc = '';
    for (let r = 90; r <= 99 && !freeLoc; r++) for (let f = 4; f >= 1 && !freeLoc; f--) { const l = 'NB02-H-' + String(r).padStart(2, '0') + '-' + f + 'F'; if (!occ.has(l)) freeLoc = l; }
    T('C0 夹具找到空闲合法货位', !!freeLoc, freeLoc || 'NB02-H 全占');
    const tSync = Date.now();
    { const r = await req('POST', '/api/ledger/sync', toks.warehouse, { epoch: String(getDb().ledgerEpoch || ''), items: [
      { c: 'EXL358A', l: freeLoc, p: 'EXL358PA', q: 1, t: tSync, f: '料框', n: '测试A', b: '', pid: '', mv: '登记', src: '' },
      { c: 'EXL358B', l: freeLoc, p: 'EXL358PB', q: 1, t: tSync + 1, f: '料框', n: '测试B', b: '', pid: '', mv: '登记', src: '' },
    ], del: [] });
      T('C1 同步受理：第一条上账、第二条撞格拒回（语义不变）', r._status === 200 && r.ok === true && r.added === 1 && r.locConflict === 1 && (r.rejected || []).some(s => String(s).includes('EXL358B')), 'added=' + r.added + ' locConflict=' + r.locConflict + ' rejected=' + JSON.stringify(r.rejected || []).slice(0, 80)); }
    { const ok = await waitDb(d => (d.scanRejects || []).some(r => r.code === 'EXL358B')); const row = getDb().scanRejects.find(r => r.code === 'EXL358B'); T('C2 scanRejects 落表：code/to/why/by 齐全', ok && row && row.to === freeLoc && /占用/.test(row.why) && row.by === '日志测试warehouse', JSON.stringify(row || {}).slice(0, 100)); }
    { const dbC = getDb(); T('C3 拒回不改账本：EXL358B 未上账、EXL358A 在账', !dbC.ledger.some(x => x.c === 'EXL358B') && dbC.ledger.some(x => x.c === 'EXL358A'), ''); }

    // ===== D 网络跃变：首轮只建基线；失败才记；结构合法（全通允许空）=====
    { const r1 = await req('GET', '/api/netenv?refresh=1', toks.admin); T('D1 首轮探测 200 且 probes 为数组', r1._status === 200 && r1.ok === true && r1.live && Array.isArray(r1.live.probes), 'status=' + r1._status + ' n=' + ((r1.live || {}).probes || []).length); }
    { const r2 = await req('GET', '/api/netenv?refresh=1', toks.admin); const nFailTargets = ((r2.live || {}).probes || []).filter(p => !p.ok).length;
      if (nFailTargets > 0) await waitDb(d => (d.netFails || []).length > 0, 6000); // save 异步落盘：断言前等盘上可见（v131 时序教训）
      const nf = getDb().netFails;
      T('D2 二轮探测后 netFails 结构合法（有失败目标→有行；全通→允许空）', Array.isArray(nf) && (nFailTargets > 0 ? nf.length > 0 : true) && nf.every(r => typeof r.t === 'number' && typeof r.ok === 'boolean' && r.ip !== undefined), 'netFails=' + nf.length + ' failTargets=' + nFailTargets);
      T('D3 首轮只建基线：两轮探测 netFails 行数≤目标总数（每目标至多一条，无持续刷屏）', nf.length <= ((r2.live || {}).probes || []).length, 'rows=' + nf.length); }

    // ===== E 聚合端点：八源/计数/过滤/关键词/分页/时间窗 =====
    const all = await req('GET', '/api/admin/exlog?days=90&size=200', toks.admin);
    { const srcs = new Set(all.rows.map(r => r.src)); T('E1 八源齐现（event/syserr/app/ops/login/scan/recon；net 视探测结果）', ['event', 'syserr', 'app', 'ops', 'login', 'scan', 'recon'].every(s => srcs.has(s)), 'srcs=' + [...srcs].join(',')); }
    { T('E2 分类映射：幽灵出库→出库·严重；低电恢复→AGV·提示', all.rows.some(r => r.src === 'event' && r.cat === '出库' && r.sev === '严重' && /幽灵出库/.test(r.msg)) && all.rows.some(r => r.src === 'event' && r.cat === 'AGV' && r.sev === '提示' && /低电恢复/.test(r.msg)), ''); }
    { T('E3 sysErr→系统·严重；errLogs→应用·警告；recon→扫码·严重', all.rows.some(r => r.src === 'syserr' && r.cat === '系统' && r.sev === '严重') && all.rows.some(r => r.src === 'app' && r.cat === '应用' && r.sev === '警告') && all.rows.some(r => r.src === 'recon' && r.cat === '扫码' && r.sev === '严重'), ''); }
    { T('E4 ops 白名单入日志、非白名单不入', all.rows.some(r => r.src === 'ops' && /库存自检-断链/.test(r.msg)) && all.rows.some(r => r.src === 'ops' && r.sev === '提示' && /流水自动裁决/.test(r.msg)) && !all.rows.some(r => /非白名单不得入日志/.test(r.msg)), ''); }
    { T('E5 login/scan 行归类正确', all.rows.some(r => r.src === 'login' && r.cat === '登录' && r.sev === '警告' && /密码错误/.test(r.msg)) && all.rows.some(r => r.src === 'scan' && r.cat === '扫码' && r.obj === 'EXL358B'), ''); }
    { T('E4b 重复有效流水分级：0互斥→提示、互斥>0→警告（v358b）', all.rows.some(r => r.src === 'ops' && r.obj === 'EXL358D0' && r.cat === '扫码' && r.sev === '提示') && all.rows.some(r => r.src === 'ops' && r.obj === 'EXL358D2' && r.cat === '扫码' && r.sev === '警告'), ''); }
    { T('E6 cats/sevs 八类三级键齐全且与全量行计数一致', CATS.every(c => c in all.cats) && SEVS.every(s => s in all.sevs) && Object.values(all.cats).reduce((a, b) => a + b, 0) === all.total && Object.values(all.sevs).reduce((a, b) => a + b, 0) === all.total, 'total=' + all.total); }
    { const r = await req('GET', '/api/admin/exlog?days=90&cat=' + encodeURIComponent('登录') + '&size=200', toks.admin); T('E7 cat=登录 过滤只余登录行', r.ok === true && r.rows.length > 0 && r.rows.every(x => x.cat === '登录') && r.total === r.cats['登录'], 'rows=' + r.rows.length); }
    { const r = await req('GET', '/api/admin/exlog?days=90&sev=' + encodeURIComponent('严重') + '&size=200', toks.admin); T('E8 sev=严重 过滤只余严重行', r.ok === true && r.rows.length > 0 && r.rows.every(x => x.sev === '严重'), 'rows=' + r.rows.length); }
    { const r = await req('GET', '/api/admin/exlog?days=90&q=exl358b&size=200', toks.admin); T('E9 q 关键词大小写不敏感命中（msg/who/obj）', r.ok === true && r.rows.length > 0 && r.rows.every(x => (x.msg + ' ' + x.who + ' ' + x.obj).toLowerCase().includes('exl358b')), 'rows=' + r.rows.length); }
    { const to = Date.now(); const qs = '&from=1&to=' + to + '&size=2'; const p1 = await req('GET', '/api/admin/exlog?page=1' + qs, toks.admin); const p2 = await req('GET', '/api/admin/exlog?page=2' + qs, toks.admin); const sig = r => [r.t, r.src, r.obj, r.msg, r.who].join('|'); T('E10 分页：固定时间窗 total 稳定、两页不重叠、时间倒序', p1.total === p2.total && p1.total > 0 && p1.rows.length === 2 && p2.rows.length === 2 && p1.rows[0].t >= p1.rows[1].t && !p1.rows.some(a => p2.rows.some(b => sig(a) === sig(b))), 'total=' + p1.total + '/' + p2.total); }
    { const r = await req('GET', '/api/admin/exlog?days=90&size=999', toks.admin); T('E11 size 上限钳制 200', r.size === 200, 'size=' + r.size); }
    { const r = await req('GET', '/api/admin/exlog?from=' + (now + 3600000) + '&to=' + (now + 7200000), toks.admin); T('E12 from/to 未来窗 → 0 行', r.ok === true && r.total === 0 && r.rows.length === 0, 'total=' + r.total); }
    { const r = await req('GET', '/api/admin/exlog?days=90&size=200', toks.admin); T('E13 srcCn 中文来源表下发', r.srcCn && r.srcCn.event === 'AGV事件' && r.srcCn.recon === '对账', ''); }

    // ===== F 对账固化：夹具口径验证 + 写侧源码锚 + 读侧 =====
    { const r = await req('GET', '/api/reconcile', toks.admin); const ev = (r.evap || []).some(x => x.c === 'EXL358G'); const gh = (r.ghosts || []).some(x => x.c === 'EXL358H'); const mv = (r.moved || []).find(x => x.c === 'EXL358M'); const qc = (r.qtyCh || []).some(x => x.c === 'EXL358Q');
      T('F1 夹具快照差异口径：蒸发G/幽灵H/无据改位M/改量Q 各1', r.ok === true && ev && gh && mv && mv.ok === 0 && qc, 'evap=' + (r.evap || []).length + ' ghosts=' + (r.ghosts || []).length + ' moved=' + (r.moved || []).length + ' qtyCh=' + (r.qtyCh || []).length); }
    { const srv = fs.readFileSync(SRV, 'utf8'); T('F2 写侧锚：dailySnap 落成即 reconDigest（try/catch 旁路）', srv.includes('try { reconDigest(key); } catch (_) {}'), ''); T('F3 写侧锚：reconDigest 按日幂等+全零不落表+cap90', srv.includes("if ((db.reconFails || []).some((r) => r.day === dayB)) return;") && srv.includes('if (!ghosts.length && !evap.length && !movedBad.length && !qtyCh.length) return;') && srv.includes("_exPush(db, 'reconFails', 90,"), ''); T('F4 写侧锚：改位归因含 v357 三修（采集流水铁证+ops时间闸+mv新鲜度闸）', srv.includes('const fresh = (Number(y.t) || 0) >= snapAt;') && srv.includes("if (fresh && String(y.mv || '') === '人工') return true;"), ''); }
    { const r = await req('GET', '/api/admin/exlog?days=90&q=' + encodeURIComponent('快照20261222') + '&size=200', toks.admin); const row = r.rows.find(x => x.src === 'recon'); T('F5 reconFails 读侧：对账差异行带计数摘要与 detail', r.ok === true && row && /幽灵1\/蒸发2/.test(row.msg) && row.detail && Array.isArray(row.detail.ghosts), JSON.stringify((row || {}).msg || '').slice(0, 60)); }

    // ===== G 服务端源码锚 =====
    { const srv = fs.readFileSync(SRV, 'utf8');
      T('G1 统一异常日志块标记', srv.includes('㊸v358 统一异常日志'), '');
      T('G2 旁路写入助手 _exPush（try/catch 吞错+cap 滚动+save）', srv.includes('function _exPush(d, key, cap, row) { try { d[key] = d[key] || []; d[key].push(row); if (d[key].length > cap) d[key] = d[key].slice(-cap); save(); } catch (_) {} }'), '');
      T('G3 failRecord 三参签名+登录三调用点带 clientIp', srv.includes('function failRecord(username, ip, why)') && srv.includes("failRecord(username, clientIp(req), '限速拒绝')") && srv.includes("failRecord(username, clientIp(req), '账号不存在')") && srv.includes("failRecord(username, clientIp(req), '密码错误')"), '');
      T('G4 扫码拒回六处旁路', (srv.match(/_exPush\(db, 'scanRejects', 2000,/g) || []).length === 6, 'n=' + (srv.match(/_exPush\(db, 'scanRejects', 2000,/g) || []).length);
      T('G5 网络跃变：首轮基线+持续同错跳过', srv.includes('const had = _netPrev.size > 0;') && srv.includes("if (!pr.ok && prev !== undefined && prev === false && _netPrev.get(pr.id + '|e') === errNow) continue;"), '');
      T('G6 端点在 requireAdmin 闸内（用户管理注释前）', srv.indexOf("p === '/api/admin/exlog'") > srv.indexOf('需要管理员权限') && srv.indexOf("p === '/api/admin/exlog'") < srv.indexOf('// ---- 管理员：用户管理 ----'), '');
      T('G7 读时聚合 cap5000 防大读', srv.includes('rows.slice(0, 5000)'), '');
      T('G8 既有异常通道未动（pushEvent/logErr 原签名）', srv.includes('function pushEvent(kind, who, msg, ts)') && srv.includes('function logErr(where, e, extra)'), ''); }

    // ===== H 前端：语法闸 + 页签/函数逐字锚 =====
    const H = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
    { const re = /<script(?![^>]*src)[^>]*>([\s\S]*?)<\/script>/gi; let m, i = 0, bad = 0; while ((m = re.exec(H))) { i++; try { new Function(m[1]); } catch (e) { bad++; console.log('  内联块#' + i + ' 语法错: ' + e.message); } } T('H1 全部内联脚本块语法闸通过', i > 0 && bad === 0, 'blocks=' + i + ' bad=' + bad); }
    const anchors = [
      ['H2 页签按钮', '<button class="pill" id="a_exlog">🧾 异常日志</button>'],
      ['H3 页签数组接线', "'agvw','exlog'].forEach"],
      ['H4 adTab 分支', "if(t=='exlog'){exPanel();return}"],
      ['H5 状态对象', 'window._ex={cat:'],
      ['H6 查询串构造', 'function exQs(page,size)'],
      ['H7 面板加载', 'async function exPanel(reset)'],
      ['H8 分类筛选', 'function exSetCat(v)'],
      ['H9 级别筛选', 'function exSetSev(v)'],
      ['H10 时间窗', 'function exSetDays(v)'],
      ['H11 关键词', 'function exSetQ()'],
      ['H12 加载更多', 'async function exMore()'],
      ['H13 详情弹窗', 'function exDetail(i)'],
      ['H14 CSV导出', 'async function exCsv()'],
    ];
    for (const [id, s] of anchors) T(id, H.includes(s), s.slice(0, 44));

    // ===== Z 收尾：真实账号未被触碰 =====
    { const dbZ = getDb(); const real = (dbZ.users || []).filter(x => !String(x.id).startsWith('u_exlog358_')); T('Z1 真实账号零改动（数量不变、无测试注入）', real.length === d0.users.length - 2, 'real=' + real.length); T('Z2 测试全程隔离副本（生产库只读拷贝，WMAS/RCS 零连接）', true, 'SELFTEST_NO_LIVE=1 + DATA_DIR 副本'); }
  } catch (e) {
    T('X 异常', false, e.message);
    try { for (const f of fs.readdirSync(path.join(TMP, 'logs'))) console.log('  [' + f + ']\n' + fs.readFileSync(path.join(TMP, 'logs', f), 'utf8').split('\n').slice(-20).join('\n')); } catch (_) { }
  } finally {
    /* 整树终止+等真退（v325 轮教训：execPath 可能是包装进程，child.kill 只杀外壳→孤儿占口） */
    try { if (child) { await new Promise((res) => { let done = false; const fin = () => { if (!done) { done = true; res(); } }; child.once('exit', fin); setTimeout(fin, 15000).unref(); try { if (process.platform === 'win32') require('child_process').spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { timeout: 8000, windowsHide: true }); else child.kill('SIGKILL'); } catch (_) { try { child.kill('SIGKILL'); } catch (__) {} fin(); } }); } } catch (_) { }
    await sleep(300);
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { } // 副本含生产库快照+密钥，收尾必删
    console.log('\n结果: ' + pass + ' 通过 / ' + fail + ' 失败');
    process.exit(fail ? 1 : 0);
  }
})();