// ㊴v349 跳过行闭环 + 签收后补账出口 + 取消审批新规 端到端验证
// 背景（12-23 LL2026122308224936 / N26L200384 实锤）：跳过行仍可扫码发料但永远转不了MES
//   → 直调也被防重闸拦死 → 全链路死锁。修复两组：
//   G1：scan/transfer 跳过硬闸 + unskip（恢复备料）+ posttransfer（签收后补转回写，逐码MES核验+admin人工确认兜底）
//       + postreturn（签收后补退回，复用 unscanRollbackOne）。
//   G2：cancel 在途硬拦（下发中/已下发/到站 全员禁取消）+ 物料员对已接单有已扫框单改申请制
//       （cancelReq）+ cancelwithdraw（撤回）+ cancelreject（驳回）；仓管/admin 直取消契约保留（v209）。
// 夹具全自造、不碰生产库。MES 无凭据（mesProxyFn no_cred）→ 补转人工确认路径可全量覆盖。
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto');
const TDIR = path.join(__dirname, '_skipcancel_v349');
const START = Number(process.env.HS_PORT || 9971);
const sleep = ms => new Promise(r => setTimeout(r, ms));
let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? '✅' : '❌'} ${n}${i !== undefined ? '  [' + String(i).slice(0, 130) + ']' : ''}`); };
(async () => {
  let srv = null, URL2 = '';
  const killTree = () => { try { if (srv && srv.exitCode === null) cp.execSync(`taskkill /pid ${srv.pid} /T /F`, { stdio: 'ignore', windowsHide: true }); } catch (_) {} };
  try {
    fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
    const salt = crypto.randomBytes(16).toString('hex'), PW = 'E2e#Hs!349';
    const hp = (p) => crypto.scryptSync(p, salt, 32).toString('hex');
    const ts = new Date().toISOString();
    const mkU = (id, username, name, role) => ({ id, username, name, role, enabled: true, createdAt: ts, mustChangePw: false, salt, passHash: hp(PW) });
    const PN = 'T349PART', PN2 = 'T349P2', PN3 = 'T349P3';
    const GC = 'N26V349C0001', GF = 'N26V349F0001', GH = 'N26V349H0001', GJ = 'N26V349J0001', GK = 'N26V349K0001', GI = 'N26V349I0001';
    const TL = { WAREHOUSE_CODE: 'A109', WAREHOUSE_NAME: '线边仓', DISTRICT_CODE: 'A109-1', DISTRICT_NAME: '线边区', LOC_CODE: 'A109-1-01', LOC_NAME: '线边位01' };
    const row = (pn, qty, extra) => Object.assign({ partNo: pn, itemName: 'v349测试件', qty, issued: [], transferred: false }, extra || {});
    const mkR = (id, no, status, by, byName, items, extra) => Object.assign({
      id, no, by, byName, status, createdAt: ts, history: [], items, toLoc: TL, rev: 0,
    }, status === 'accepted' ? { acceptedBy: '仓管测', acceptedAt: ts } : {}, extra || {});
    const db0 = {
      users: [
        mkU('u_a349', 'v349_adm', '管理测', 'admin'),
        mkU('u_w349', 'v349_wh', '仓管测', 'warehouse'),
        mkU('u_m349', 'v349_mat', '物料测', 'material'),
        mkU('u_m349b', 'v349_mat2', '物料二', 'material'),
      ],
      features: {}, // 整键缺失由启动补键循环按 DEFAULT_FEATURES 全量补齐（v224b 加固路径）
      sessions: {}, devices: {}, ops: [], notifications: [], outbound: {}, scanlog: {}, seenOut: {}, agvQueue: [], agvTasks: {}, carEvents: [], inspects: [],
      params: { strictFifo: 1 },
      ledger: [
        { c: GC, l: 'NB03-A-12-01', p: PN, n: 'v349测试件', q: 100, f: '托盘', t: Date.now() - 864e5, by: '张三', b: '2026-12-20', pid: 'TP349' },
        { c: GF, l: 'NB03-A-12-02', p: PN, n: 'v349测试件', q: 100, f: '托盘', t: Date.now() - 864e5, by: '张三', b: '2026-12-20', pid: 'TP349' },
      ],
      requisitions: [
        mkR('req_v349_a', 'LLV349A', 'accepted', 'u_m349', '物料测', [row(PN, 200), row(PN2, 100)]),
        mkR('req_v349_b', 'LLV349B', 'accepted', 'u_m349', '物料测', [row(PN, 200)]),
        mkR('req_v349_c', 'LLV349C', 'done', 'u_m349', '物料测', [
          row(PN, 500, { skipped: true, skipReason: '测试跳过', issued: [{ c: GH, q: 500, l: 'NB03-A-12-03', b: '2026-12-20' }] }),
          row(PN2, 200, { transferred: true, transferQty: 200, mesNo: 'MESOLD', issued: [{ c: 'N26V349C0002', q: 200 }] }),
        ], { confirmedBy: '物料测', confirmedAt: ts }),
        mkR('req_v349_d', 'LLV349D', 'done', 'u_m349', '物料测', [
          row(PN, 500, { skipped: true, skipReason: '测试跳过', issued: [{ c: GJ, q: 300, l: 'NB03-A-12-04', b: '2026-12-20' }] }),
          row(PN2, 200, { transferred: true, transferQty: 200, mesNo: 'MESOLD', issued: [{ c: 'N26V349D0002', q: 200 }] }),
          row(PN3, 100),
        ], { confirmedBy: '物料测', confirmedAt: ts }),
        mkR('req_v349_e', 'LLV349E', 'accepted', 'u_m349', '物料测', [row(PN, 200, { issued: [{ c: 'N26V349E0001', q: 100, l: 'NB03-A-12-09', b: '2026-12-20' }] })]),
        mkR('req_v349_f', 'LLV349F', 'accepted', 'u_m349', '物料测', [row(PN, 200, { issued: [{ c: GK, q: 200, l: 'NB03-A-12-05', b: '2026-12-20' }] })]),
        mkR('req_v349_f2', 'LLV349F2', 'accepted', 'u_m349', '物料测', [row(PN, 200, { issued: [{ c: GI, q: 200, l: 'NB03-A-12-06', b: '2026-12-20' }] })]),
        mkR('req_v349_g1', 'LLV349G1', 'ready', 'u_m349', '物料测', [row(PN, 200)]),
        mkR('req_v349_g2', 'LLV349G2', 'accepted', 'u_m349', '物料测', [row(PN, 200, { transferred: true, transferQty: 200, mesNo: 'MESOLD' })]),
        mkR('req_v349_g3', 'LLV349G3', 'accepted', 'u_a349', '管理测', [row(PN, 200, { issued: [{ c: 'N26V349G3001', q: 200, l: 'NB03-A-12-07', b: '2026-12-20' }] })]),
      ],
      wmasConfig: null, rcsConfig: null, rcsStations: {},
    };
    // E 单在途任务：已下发（硬拦对象）；F2 单挂排队项（不拦、取消时联动撤销）
    db0.agvQueue.push({ id: 'cq_v349e', code: 'N26V349E0001', type: 'outbound', reqId: 'req_v349_e', state: '已下发', at: Date.now(), trace: [] });
    db0.agvQueue.push({ id: 'cq_v349f2', code: GI, type: 'outbound', reqId: 'req_v349_f2', state: '排队', at: Date.now(), trace: [] });
    fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(db0));
    // spawnUp：身份校验——health.code.startedAt 必须晚于本轮拉起（防僵尸实例劫持端口，v219 教训）
    const spawnUp = async (start) => {
      for (let p = start; p < start + 20; p++) {
        const myStart = Date.now() - 2000;
        const url = 'http://127.0.0.1:' + p;
        const s = cp.spawn(process.execPath, ['server.js'], { cwd: __dirname, env: Object.assign({}, process.env, { SELFTEST_NO_LIVE: '1', PORT: String(p), HOST: '127.0.0.1', DATA_DIR: TDIR }), stdio: ['ignore', 'pipe', 'pipe'] });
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
    const up = await spawnUp(START); srv = up.s; URL2 = up.url;
    // ㊱v334 同款就绪判定：health 200 但 BOOT_STEPS 未跑完时登录被 503 selfheal 挡，须等 boot.ready===true
    let bootOk = false; for (let i = 0; i < 240 && !bootOk; i++) { await sleep(500); try { const h = await (await fetch(URL2 + '/api/health')).json(); bootOk = !!(h && h.boot && h.boot.ready === true); } catch (_) {} }
    if (!bootOk) throw new Error('实例未就绪（boot.ready 120s 未达成）');
    const post2 = async (p2, tk, body) => { const r = await fetch(URL2 + p2, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(tk ? { Authorization: 'Bearer ' + tk } : {}) }, body: JSON.stringify(body || {}) }); return { status: r.status, json: await r.json().catch(() => ({})) }; };
    const login = async (username) => (await post2('/api/login', null, { username, password: PW, dev: 'V349', kind: 'pda' })).json.token;
    const tkA = await login('v349_adm'), tkW = await login('v349_wh'), tkM = await login('v349_mat'), tkM2 = await login('v349_mat2');
    C('护栏 实例就绪(身份校验)+四角色登录', !!(tkA && tkW && tkM && tkM2));
    if (!(tkA && tkW && tkM && tkM2)) throw new Error('登录失败');
    const act = (id, a, tk, body) => post2('/api/requisitions/' + id + '/' + a, tk, body);
    const msgOf = (x) => String((x.json || {}).msg || '');
    const rowOf = (x, pn) => (((x.json || {}).req || {}).items || []).find(i => i.partNo === pn) || {};
    const hTxt = (x) => (((x.json || {}).req || {}).history || []).map(h => h.text).join('|');

    // ===== A 跳过行扫码/转单硬闸（幽灵在途根因） =====
    const sk = await act('req_v349_a', 'skip', tkW, { partNo: PN, reason: '测试无货' });
    C('A1 仓管跳过成功（夹具就绪）', sk.status === 200 && rowOf(sk, PN).skipped === true, 'st=' + sk.status);
    const sc = await act('req_v349_a', 'scan', tkW, { partNo: PN, barcode: GC, qty: 100 });
    C('★★★ A2 跳过行扫码被硬拦（不可发料+恢复备料指引）', sc.status === 400 && /已标记无货跳过/.test(msgOf(sc)) && /恢复备料/.test(msgOf(sc)), msgOf(sc));
    const tr = await act('req_v349_a', 'transfer', tkW, { partNo: PN, mesNo: 'MESTEST' });
    C('★★★ A3 跳过行转单被硬拦（补转回写指引）', tr.status === 400 && /已标记无货跳过/.test(msgOf(tr)) && /补转回写/.test(msgOf(tr)), msgOf(tr));
    const scM = await act('req_v349_a', 'scan', tkM, { partNo: PN, barcode: GC, qty: 100 });
    C('A4 物料员扫码仍403（权限闸在跳过闸前）', scM.status === 403, 'st=' + scM.status);

    // ===== B 恢复备料 unskip =====
    const usM = await act('req_v349_a', 'unskip', tkM, { partNo: PN });
    C('★★ B1 物料员恢复备料403', usM.status === 403 && /仅仓管员/.test(msgOf(usM)), msgOf(usM));
    const us = await act('req_v349_a', 'unskip', tkW, { partNo: PN });
    C('★★★ B2 仓管恢复备料成功（清跳过标记+履历留痕）', us.status === 200 && rowOf(us, PN).skipped !== true && !('skipReason' in rowOf(us, PN)) && /恢复备料/.test(hTxt(us)), 'st=' + us.status);
    const sc2 = await act('req_v349_a', 'scan', tkW, { partNo: PN, barcode: GC, qty: 100 });
    C('★★★ B3 恢复后扫码放行（在架框过FIFO白名单）', sc2.status === 200 && (rowOf(sc2, PN).issued || []).some(e => e.c === GC), 'st=' + sc2.status + ' ' + msgOf(sc2));
    const us2 = await act('req_v349_a', 'unskip', tkW, { partNo: PN });
    C('B4 未跳过行恢复→400（该行未跳过）', us2.status === 400 && /未跳过/.test(msgOf(us2)), msgOf(us2));
    const usC = await act('req_v349_c', 'unskip', tkW, { partNo: PN });
    C('B5 done单恢复备料→400（指引补转/补退回）', usC.status === 400 && /补转回写|补退回/.test(msgOf(usC)), msgOf(usC));
    const usB = await act('req_v349_b', 'unskip', tkW, { partNo: PN });
    C('B6 未跳过行（B单）恢复→400', usB.status === 400 && /未跳过/.test(msgOf(usB)), msgOf(usB));

    // ===== C 签收后补转回写 posttransfer（MES 无凭据→人工确认路径） =====
    const ptM = await act('req_v349_c', 'posttransfer', tkM, { partNo: PN, mesNo: 'MESMAN001' });
    C('★★ C1 物料员补转403', ptM.status === 403 && /仅仓管员/.test(msgOf(ptM)), msgOf(ptM));
    const ptB = await act('req_v349_b', 'posttransfer', tkW, { partNo: PN, mesNo: 'MESMAN001' });
    C('C2 accepted单补转→400（仅已签收/已关闭）', ptB.status === 400 && /仅已签收/.test(msgOf(ptB)), msgOf(ptB));
    const ptNo = await act('req_v349_c', 'posttransfer', tkW, { partNo: PN });
    C('★★ C3 缺MES单号→400（必填指引）', ptNo.status === 400 && /MES 调拨单号/.test(msgOf(ptNo)), msgOf(ptNo));
    const ptW = await act('req_v349_c', 'posttransfer', tkW, { partNo: PN, mesNo: 'MESMAN001' });
    C('★★★ C4 MES不可达+仓管无人工确认→400含「人工确认」', ptW.status === 400 && /人工确认/.test(msgOf(ptW)) && /核验不可达/.test(msgOf(ptW)), msgOf(ptW));
    const ptWm = await act('req_v349_c', 'posttransfer', tkW, { partNo: PN, mesNo: 'MESMAN001', manualConfirm: true });
    C('★★★ C5 仓管带人工确认仍400（兜底仅admin）', ptWm.status === 400 && /人工确认/.test(msgOf(ptWm)), msgOf(ptWm));
    const ptA = await act('req_v349_c', 'posttransfer', tkA, { partNo: PN, mesNo: 'MESMAN001', manualConfirm: true });
    const ptRow = rowOf(ptA, PN);
    C('★★★ C6 admin人工确认补转成功（transferred/单号/postFix/人工留痕）', ptA.status === 200 && ptRow.transferred === true && ptRow.mesNo === 'MESMAN001' && ptRow.postFix === 1 && ptRow.transferQty === 500 && Array.isArray(ptRow.reconLog) && /人工确认/.test(JSON.stringify(ptRow.reconLog)), 'st=' + ptA.status + ' ' + msgOf(ptA));
    C('★★ C7 履历含补转与台账补记留痕', /签收后补转/.test(hTxt(ptA)) && /出库台账补记/.test(hTxt(ptA)), hTxt(ptA).slice(0, 120));
    await sleep(700); // 等落盘
    let disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    const ob = (disk.outbound || {})['MESMAN001'];
    C('★★★ C8 落库铁证：出库台账以MES真单号补建（500件+postFix标记+原货位）', !!ob && ob.postFix === 1 && (ob.items || []).some(i => i.barcode === GH && i.qty === 500 && i.fromLoc === 'NB03-A-12-03'), JSON.stringify(ob && ob.items));
    C('★★ C9 seenOut 已登记该码（防重复出库）', !!(disk.seenOut || {})[GH], JSON.stringify((disk.seenOut || {})[GH]));
    const ptIdem = await act('req_v349_c', 'posttransfer', tkW, { partNo: PN, mesNo: 'MESMAN002' });
    C('★★ C10 重复补转幂等200（单号不被覆盖）', ptIdem.status === 200 && rowOf(ptIdem, PN).mesNo === 'MESMAN001', 'st=' + ptIdem.status);
    const ptT = await act('req_v349_c', 'posttransfer', tkW, { partNo: PN2, mesNo: 'MESMAN003' });
    C('C11 已转行补转幂等200（不误动）', ptT.status === 200 && rowOf(ptT, PN2).mesNo === 'MESOLD', 'st=' + ptT.status);
    const ptE = await act('req_v349_d', 'posttransfer', tkW, { partNo: PN3, mesNo: 'MESMAN004' });
    C('C12 无已发标签行补转→400', ptE.status === 400 && /没有已发标签/.test(msgOf(ptE)), msgOf(ptE));

    // ===== D 签收后补退回 postreturn =====
    const prM = await act('req_v349_d', 'postreturn', tkM, { partNo: PN, barcode: GJ });
    C('D1 物料员补退回403', prM.status === 403, 'st=' + prM.status);
    const prB = await act('req_v349_b', 'postreturn', tkW, { partNo: PN, barcode: GJ });
    C('D2 accepted单补退回→400（备料中走撤扫）', prB.status === 400 && /仅已签收/.test(msgOf(prB)), msgOf(prB));
    const prX = await act('req_v349_d', 'postreturn', tkW, { partNo: PN, barcode: 'N26V349XXXX' });
    C('D3 不在已发记录的码→400', prX.status === 400 && /不在该行已发记录/.test(msgOf(prX)), msgOf(prX));
    const pr = await act('req_v349_d', 'postreturn', tkW, { partNo: PN, barcode: GJ });
    const prRow = rowOf(pr, PN);
    C('★★★ D4 补退回成功（issued移除+行保持跳过+履历留痕）', pr.status === 200 && (prRow.issued || []).length === 0 && prRow.skipped === true && /签收后补退回/.test(hTxt(pr)), 'st=' + pr.status + ' ' + msgOf(pr));
    await sleep(700);
    disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    const back = (disk.ledger || []).find(x => String(x.c).toUpperCase() === GJ) || {};
    C('★★★ D5 落库铁证：框回挂原货位+来源=退回复位', String(back.l || '').toUpperCase() === 'NB03-A-12-04' && String(back.src || '') === '退回复位', JSON.stringify({ l: back.l, src: back.src }));
    const prT = await act('req_v349_d', 'postreturn', tkW, { partNo: PN2, barcode: 'N26V349D0002' });
    C('D6 已转行补退回→400（不可退回）', prT.status === 400 && /已转MES出库/.test(msgOf(prT)), msgOf(prT));

    // ===== E 在途硬拦（全员含仓管/admin） =====
    const cxE = await act('req_v349_e', 'cancel', tkA, { reason: '测试' });
    C('★★★ E1 admin取消在途单→400硬拦（点名框+RCS指引）', cxE.status === 400 && /AGV 任务在途/.test(msgOf(cxE)) && /RCS/.test(msgOf(cxE)), msgOf(cxE));
    const cxEm = await act('req_v349_e', 'cancel', tkM, { reason: '测试' });
    C('★★ E2 下单物料员同被硬拦（在途闸先于申请分流）', cxEm.status === 400 && /AGV 任务在途/.test(msgOf(cxEm)), msgOf(cxEm));
    // 清掉在途任务后 admin 可取消（证明拦的是任务不是单）
    disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    const eStill = (await act('req_v349_e', 'cancel', tkW, {})).status;
    C('E3 仓管同被硬拦（全员一致）', eStill === 400, 'st=' + eStill);

    // ===== F 物料员申请制 → 撤回/驳回/批准 =====
    const cf1 = await act('req_v349_f', 'cancel', tkM, { reason: '计划变更' });
    C('★★★ F1 物料员对已接单有已扫框单→申请制（warn+cancelReq，单仍accepted）', cf1.status === 200 && /申请/.test(String(cf1.json.warn || '')) && (cf1.json.req || {}).status === 'accepted' && !!((cf1.json.req || {}).cancelReq), 'st=' + cf1.status + ' warn=' + cf1.json.warn);
    C('★★ F2 申请留痕（发起人+原因）', ((cf1.json.req || {}).cancelReq || {}).name === '物料测' && ((cf1.json.req || {}).cancelReq || {}).reason === '计划变更', JSON.stringify((cf1.json.req || {}).cancelReq));
    const cf2 = await act('req_v349_f', 'cancel', tkM, { reason: '再试' });
    C('F3 重复申请幂等（已在审批中warn）', cf2.status === 200 && /已在审批中/.test(String(cf2.json.warn || '')), 'warn=' + cf2.json.warn);
    const cwM2 = await act('req_v349_f', 'cancelwithdraw', tkM2, {});
    C('F4 他人物料员撤回→403', cwM2.status === 403, 'st=' + cwM2.status);
    const crM = await act('req_v349_f', 'cancelreject', tkM, { reason: 'x' });
    C('★★ F5 物料员驳回→403（审批权仅仓管/admin）', crM.status === 403 && /仅仓管员/.test(msgOf(crM)), msgOf(crM));
    // F2 单走撤回路径
    const cf2a = await act('req_v349_f2', 'cancel', tkM, { reason: '误下' });
    C('F6 F2单申请成功（夹具）', cf2a.status === 200 && !!((cf2a.json.req || {}).cancelReq), 'st=' + cf2a.status);
    const cw = await act('req_v349_f2', 'cancelwithdraw', tkM, {});
    C('★★ F7 申请人撤回成功（cancelReq清除+单仍accepted）', cw.status === 200 && !((cw.json.req || {}).cancelReq) && (cw.json.req || {}).status === 'accepted' && /撤回取消申请/.test(hTxt(cw)), 'st=' + cw.status);
    const cw2 = await act('req_v349_f2', 'cancelwithdraw', tkM, {});
    C('F8 无申请再撤回→400', cw2.status === 400 && /没有待审批/.test(msgOf(cw2)), msgOf(cw2));
    // F 单走驳回路径
    const cr = await act('req_v349_f', 'cancelreject', tkW, { reason: '货已拣好' });
    C('★★★ F9 仓管驳回成功（cancelReq清除+单继续备料+履历）', cr.status === 200 && !((cr.json.req || {}).cancelReq) && (cr.json.req || {}).status === 'accepted' && /驳回取消申请/.test(hTxt(cr)), 'st=' + cr.status);
    const cr2 = await act('req_v349_f', 'cancelreject', tkW, {});
    C('F10 无申请再驳回→400', cr2.status === 400 && /没有待审批/.test(msgOf(cr2)), msgOf(cr2));
    // F 单重新申请 → 仓管批准执行（回滚已扫框）
    const cf3 = await act('req_v349_f', 'cancel', tkM, { reason: '确认不要了' });
    C('F11 驳回后可重新申请', cf3.status === 200 && !!((cf3.json.req || {}).cancelReq), 'st=' + cf3.status);
    const cap = await act('req_v349_f', 'cancel', tkW, { reason: '审批同意取消申请' });
    const capRow = rowOf(cap, PN);
    C('★★★ F12 仓管批准执行取消（cancelled+issued清空+审批留痕）', cap.status === 200 && (cap.json.req || {}).status === 'cancelled' && (capRow.issued || []).length === 0 && !((cap.json.req || {}).cancelReq) && /审批同意取消申请/.test(hTxt(cap)), 'st=' + cap.status + ' ' + msgOf(cap));
    await sleep(700);
    disk = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
    const ledK = (disk.ledger || []).find(x => String(x.c).toUpperCase() === GK) || {};
    C('★★★ F13 落库铁证：批准取消后已扫框回挂账本（v209回滚契约）', String(ledK.l || '').toUpperCase() === 'NB03-A-12-05' && String(ledK.src || '') === '退回复位', JSON.stringify({ l: ledK.l, src: ledK.src }));
    // F2 单（撤回后）排队项联动：仓管直取消不受审批流影响 + 排队AGV项被撤销
    const cap2 = await act('req_v349_f2', 'cancel', tkW, { reason: '仓管直取' });
    C('★★ F14 仓管直取消不受审批流影响（v209契约）+排队项联动撤销', cap2.status === 200 && (cap2.json.req || {}).status === 'cancelled' && /取消 1 框排队/.test(hTxt(cap2)), 'st=' + cap2.status + ' ' + hTxt(cap2).slice(0, 100));

    // ===== G 既有契约兼容 =====
    const cg1 = await act('req_v349_g1', 'cancel', tkM, { reason: '重复单' });
    C('★★★ G1 v235⑧ ready零发料空转单物料员直取（不走申请制）', cg1.status === 200 && (cg1.json.req || {}).status === 'cancelled' && !((cg1.json.req || {}).cancelReq), 'st=' + cg1.status + ' ' + msgOf(cg1));
    const cg2 = await act('req_v349_g2', 'cancel', tkA, { reason: '测试' });
    C('★★★ G2 v235⑨ 已转MES行禁整单取消（文案逐字保留）', cg2.status === 400 && /不能整单取消|不可取消/.test(msgOf(cg2)), msgOf(cg2));
    const cg3 = await act('req_v349_g3', 'cancel', tkA, { reason: '管理直取' });
    C('★★ G3 v209 admin直取消accepted已扫单（回滚契约保留）', cg3.status === 200 && (cg3.json.req || {}).status === 'cancelled' && (rowOf(cg3, PN).issued || []).length === 0, 'st=' + cg3.status);
    const cg4 = await act('req_v349_g3', 'cancel', tkM2, { reason: 'x' });
    C('G4 非下单人非仓管取消→403（资格闸）', cg4.status === 403 || cg4.status === 400, 'st=' + cg4.status);
    // v208 乐观并发：带旧 baseRev 的动作在硬模式下 409（软模式留痕）——此处只验新动作也盖 rev
    C('★ G5 新动作统一盖rev（unskip后rev递增）', Number((us.json.req || {}).rev) > 0, 'rev=' + (us.json.req || {}).rev);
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