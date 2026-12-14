// ㉜v324b 领料转入货位自动分配（纯按领料人解析）取证
// 用户定案（12-14 二次澄清）：谁领料就按人员映射定货位——未配置的人走默认货位A109-1；
// 映射值可写具体码（A105-1）或组别名 prod/fin（引用默认生产位/成品组位，按组批量配人）。
// App 不再选类别；MES 查不到不拦单，留 autoLoc 建议码。
// 断言：①参数校验400矩阵+分组下发 ②未配置领料人走默认位（MES小写主档=大小写兜底实证）
// ③具体码映射 ④fin别名→成品组位 ⑤prod别名→默认位 ⑥me/login按人下发loc一致
// ⑦开关关=零自动 ⑧MES查无此码=建议码不拦单 ⑨旧端多传cat被忽略（按人解析不受累）
// ⑩默认位清空=未配置的人不自动（映射者不受累） ⑪fin组位清空=别名者不自动
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto'), http = require('http');
const TDIR = path.join(__dirname, 'data_e2e_reqloc_v324');
const PORT = 8558, MPORT = 8559, BASE = 'http://127.0.0.1:' + PORT;
fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(__dirname, 'data', 'db.json'), path.join(TDIR, 'db.json'));
fs.copyFileSync(path.join(__dirname, 'data', 'secret.key'), path.join(TDIR, 'secret.key'));
const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
const salt = crypto.randomBytes(8).toString('hex'), hp = (p, s) => crypto.scryptSync(p, s, 32).toString('hex');
db0.users = (db0.users || []).filter((u) => u.role === 'admin');
db0.users.push({ id: 'u_mt', username: 'u_mt', name: '物料员', role: 'material', enabled: true, salt, passHash: hp('E2e#P0!t', salt) });
db0.users.push({ id: 'u_fn', username: 'u_fn', name: '成品物料员', role: 'material', enabled: true, salt, passHash: hp('E2e#P0!n', salt) });
db0.users.push({ id: 'u_ad', username: 'u_ad', name: '管理员', role: 'admin', enabled: true, salt, passHash: hp('E2e#P0!d', salt) });
db0.features = db0.features || {}; for (const r of ['material', 'warehouse', 'admin']) db0.features[r] = Object.assign(db0.features[r] || {}, { requisition: true, agv_control: true });
// 闸门全关：本测试连开多单，防限流/冻结/时段误拦（v264/v108 口径与本功能无关）
db0.params = Object.assign(db0.params || {}, { throttleN: 0, reqHoursOn: 0, reqToLocOn: 1, reqToLocProd: 'A109-1', reqToLocFin: 'A101-1', reqToLocByUser: '' });
// MES 凭证走 PDA 上报兜底形态（专用账号双清，零外联）；mock 只认货位主档查询
delete db0.mesAccConfig;
db0.mesCred = { host: '127.0.0.1', port: String(MPORT), token: 'TK', moduleId: 'M', orgId: '' };
db0.requisitions = [];
let qN = 0;
const LOCMAP = {
  'a109-1': { WAREHOUSE_CODE: 'A109', WAREHOUSE_NAME: '焊-宁波-线边仓', DISTRICT_CODE: 'D1', DISTRICT_NAME: '接驳区', LOC_CODE: 'a109-1', LOC_NAME: '线边接驳位' }, // 故意小写=服务端大小写兜底实证
  'A101-1': { WAREHOUSE_CODE: 'A101', WAREHOUSE_NAME: '成品仓', DISTRICT_CODE: 'D2', DISTRICT_NAME: '成品区', LOC_CODE: 'A101-1', LOC_NAME: '成品接驳位' },
  'A105-1': { WAREHOUSE_CODE: 'A105', WAREHOUSE_NAME: '五号线边仓', DISTRICT_CODE: 'D3', DISTRICT_NAME: '五线区', LOC_CODE: 'A105-1', LOC_NAME: '五线接驳位' },
};
const mock = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  const send = (o) => { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(o)); };
  if (u.pathname === '/api/v1/invwarehousetransfer/getwarehousemodelinfo') { qN++; return send({ success: true, data: LOCMAP[u.searchParams.get('loccode')] || null }); }
  send({ success: false, message: 'no route' });
});
fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(db0));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fail = 0, total = 0;
const chkT = (n, c, why) => { total++; if (!c) fail++; console.log(`${c ? 'PASS' : 'FAIL!'} [${n}]${c ? '' : ' ←' + (why || '')}`); };
(async () => {
  await new Promise((r) => mock.listen(MPORT, '127.0.0.1', r));
  const srv = cp.spawn(process.execPath, [path.join(__dirname, 'server.js')], { env: { SELFTEST_NO_LIVE: '1', ...process.env, PORT: String(PORT), HOST: '127.0.0.1', DATA_DIR: TDIR }, stdio: ['ignore', 'ignore', 'ignore'] });
  let up = false; for (let i = 0; i < 60 && !up; i++) { await sleep(250); try { up = (await fetch(BASE + '/api/health')).ok; } catch (_) {} }
  if (!up) { console.log('FAIL! 服务未就绪'); srv.kill(); mock.close(); fs.rmSync(TDIR, { recursive: true, force: true }); process.exit(1); }
  for (let i = 0; i < 60; i++) { const rr = await fetch(BASE + '/api/requisitions/gate').catch(() => null); if (rr && rr.status !== 503) break; await sleep(1000); } // 自愈窗
  const login = async (u) => (await (await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ username: u, password: 'E2e#P0!' + u.slice(-1) }) })).json());
  const lgM = await login('u_mt'), lgA = await login('u_ad'), lgF = await login('u_fn');
  const tkM = lgM.token, tkA = lgA.token, tkF = lgF.token;
  if (!tkM || !tkA || !tkF) { console.log('FAIL! 登录失败', JSON.stringify(lgM).slice(0, 100), JSON.stringify(lgA).slice(0, 100), JSON.stringify(lgF).slice(0, 100)); srv.kill(); mock.close(); fs.rmSync(TDIR, { recursive: true, force: true }); process.exit(1); }
  const api = (p, o = {}) => fetch(BASE + p, { headers: { Authorization: 'Bearer ' + (o.t || tkM), 'Content-Type': 'application/json' }, method: o.method || 'GET', body: o.body ? JSON.stringify(o.body) : undefined }).then(async (r) => ({ st: r.status, j: await r.json() }));
  const saveP = (vals) => api('/api/admin/params', { t: tkA, method: 'POST', body: { values: vals } });
  let seq = 0;
  const mkReq = (t, extra) => api('/api/requisitions', { t, method: 'POST', body: { items: [{ partNo: '66V324' + String(++seq).padStart(4, '0'), itemName: 'V324测试件', qty: 10 }], remark: '', confirmDup: 1, ...(extra || {}) } });
  try {
    // ① 参数校验矩阵（400 点名，整批不碰）+ 分组/键定义下发
    const g0 = await api('/api/admin/params', { t: tkA });
    chkT('①参数GET含新组「领料转入货位」', (g0.j.groups || []).includes('领料转入货位'), JSON.stringify(g0.j.groups || []).slice(0, 160));
    const itOn = (g0.j.items || []).find((x) => x.k === 'reqToLocOn'), itBy = (g0.j.items || []).find((x) => x.k === 'reqToLocByUser');
    chkT('①开关键bool型+映射键text型+核心档', itOn && itOn.type === 'bool' && itOn.risk === 'core' && itBy && itBy.type === 'text' && itBy.grp === '领料转入货位', JSON.stringify({ itOn, itBy }).slice(0, 200));
    const b1 = await saveP({ reqToLocProd: 'bad code!' });
    chkT('★①货位码格式错400点名', b1.st === 400 && /货位码/.test(String(b1.j.msg || '')), b1.st + ' ' + JSON.stringify(b1.j).slice(0, 120));
    const b2 = await saveP({ reqToLocByUser: 'ghost_user=A109-1' });
    chkT('★①映射账号不存在400点名', b2.st === 400 && /ghost_user/.test(String(b2.j.msg || '')), b2.st + ' ' + JSON.stringify(b2.j).slice(0, 120));
    const b3 = await saveP({ reqToLocByUser: 'u_mt' });
    chkT('①映射缺=号格式400', b3.st === 400 && /格式/.test(String(b3.j.msg || '')), b3.st + ' ' + JSON.stringify(b3.j).slice(0, 120));
    const b4 = await saveP({ reqToLocOn: 1, reqToLocFin: 'A101 1' });
    chkT('①混批含非法键整批400（合法键也不落）', b4.st === 400, b4.st + ' ' + JSON.stringify(b4.j).slice(0, 120));
    // ② 未配置映射的领料人（u_mt）走默认位：A109-1 大写查不到→小写兜底命中，六字段+留痕齐
    const r2 = await mkReq(tkM);
    const tl2 = (r2.j.req || {}).toLoc || {};
    chkT('★②未配置领料人走默认位toLoc六字段', r2.j.ok === true && tl2.LOC_CODE === 'a109-1' && tl2.WAREHOUSE_NAME === '焊-宁波-线边仓' && tl2.LOC_NAME === '线边接驳位' && tl2.DISTRICT_CODE === 'D1', JSON.stringify(r2.j.req || r2.j).slice(0, 240));
    chkT('★②toLocAuto=1+history留痕+无cat字段', r2.j.req.toLocAuto === 1 && r2.j.req.cat === undefined && (r2.j.req.history || []).some((h) => /自动分配转入货位/.test(String(h.text || ''))), JSON.stringify({ a: r2.j.req.toLocAuto, c: r2.j.req.cat, h: (r2.j.req.history || []).length }));
    chkT('②大小写兜底实证（大写先查+小写补查=2次MES）', qN === 2, 'qN=' + qN);
    // ③ 具体码映射：u_mt=A105-1 → 建单即转 A105-1（大写主档一次命中）
    const s3 = await saveP({ reqToLocByUser: 'u_mt=A105-1' });
    chkT('③合法映射保存成功', s3.j.ok === true, JSON.stringify(s3.j).slice(0, 120));
    const qBefore3 = qN;
    const r3 = await mkReq(tkM);
    chkT('★③具体码映射生效（u_mt→A105-1）', r3.j.ok === true && (r3.j.req.toLoc || {}).LOC_CODE === 'A105-1' && (r3.j.req.toLoc || {}).WAREHOUSE_NAME === '五号线边仓', JSON.stringify(r3.j.req.toLoc || r3.j).slice(0, 160));
    chkT('③大写主档一次命中（不多查）', qN === qBefore3 + 1, 'qN=' + qN);
    // ④⑤ 组别名映射：u_mt=fin（成品组）、u_fn=prod（默认生产组）——按组批量配人
    const s4 = await saveP({ reqToLocByUser: 'u_mt=fin;u_fn=prod' });
    chkT('④别名映射保存成功（prod/fin过码校验）', s4.j.ok === true, JSON.stringify(s4.j).slice(0, 120));
    const r4 = await mkReq(tkM), r5 = await mkReq(tkF);
    chkT('★④fin别名→成品组位A101-1', r4.j.ok === true && (r4.j.req.toLoc || {}).LOC_CODE === 'A101-1', JSON.stringify(r4.j.req.toLoc || r4.j).slice(0, 160));
    chkT('★⑤prod别名→默认生产位（小写兜底）', r5.j.ok === true && (r5.j.req.toLoc || {}).LOC_CODE === 'a109-1', JSON.stringify(r5.j.req.toLoc || r5.j).slice(0, 160));
    // ⑥ me/login 按人下发 loc（服务端已解析好，App 只展示）
    const me6 = await api('/api/me', { t: tkM }), me6f = await api('/api/me', { t: tkF }), me6a = await api('/api/me', { t: tkA });
    chkT('★⑥me下发本人解析值（fin别名→A101-1）', me6.j.reqToLoc && me6.j.reqToLoc.on === 1 && me6.j.reqToLoc.loc === 'A101-1', JSON.stringify(me6.j.reqToLoc));
    chkT('⑥me下发prod别名者=默认位', me6f.j.reqToLoc && me6f.j.reqToLoc.loc === 'A109-1', JSON.stringify(me6f.j.reqToLoc));
    chkT('⑥me下发未映射者=默认位（admin）', me6a.j.reqToLoc && me6a.j.reqToLoc.loc === 'A109-1', JSON.stringify(me6a.j.reqToLoc));
    const lg6 = await login('u_mt');
    chkT('⑥login下发同口径', lg6.reqToLoc && lg6.reqToLoc.loc === 'A101-1', JSON.stringify(lg6.reqToLoc));
    // ⑦ 开关关=零自动（回退人工扫码）
    await saveP({ reqToLocOn: 0 });
    const r7 = await mkReq(tkM);
    chkT('★⑦开关关不写toLoc/autoLoc', r7.j.ok === true && !r7.j.req.toLoc && !r7.j.req.autoLoc && r7.j.req.toLocAuto !== 1, JSON.stringify({ t: r7.j.req.toLoc, a: r7.j.req.autoLoc }).slice(0, 120));
    const me7 = await api('/api/me', { t: tkM });
    chkT('⑦me下发on=0（App不显自动提示）', me7.j.reqToLoc && me7.j.reqToLoc.on === 0, JSON.stringify(me7.j.reqToLoc));
    // ⑧ MES 查无此码：不拦单，留建议码（映射值优先）
    await saveP({ reqToLocOn: 1, reqToLocByUser: 'u_mt=A999-9' });
    const r8 = await mkReq(tkM);
    chkT('★⑧MES无此码不拦单+autoLoc建议', r8.j.ok === true && r8.j.req.autoLoc === 'A999-9' && !r8.j.req.toLoc, JSON.stringify({ ok: r8.j.ok, a: r8.j.req.autoLoc, t: r8.j.req.toLoc }).slice(0, 140));
    // ⑨ 旧端（240构建）多传 cat 字段：忽略不报错，仍按领料人解析
    const r9 = await mkReq(tkM, { cat: 'fin' });
    chkT('★⑨旧端cat被忽略（仍按人=A999-9建议码）', r9.j.ok === true && r9.j.req.autoLoc === 'A999-9' && r9.j.req.cat === undefined, JSON.stringify({ ok: r9.j.ok, a: r9.j.req.autoLoc, c: r9.j.req.cat }).slice(0, 140));
    // ⑩ 默认位清空=未配置的人不自动（映射者不受累）
    await saveP({ reqToLocProd: '', reqToLocByUser: 'u_fn=A105-1' });
    const r10 = await mkReq(tkM), r10f = await mkReq(tkF);
    chkT('★⑩默认位清空→未配置者零自动', r10.j.ok === true && !r10.j.req.toLoc && !r10.j.req.autoLoc, JSON.stringify({ t: r10.j.req.toLoc, a: r10.j.req.autoLoc }).slice(0, 120));
    chkT('⑩映射者不受默认清空影响', (r10f.j.req.toLoc || {}).LOC_CODE === 'A105-1', JSON.stringify(r10f.j.req.toLoc || r10f.j).slice(0, 140));
    const me10 = await api('/api/me', { t: tkM });
    chkT('⑩me下发loc空（App不显提示）', me10.j.reqToLoc && me10.j.reqToLoc.on === 1 && me10.j.reqToLoc.loc === '', JSON.stringify(me10.j.reqToLoc));
    // ⑪ fin 组位清空=fin 别名者不自动（默认位恢复后 prod 别名/未配置者照常）
    await saveP({ reqToLocProd: 'A109-1', reqToLocFin: '', reqToLocByUser: 'u_mt=fin;u_fn=prod' });
    const r11 = await mkReq(tkM), r11f = await mkReq(tkF);
    chkT('★⑪fin组位清空→fin别名者零自动', r11.j.ok === true && !r11.j.req.toLoc && !r11.j.req.autoLoc, JSON.stringify({ t: r11.j.req.toLoc, a: r11.j.req.autoLoc }).slice(0, 120));
    chkT('⑪prod别名者不受fin清空影响', (r11f.j.req.toLoc || {}).LOC_CODE === 'a109-1', JSON.stringify(r11f.j.req.toLoc || r11f.j).slice(0, 140));
    console.log(`\n===== v324b 领料转入货位按领料人自动分配：${total - fail}/${total} PASS =====`);
    process.exitCode = fail ? 1 : 0;
  } catch (e) { console.log('FAIL! 异常', e && e.stack || e); process.exitCode = 1; } finally { srv.kill(); mock.close(); await sleep(300); fs.rmSync(TDIR, { recursive: true, force: true }); }
})();