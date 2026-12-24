// ㊷v357 快照改位归因三修回归（12-24 用户实锤：39 项一楼→二楼正常采集转入被裸标"人工挪框"）
// ①采集流水铁证判据：快照A后有该码有效流水且货位=新位 → ✅采集转入·操作人（NB04 新位=来料登记）
// ②ops 留痕时间闸：快照A之前的无关叫车不再给本次改位发假✅
// ③mv 兜底新鲜度闸：mv=人工/AGV 只有行登记时刻 t≥快照A 才可作本次搬运证据（AGV移库落账不更新mv，陈旧mv会说谎）
// 隔离实例（生产 db.json 只读拷贝），合成码自造两日快照，不依赖生产快照内容。
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto');
const TDIR = path.join(__dirname, '_rcm_v357'), PORT = Number(process.env.HS_PORT || 9972);
const BASE = 'http://127.0.0.1:' + PORT;
const sleep = ms => new Promise(r => setTimeout(r, ms));
let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? 'PASS' : 'FAIL!'} ${n}${i !== undefined ? '  [' + String(i).slice(0, 200) + ']' : ''}`); };
const snapDay = (d) => d.getFullYear() + String(d.getMonth() + 1).padStart(2, '0') + String(d.getDate()).padStart(2, '0');
(async () => {
  let srv;
  const killTree = () => { try { if (srv && srv.exitCode === null) cp.execSync(`taskkill /pid ${srv.pid} /T /F`, { stdio: 'ignore', windowsHide: true }); } catch (_) {} };
  try {
    fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
    fs.copyFileSync(path.join(__dirname, 'data', 'db.json'), path.join(TDIR, 'db.json'));
    fs.copyFileSync(path.join(__dirname, 'data', 'secret.key'), path.join(TDIR, 'secret.key'));
    const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    const salt = crypto.randomBytes(16).toString('hex');
    db0.users.push({ id: 'u_rcm', username: 'e2e_rcm', name: 'E2E归因', role: 'warehouse', enabled: true, createdAt: Date.now(), mustChangePw: false, salt, passHash: crypto.scryptSync('E2e#Rcm!pw', salt, 32).toString('hex') });
    const now = Date.now();
    const dayA = new Date(now - 2 * 864e5), dayB = new Date(now - 1 * 864e5); // 两份历史日快照：dailySnap 只写"今天"，不会覆盖
    const snapAt = now - 2 * 864e5 + 10 * 3600e3, midAt = now - 1.5 * 864e5; // A 时刻与快照间时刻
    const epoch = String(db0.ledgerEpoch || 'V357TEST');
    const PFX = 'RCMV357';
    const codes = ['01', '02', '03', '04', '05', '06', '07'].map(s => PFX + s);
    const [cScan, cScanBad, cOps, cOpsOld, cFresh, cStaleMv, cRecv] = codes;
    const mk = (c, l, mv, t, src) => ({ c, l, f: '2.4米铁框', t, p: '88V35701', n: '归因测试件', q: 100, b: '', pid: '', mv, src: src || '', by: '夹具', rec: t, hist: [] });
    // 快照A：7 码全在一楼来料区（03/04/05/06 带陈旧 mv=人工，模拟早前人工登记）
    const itemsA = codes.map((c, i) => mk(c, 'NB04-A-01-' + String(i + 1).padStart(3, '0'), (i >= 2 && i <= 5) ? '人工' : '登记', snapAt - 3600e3, '来料区'));
    // 快照B：改位后形态
    const itemsB = [
      mk(cScan, 'NB03-F-11-09', '人工', midAt, '来料区'),          // ①有快照后采集流水且货位精确匹配 → 采集转入
      mk(cScanBad, 'NB03-F-11-10', '人工', snapAt - 3600e3, '来料区'), // ①流水存在但货位不匹配新位+mv陈旧 → 不得给✅
      mk(cOps, 'NB02-D-15-1F', 'AGV', midAt, '来料区'),            // ②快照后有入库叫车留痕 → 叫车归因
      mk(cOpsOld, 'NB02-D-15-2F', '登记', midAt, '来料区'),        // ②只有快照A之前的叫车留痕+mv陈旧 → 时间闸拦下=无据
      mk(cFresh, 'NB03-F-11-11', '人工', midAt, 'NB03-F-11-11'),   // ③mv=人工且行登记时刻新鲜 → 人工挪框✅
      mk(cStaleMv, 'NB02-A-16-4F', '人工', snapAt - 3600e3, '来料区'), // ③mv=人工但行登记时刻陈旧（AGV移库不更新mv形态）→ 不得✅
      mk(cRecv, 'NB04-A-02-001', '登记', midAt, '来料区'),         // ①新位仍在NB04且有流水 → 来料登记
    ];
    const snapDir = path.join(TDIR, 'snapshots'); fs.mkdirSync(snapDir, { recursive: true });
    fs.writeFileSync(path.join(snapDir, 'ledger-' + snapDay(dayA) + '.json'), JSON.stringify({ at: new Date(snapAt).toISOString(), epoch, items: itemsA }));
    fs.writeFileSync(path.join(snapDir, 'ledger-' + snapDay(dayB) + '.json'), JSON.stringify({ at: new Date(now - 864e5 + 10 * 3600e3).toISOString(), epoch, items: itemsB }));
    // 只保留这两份快照（拷贝库不带 snapshots 目录，这里全新建）
    // 采集流水：cScan 命中新位；cScanBad 货位不匹配；cRecv 命中 NB04 新位；cOpsOld 无流水
    db0.scanlog = db0.scanlog || {};
    db0.scanlog[cScan + '|' + midAt] = { code: cScan, t: midAt, st: 'NB03-F-11-09', gl: 'NB03-F-11-09', op: '测试采集员', pn: '88V35701', q: 100 };
    db0.scanlog[cScanBad + '|' + midAt] = { code: cScanBad, t: midAt, st: 'NB03-F-11-99', gl: 'NB03-F-11-99', op: '测试采集员', pn: '88V35701', q: 100 };
    db0.scanlog[cRecv + '|' + midAt] = { code: cRecv, t: midAt, st: 'NB04-A-02-001', gl: 'NB04-A-02-001', op: '测试登记员', pn: '88V35701', q: 100 };
    // 作废流水不得作证：cStaleMv 有一条快照后但已作废的匹配流水
    db0.scanlog[cStaleMv + '|' + midAt] = { code: cStaleMv, t: midAt, st: 'NB02-A-16-4F', gl: 'NB02-A-16-4F', op: '测试采集员', cx: true, pn: '88V35701', q: 100 };
    // ops 留痕（JSONL 权威层）：cOps 快照后叫车；cOpsOld 只有快照A之前的叫车
    const opsDir = path.join(TDIR, 'ops'); fs.mkdirSync(opsDir, { recursive: true });
    const opsDay = (t) => { const d = new Date(t); return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); };
    const opRow = (t, act, obj, det) => JSON.stringify({ t, by: '测试仓管', role: 'warehouse', act, obj, det, dev: '', ip: '' }) + '\n';
    fs.appendFileSync(path.join(opsDir, 'ops-' + opsDay(midAt) + '.jsonl'), opRow(midAt, '入库叫车', cOps, 'NB04-A-01-003→NB02-CK-06'));
    fs.appendFileSync(path.join(opsDir, 'ops-' + opsDay(snapAt - 3600e3) + '.jsonl'), opRow(snapAt - 3600e3, '入库叫车', cOpsOld, 'NB04-A-01-004→NB02-CK-06'));
    // 账本行也放进 db（服务端幽灵/蒸发佐证要读，且 dailySnap 若触发写的是"今天"第三份快照——两份历史快照不受影响）
    db0.ledger = (db0.ledger || []).concat(itemsB);
    db0.ledgerEpoch = epoch;
    fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(db0));
    const t0 = Date.now();
    srv = cp.spawn(process.execPath, ['server.js'], { cwd: __dirname, env: Object.assign({}, process.env, { SELFTEST_NO_LIVE: '1', PORT: String(PORT), HOST: '127.0.0.1', DATA_DIR: TDIR }), stdio: ['ignore', 'pipe', 'pipe'] });
    process.on('exit', killTree);
    let up = false;
    for (let i = 0; i < 40 && !up; i++) { await sleep(300); try { const r = await fetch(BASE + '/api/health', { signal: AbortSignal.timeout(900) }); if (!r.ok) continue; const hj = await r.json().catch(() => ({})); const sa = Date.parse(((hj.code || {}).startedAt) || '') || 0; if (sa && sa >= t0 - 3000) up = true; } catch (_) {} }
    C('护栏 隔离实例就绪', up); if (!up) throw new Error('实例未起');
    await sleep(9000); // 启动迁移链跑完再登录（v242 同款节奏）
    const lg = await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ username: 'e2e_rcm', password: 'E2e#Rcm!pw' }) }).then(r => r.json()).catch(() => ({}));
    C('护栏 登录成功', !!lg.token, lg.msg || '');
    if (!lg.token) throw new Error('登录失败');
    const rc = await fetch(BASE + '/api/reconcile', { headers: { Authorization: 'Bearer ' + lg.token } }).then(r => r.json());
    C('护栏 对账端点返回两日窗口', rc.ok && Array.isArray(rc.days) && rc.days.length === 2 && rc.days[0] === snapDay(dayA) && rc.days[1] === snapDay(dayB), JSON.stringify(rc.days));
    const mv = {}; for (const m of rc.moved || []) mv[m.c] = m;
    C('护栏 7 合成码全部进改位清单', codes.every(c => mv[c]), Object.keys(mv).filter(c => c.startsWith(PFX)).join(','));
    C('★★★ ① 采集流水铁证：货位匹配 → 采集转入·操作人 ✅', mv[cScan] && mv[cScan].ok === 1 && mv[cScan].why === '采集转入·测试采集员', mv[cScan] && mv[cScan].why);
    C('★★★ ①b 新位仍在来料区 → 来料登记·操作人 ✅', mv[cRecv] && mv[cRecv].ok === 1 && mv[cRecv].why === '来料登记·测试登记员', mv[cRecv] && mv[cRecv].why);
    C('★★ ①c 流水货位不匹配新位 → 不得借流水发✅', mv[cScanBad] && mv[cScanBad].ok === 0, mv[cScanBad] && (mv[cScanBad].why + '/ok=' + mv[cScanBad].ok));
    C('★★★ ② 快照后叫车留痕 → 入库叫车·操作人 ✅', mv[cOps] && mv[cOps].ok === 1 && /入库叫车/.test(mv[cOps].why), mv[cOps] && mv[cOps].why);
    C('★★★ ②b 快照A之前的叫车留痕不得作证（时间闸）', mv[cOpsOld] && mv[cOpsOld].ok === 0 && mv[cOpsOld].why === '查无搬运留痕', mv[cOpsOld] && (mv[cOpsOld].why + '/ok=' + mv[cOpsOld].ok));
    C('★★ ③ mv=人工且行登记时刻新鲜 → 人工挪框 ✅', mv[cFresh] && mv[cFresh].ok === 1 && /人工挪框/.test(mv[cFresh].why), mv[cFresh] && mv[cFresh].why);
    C('★★★ ③b mv=人工但行登记时刻陈旧+仅作废流水 → 不得✅（陈旧mv说谎形态）', mv[cStaleMv] && mv[cStaleMv].ok === 0, mv[cStaleMv] && (mv[cStaleMv].why + '/ok=' + mv[cStaleMv].ok));
    // 源码锚：三修判据在位（防回退）
    const src = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8');
    C('★ 源码锚 v357 三修注释在位', src.includes('㊷v357 归因三修'));
    C('★ 源码锚 ops 时间闸在位', src.includes("(Number(o.t) || 0) >= _snapAt && (String(o.det || '')"));
    C('★ 源码锚 mv 新鲜度闸在位', src.includes("const _fresh = (Number(y.t) || 0) >= _snapAt;"));
  } catch (e) { fail++; console.log('FAIL! 异常：' + e.message); }
  killTree();
  console.log(`\n${fail ? '❌ FAIL' : '✅ ALL PASS'}  ${total - fail}/${total}`);
  process.exit(fail ? 1 : 0);
})();