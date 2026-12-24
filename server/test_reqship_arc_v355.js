// ㊵v355 发料历史档案（reqShipArc）端到端验证
// 背景（12-24 N26L220190 实锤）：发料→退回(原货位被占未复挂)→整单取消后 issued 清空，
//   全链路只认 issued → 领料/发料/退回节点集体蒸发，用户看"无出库历史"再直调补出库；
//   蒸发自检也只扫 issued → 悬空框漏检。
// 修法：①发料成功即写独立档案（退回/取消不清档）；②trace 相关性/明细/兜底节点并入档案；
//   ③不变量④加档案第四证据源（终结单档案框三处无归宿点名）；④migrate 从 history 重建存量档案。
// 夹具全自造、不碰生产库；端口 9970 起（低冲突区），身份校验防僵尸实例。
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto');
const TDIR = path.join(__dirname, '_reqship_v355');
const START = Number(process.env.HS_PORT || 9970);
const sleep = ms => new Promise(r => setTimeout(r, ms));
let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? '✅' : '❌'} ${n}${i !== undefined ? '  [' + String(i).slice(0, 130) + ']' : ''}`); };
(async () => {
  let srv = null, URL2 = '';
  const killTree = () => { try { if (srv && srv.exitCode === null) cp.execSync(`taskkill /pid ${srv.pid} /T /F`, { stdio: 'ignore', windowsHide: true }); } catch (_) {} };
  const PORT_OF = () => Number(String(URL2).split(':').pop());
  const spawnUp = async (start) => {
    for (let p = start; p < start + 20; p++) {
      const myStart = Date.now() - 2000;
      const url = 'http://127.0.0.1:' + p;
      const s = cp.spawn(process.execPath, ['server.js'], { cwd: __dirname, env: Object.assign({}, process.env, { SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1', PORT: String(p), HOST: '127.0.0.1', DATA_DIR: TDIR }), stdio: ['ignore', 'pipe', 'pipe'] }); // ㊵v355 显式带自愈闸豁免（直跑不依赖 runner 注入，v334 同款）
      let mine = false;
      for (let i = 0; i < 24 && !mine; i++) {
        await sleep(250);
        try { const hj = await (await fetch(url + '/api/health', { signal: AbortSignal.timeout(700) })).json(); if (hj && hj.code && hj.code.startedAt && Date.parse(hj.code.startedAt) >= myStart) mine = true; } catch (_) {}
      }
      if (mine) return { p, s, url };
      try { cp.execSync(`taskkill /pid ${s.pid} /T /F`, { stdio: 'ignore', windowsHide: true }); } catch (_) {}
      await sleep(300);
    }
    throw new Error('连续 20 端口无【本轮】实例（僵尸占口，请清理残留 server.js）');
  };
  try {
    fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
    const salt = crypto.randomBytes(16).toString('hex'), PW = 'E2e#Hs!355';
    const hp = (p) => crypto.scryptSync(p, salt, 32).toString('hex');
    const ts = new Date().toISOString();
    const PN = 'T355PART', GA = 'N26V355A001', GB = 'N26V355B001', GC = 'N26V355C001', OCC = 'N26V355OCC1';
    const mkItem = (qty, issued) => ({ partNo: PN, itemName: '档案件', qty, issued: issued || [], transferred: false });
    const db0 = {
      users: [{ id: 'u_a355', username: 'arc_u', name: '档案测试管理', role: 'admin', enabled: true, createdAt: ts, mustChangePw: false, salt, passHash: hp(PW) }],
      features: { admin: { requisition: true, agv_control: true } },
      sessions: {}, devices: {}, ops: [], notifications: [], scanlog: {}, agvQueue: [], agvTasks: {}, carEvents: [], inspects: [],
      params: { invariantAlertOn: 1, outConsumeLedger: 0, strictFifo: 1 },
      ledger: [
        { c: GA, l: 'NB03-A-11-01', p: PN, n: '档案件', q: 100, f: '托盘', t: Date.now() - 864e5, by: '张三', b: 'B', pid: 'TPA' },
        { c: GB, l: 'NB03-A-11-02', p: PN, n: '档案件', q: 200, f: '托盘', t: Date.now() - 864e5, by: '张三', b: 'B', pid: 'TPB' },
        { c: OCC, l: 'NB03-A-11-02', p: 'OTHERPN', n: '占位件', q: 50, f: '托盘', t: Date.now() - 36e5, by: '李四', b: 'B', pid: 'TPO' }, // 占住 GB 原货位（异零件）→取消时 GB 未复挂
        // GC 不入账本：模拟 N26L220190 存量悬空（发料拣下→退回未复挂→取消，账本无行）
      ],
      requisitions: [
        { id: 'req_v355_r1', no: 'LLV355R1', by: 'u_a355', byName: '档案测试管理', status: 'accepted', acceptedBy: '档案测试管理', acceptedAt: ts, createdAt: ts, history: [], items: [mkItem(100)] },
        { id: 'req_v355_r2', no: 'LLV355R2', by: 'u_a355', byName: '档案测试管理', status: 'accepted', acceptedBy: '档案测试管理', acceptedAt: ts, createdAt: ts, history: [], items: [mkItem(200)] },
        // R3=存量自愈夹具：只有 history 发料/退回行、无档案、issued 已清空（模拟 N26L220190 历史单）
        { id: 'req_v355_r3', no: 'LLV355R3', by: 'u_a355', byName: '档案测试管理', status: 'cancelled', createdAt: ts, history: [
          { time: ts, by: '档案测试管理', text: `发料 ${PN} 标签 ${GC}（300件，累计 300/300）` },
          { time: ts, by: '档案测试管理', text: `↩️ 退回 ${PN} 标签 ${GC}（300件，原货位 NB03-A-11-03 现已被 ${OCC} 登记占用，未复挂——该框请按实物位置用「位置登记」补账，累计 0/300）（档案测试管理）` },
        ], items: [mkItem(300)] },
        // R4=已转MES终结单：档案框有出库归宿，不得被哨兵误报、不得重复补兜底节点
        { id: 'req_v355_r4', no: 'LLV355R4', by: 'u_a355', byName: '档案测试管理', status: 'done', createdAt: ts, history: [
          { time: ts, by: '档案测试管理', text: `发料 ${PN} 标签 N26V355D001（50件，累计 50/50）` },
        ], items: [{ partNo: PN, itemName: '档案件', qty: 50, issued: [{ c: 'N26V355D001', q: 50, l: 'NB03-A-11-04', b: 'B' }], transferred: true }] },
      ],
      outbound: { o_v355: { orderNo: 'DTV355D1', linkReqNo: 'LLV355R4', createdAt: Date.now(), at: new Date().toISOString(), operator: 'u_a355', toLoc: '线边仓', items: [{ code: PN, barcode: 'N26V355D001', qty: 50 }] } },
      wmasConfig: null, rcsConfig: null, rcsStations: {},
    };
    fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(db0));
    const up = await spawnUp(START); srv = up.s; URL2 = up.url;
    const post2 = async (p2, tk, body) => { const r = await fetch(URL2 + p2, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(tk ? { Authorization: 'Bearer ' + tk } : {}) }, body: JSON.stringify(body || {}) }); return { status: r.status, json: await r.json().catch(() => ({})) }; };
    const get2 = async (p2, tk) => { const r = await fetch(URL2 + p2, { headers: tk ? { Authorization: 'Bearer ' + tk } : {} }); return { status: r.status, json: await r.json().catch(() => ({})) }; };
    const tk = (await post2('/api/login', null, { username: 'arc_u', password: PW, dev: 'ARC', kind: 'pda' })).json.token;
    C('护栏 实例就绪(身份校验)+登录', !!tk); if (!tk) throw new Error('登录失败');
    // — V3 migrate 存量自愈：R3 只有 history 无档案 → 启动即重建（含原货位回捞）
    await sleep(700);
    let disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    const arcC = (disk.reqShipArc || {})[GC];
    C('★★★ V3 存量自愈：只有 history 的已取消单 R3 启动即建档', !!arcC && arcC.no === 'LLV355R3' && arcC.q === 300, JSON.stringify(arcC));
    C('★★ V3 自愈档案原货位从「退回…原货位」行回捞', arcC && arcC.l === 'NB03-A-11-03', arcC && arcC.l);
    const arcD = (disk.reqShipArc || {})['N26V355D001'];
    C('★ V3 已转MES单 R4 的发料行同样建档（留痕完整）', !!arcD && arcD.no === 'LLV355R4', JSON.stringify(arcD));
    // — V1 发料成功即写档（R1 扫 GA，严格FIFO下唯一在架建议框）
    const s1 = await post2('/api/requisitions/req_v355_r1/scan', tk, { partNo: PN, barcode: GA, qty: 100 });
    C('★★★ V1 发料成功', s1.json.ok === true, 'st=' + s1.status + ' msg=' + (s1.json.msg || ''));
    await sleep(700);
    disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    const arcA = (disk.reqShipArc || {})[GA];
    C('★★★ V1 发料即落独立档案（no/pn/q/l/by 齐全）', !!arcA && arcA.no === 'LLV355R1' && arcA.pn === PN && arcA.q === 100 && arcA.l === 'NB03-A-11-01' && arcA.by === '档案测试管理', JSON.stringify(arcA));
    // — V2a 正常回挂取消：issued 清空但档案仍在，全链路发料史不蒸发
    const c1 = await post2('/api/requisitions/req_v355_r1/cancel', tk, { reason: '现场误下' });
    C('★★ V2a 取消成功且 issued 清空', c1.json.ok === true && (((c1.json.req || {}).items || [])[0] || {}).issued.length === 0, 'st=' + c1.status);
    await sleep(700);
    disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    C('★★★ V2a 取消后档案仍在（退回不清档）', !!(disk.reqShipArc || {})[GA]);
    C('★★ V2a 正常取消回挂账本（既有契约不破坏）', (disk.ledger || []).some((x) => String(x.c).toUpperCase() === GA && String(x.src || '') === '退回复位'));
    let tr = (await get2('/api/trace?q=' + GA, tk)).json;
    let evs = tr.events || [];
    C('★★★ V2a 全链路仍见发料节点（不再蒸发）', evs.some((e) => e.kind === 'req' && /发料/.test(e.title) && e.title.includes(GA)), 'count=' + tr.count);
    C('★★ V2a 领料下单节点在且明细含本框行', evs.some((e) => /领料下单 LLV355R1/.test(e.title) && e.detail.includes(PN)), JSON.stringify(evs.filter((e) => /领料下单/.test(e.title)).map((e) => e.detail)));
    const mA = (tr.milestones || []).find((m) => m.k === 'req') || {};
    C('★★ V2a 领料里程碑达成（t>0）', Number(mA.t) > 0, JSON.stringify(mA));
    C('★ V2a 回挂在架框不补「曾发料后退回」兜底（history 已有发料行）', !evs.some((e) => e.kind === 'reqship' && e.title.includes(GA)));
    // — V2b 原货位被占取消：未复挂 → 档案兜底节点 + 里程碑 + 哨兵点名（N26L220190 场景复刻）
    const s2 = await post2('/api/requisitions/req_v355_r2/scan', tk, { partNo: PN, barcode: GB, qty: 200 });
    C('★★ V2b 发料成功（原货位将被异零件占用）', s2.json.ok === true, 'msg=' + (s2.json.msg || ''));
    const c2 = await post2('/api/requisitions/req_v355_r2/cancel', tk, { reason: '整单取消' });
    C('★★ V2b 取消成功', c2.json.ok === true, 'st=' + c2.status);
    const h2 = ((c2.json.req || {}).history || []).map((h) => h.text).join('|');
    C('★★ V2b 履历明示未复挂（原货位被占）', /未复挂/.test(h2), h2.slice(-160));
    await sleep(700);
    disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    C('★★★ V2b 未复挂：账本无 GB 行但档案仍在', !(disk.ledger || []).some((x) => String(x.c).toUpperCase() === GB) && !!(disk.reqShipArc || {})[GB]);
    tr = (await get2('/api/trace?q=' + GB, tk)).json;
    evs = tr.events || [];
    C('★★★ V2b 全链路见发料/退回/取消节点（issued 已清空仍完整）', evs.some((e) => /发料/.test(e.title) && e.title.includes(GB)) && evs.some((e) => /退回/.test(e.title)) && evs.some((e) => /取消/.test(e.title)), 'count=' + tr.count);
    const mB = (tr.milestones || []).find((m) => m.k === 'req') || {};
    C('★★ V2b 领料里程碑达成（不再整站蒸发）', Number(mB.t) > 0, JSON.stringify(mB));
    // — V2c 档案兜底节点：预置档案+已取消单但 history 无发料行（模拟履历被清理/归档）→ 补灰节点
    const GE = 'N26V355E001';
    disk.reqShipArc[GE] = { no: 'LLV355R5', pn: PN, q: 400, l: 'NB03-A-11-09', at: Date.now() - 36e5, by: '档案测试管理', em: 0 };
    disk.requisitions.push({ id: 'req_v355_r5', no: 'LLV355R5', by: 'u_a355', byName: '档案测试管理', status: 'cancelled', createdAt: ts, history: [], items: [mkItem(400)] });
    disk.scanlog['s_v355_ge'] = { code: GE, pn: PN, q: 400, wt: 0, st: 'NB03-A-11-09', t: Date.now() - 72e5, op: '张三' };
    fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(disk));
    killTree(); await sleep(600);
    const up2 = await spawnUp(PORT_OF()); srv = up2.s; URL2 = up2.url;
    const tk2 = (await post2('/api/login', null, { username: 'arc_u', password: PW, dev: 'ARC', kind: 'pda' })).json.token;
    C('护栏 重启实例就绪+登录', !!tk2); if (!tk2) throw new Error('重启后登录失败');
    tr = (await get2('/api/trace?q=' + GE, tk2)).json;
    evs = tr.events || [];
    const eE = evs.find((e) => e.kind === 'reqship' && e.title.includes(GE));
    C('★★★ V2c 履历缺失时档案兜底节点「曾发料后退回」出现', !!eE, JSON.stringify(eE || {}).slice(0, 160));
    C('★★ V2c 兜底节点带单号/零件/件数/原货位', !!eE && eE.detail.includes('LLV355R5') && eE.detail.includes(PN) && eE.detail.includes('400') && eE.detail.includes('NB03-A-11-09'), eE && eE.detail);
    const mE = (tr.milestones || []).find((m) => m.k === 'req') || {};
    C('★★ V2c 仅档案留痕也点亮领料里程碑（need+t）', Number(mE.t) > 0 && mE.need === true, JSON.stringify(mE));
    // — V4 已转MES框不误报：D001 有出库归宿 → 无兜底节点、哨兵不点名
    tr = (await get2('/api/trace?q=N26V355D001', tk2)).json;
    evs = tr.events || [];
    C('★★ V4 已转MES框不补兜底节点（history 发料行在）', !evs.some((e) => e.kind === 'reqship'), 'count=' + tr.count);
    C('★ V4 已转MES框出库节点在', evs.some((e) => e.kind === 'out' && /DTV355D1/.test(e.title)));
    // — V5 不变量④第四证据源：GB(未复挂)/GC(存量悬空)/GE(档案悬空) 点名；GA(已回挂)/D001(已转MES) 不误报
    await sleep(15000);
    const hj = (await get2('/api/health', tk2)).json;
    const ic = hj.invariant || {};
    C('★★★ V5 哨兵点名档案悬空框（lost≥3：GB/GC/GE）', (ic.lost || 0) >= 3, 'invariant=' + JSON.stringify(ic));
    const disk2 = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    let alertTxt = JSON.stringify(disk2.ops || []) + JSON.stringify(disk2.notifications || []);
    try { const od = path.join(TDIR, 'ops'); if (fs.existsSync(od)) for (const f of fs.readdirSync(od)) alertTxt += fs.readFileSync(path.join(od, f), 'utf8'); } catch (_) {}
    const evap = alertTxt.split('在途蒸发').slice(1).join('在途蒸发') + alertTxt.split('账实自检').slice(1).join('账实自检'); // 只取蒸发告警相关文本判点名对象
    C('★★ V5 点名对象含 GB/GC/GE（档案第四证据源生效）', evap.includes(GB) && evap.includes(GC) && evap.includes(GE), evap.slice(0, 160));
    C('★★ V5 已回挂 GA 与已转MES D001 不被蒸发点名', !evap.includes(GA) && !evap.includes('N26V355D001'), '');
    C('★ 进程存活', (await fetch(URL2 + '/api/health')).ok === true);
  } catch (e) { total++; fail++; console.log('❌ 异常：' + e.message); }
  finally {
    killTree();
    await sleep(400);
    try { fs.rmSync(TDIR, { recursive: true, force: true }); } catch (_) {}
  }
  console.log('\n结果: ' + (total - fail) + ' 通过 / ' + fail + ' 失败  （隔离副本，生产库零写入）');
  process.exit(fail ? 1 : 0);
})();