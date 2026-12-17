// ===================== ㉜v322e 参数配置重设计 P5：闭环测试 =====================
// 覆盖 P2~P4 全部新行为：分权（safe/core 两操作键+用户例外）、控件语义化字段下发、
// 十个新参数默认值=原硬编码、恢复默认（按键/按组）、导入导出往返（密钥不流转）、
// 变更历史（四动作过滤/倒序/脱敏）、pushKey 面板脱敏与功能性真值下发、
// reqHours/pushUrl 保存时格式校验、整批原子校验（混非法零写入）、存储结构键可见性。
// 夹具：test_conc_kit_v172 startInstance（生产库隔离副本，rcsConfig/wmasConfig=null、
//   agvQueue=[] 断外联；SELFTEST_NO_LIVE=1 保险丝）。全部断言用相对口径，不依赖生产库具体值。
// 零外联保证：pushUrl 只存合法回环地址且 pushOn 保持关闭态（pushCfgOf 关时 key 恒空），
//   密钥真值核验走夹具副本 db.json（pushKey 保存即落盘）。
'use strict';
const fs = require('fs');
const path = require('path');
const kit = require('./test_conc_kit_v172');

const PORT = Number(process.env.PARAMS_V322_PORT || 8499);
const PW = 'Pv322#Pass1';
const SECRET = 'PV322-SECRET-9f3k2';
const USERS = [
  { username: 'pv322_adm', role: 'admin', password: PW, name: 'v322管理员' },
  { username: 'pv322_safe', role: 'warehouse', password: PW, name: 'v322日常档' },
  { username: 'pv322_core', role: 'warehouse', password: PW, name: 'v322核心档' },
  { username: 'pv322_none', role: 'material', password: PW, name: 'v322无权限' },
];
const SAFE_GRPS = ['界面刷新', '通知治理', '数据保留', '告警阈值'];
const GROUPS = ['调度节奏', '调度策略', '领料闸门', '领料转入货位', '告警阈值', '通知治理', '界面刷新', '数据保留', '性能治理', '看门狗', '存储引擎', '消息推送', '统计口径', '存储配置']; // v324 新增「领料转入货位」组；v330 新增「性能治理」组（数据保留之后，与 server PARAM_GROUPS 同源同步）
const STORAGE_KEYS = ['rackCount', 'rackCols', 'rackTiers', 'gndZones', 'gndRows', 'gndCols', 'recvRows', 'recvCols'];
const NEW_KEYS = { freezeCapH: 24, freezeCoolMin: 60, estopEscMin: 10, estopEscMaxMin: 30, alertDedupDays: 7, agvSpeedMs: 0.8, stnBufferSec: 60, stnFallbackSec: 90, stnClearSec: 120, mesTimeoutSec: 15 };
const P_ACTS = ['参数配置', '参数重置', '参数导入', '参数导出'];
const NO_PERM_MSG = '当前角色未开通「参数配置」权限，请联系管理员';

let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? '✅' : '❌'} ${n}${i !== undefined ? '  [' + i + ']' : ''}`); };

(async () => {
  console.log('=== ㉜v322e 参数配置 P5 闭环测试（端口 ' + PORT + '，隔离副本，生产库零写入）===');
  let h = null;
  try {
    h = await kit.startInstance({
      port: PORT, tag: 'pv322', users: USERS,
      mutate: (d) => {
        d.params = d.params || {};
        delete d.params.pushKey; delete d.params.pushUrl; delete d.params.pushOn; /* 密钥/推送归零：确定性起点，且全程不触发外联 */
        d.params.uiRefreshSec = 45; d.params.pollSec = 25; /* 预置两个自定义键（一 safe 一 core），供导出/复位/乐观锁断言 */
        for (const su of USERS) {
          const u = (d.users || []).find((x) => x.username === su.username);
          if (!u) continue;
          if (su.username === 'pv322_safe') u.allow = { params_edit_safe: true };
          if (su.username === 'pv322_core') u.allow = { params_edit_core: true };
        }
      },
    });
    const GET = (p2, tok) => h.req('GET', p2, tok);
    const POST = (p2, tok, body) => h.req('POST', p2, tok, body);
    /* 启动自愈闸（BOOT_STEPS 未跑完登录一律 503 selfheal）：轮询 health.boot.ready 再登录 */
    let bootOk = false;
    for (let i = 0; i < 120 && !bootOk; i++) {
      const hb = await GET('/api/health');
      if (hb.status === 200 && hb.json && hb.json.boot && hb.json.boot.ready === true) bootOk = true;
      else await kit.sleep(500);
    }
    C('A0 启动自愈在 60 秒内就绪', bootOk);
    const tAdm = await h.login('pv322_adm', PW);
    const tSafe = await h.login('pv322_safe', PW);
    const tCore = await h.login('pv322_core', PW);
    const tNone = await h.login('pv322_none', PW);
    const itemsOf = async (tok) => { const r = await GET('/api/admin/params', tok); return (r.json && r.json.items) || []; };
    const find = (items, k) => items.find((x) => x.k === k);
    const revOf = async () => { const r = await GET('/api/admin/params', tAdm); return (r.json && r.json.cfgRev) || 0; };
    const dbParams = () => { try { return JSON.parse(fs.readFileSync(path.join(h.tdir, 'db.json'), 'utf8')).params || {}; } catch (_) { return {}; } };
    /* save() 为 120ms 防抖落盘：读副本核验前先等落盘窗，再按条件重试（防抖窗内读到旧快照≠未写入） */
    const dbWait = async (pred) => { await kit.sleep(350); for (let i = 0; i < 12; i++) { if (pred(dbParams())) return true; await kit.sleep(250); } return pred(dbParams()); };

    // ---------- A 分权与 GET 过滤 ----------
    const gAdm = await GET('/api/admin/params', tAdm);
    C('A1 admin GET 200 且 groups=' + GROUPS.length + ' 组单一来源', gAdm.status === 200 && gAdm.json && gAdm.json.ok && JSON.stringify(gAdm.json.groups) === JSON.stringify(GROUPS));
    const iAdm = gAdm.json.items || [];
    C('A2 admin 可见存储结构 8 键且 storage=1/risk=core', STORAGE_KEYS.every((k) => { const x = find(iAdm, k); return x && x.storage === 1 && x.risk === 'core'; }));
    const pk0 = find(iAdm, 'pushKey');
    C('A3 pushKey 面板脱敏：val 恒空+secret=1+keySet=false（起点未设置）', !!pk0 && pk0.val === '' && pk0.secret === 1 && pk0.keySet === false);
    const iSafe = await itemsOf(tSafe);
    C('A4 日常档 GET 只含 safe 四组', iSafe.length > 0 && iSafe.every((x) => SAFE_GRPS.includes(x.grp)));
    C('A5 日常档不见核心键/存储键/密钥', !find(iSafe, 'pollSec') && !find(iSafe, 'rackCount') && !find(iSafe, 'pushKey') && !!find(iSafe, 'uiRefreshSec'));
    const iCore = await itemsOf(tCore);
    C('A6 核心档 GET 只含 core 组且含存储键', iCore.length > 0 && iCore.every((x) => !SAFE_GRPS.includes(x.grp)) && !!find(iCore, 'rackCount') && !find(iCore, 'uiRefreshSec'));
    const gNone = await GET('/api/admin/params', tNone);
    C('A7 无权限 GET 403 文案逐字', gNone.status === 403 && gNone.json && gNone.json.msg === NO_PERM_MSG);
    const routes = [['POST', '/api/admin/params', { values: {} }], ['POST', '/api/admin/params/reset', { keys: ['pollSec'] }], ['GET', '/api/admin/params/export', undefined], ['POST', '/api/admin/params/import', { values: {} }], ['GET', '/api/admin/params/history', undefined]];
    const noneRs = [];
    for (const [m, p2, b] of routes) noneRs.push(await h.req(m, p2, tNone, b));
    C('A8 其余五路由无权限同文案 403', noneRs.every((r) => r.status === 403 && r.json && r.json.msg === NO_PERM_MSG), noneRs.map((r) => r.status).join(','));

    // ---------- B 控件语义化字段（P2） ----------
    const poll = find(iAdm, 'pollSec');
    C('B1 数值键 type=num+risk=core+min/max/def 下发', !!poll && poll.type === 'num' && poll.risk === 'core' && poll.min === 1 && poll.max === 300 && poll.def === 20);
    const gm = find(iAdm, 'gateMode');
    C('B2 枚举键 type=enum+enum/enumLabels 下发', !!gm && gm.type === 'enum' && JSON.stringify(gm.enum) === '[0,1,2]' && !!gm.enumLabels && gm.enumLabels['1'] === '1·宽限后拦(推荐)');
    const sw = find(iAdm, 'receivingOn');
    C('B3 开关键 type=bool', !!sw && sw.type === 'bool' && sw.min === 0 && sw.max === 1);
    const rh = find(iAdm, 'reqHours');
    C('B4 文本键 type=text+str=1', !!rh && rh.type === 'text' && rh.str === 1);
    C('B5 预置自定义键 set=true 且 val=存储值', !!find(iAdm, 'uiRefreshSec') && find(iAdm, 'uiRefreshSec').set === true && find(iAdm, 'uiRefreshSec').val === 45);

    // ---------- C P3 十新键默认值=原硬编码 + 改值即时生效 ----------
    C('C1 十新键 def 全等于原硬编码', Object.entries(NEW_KEYS).every(([k, v]) => { const x = find(iAdm, k); return x && x.def === v; }), Object.entries(NEW_KEYS).filter(([k, v]) => { const x = find(iAdm, k); return !x || x.def !== v; }).map(([k]) => k).join(',') || 'ok');
    const revC0 = await revOf();
    const cSave = await POST('/api/admin/params', tAdm, { values: { estopEscMin: 12 } });
    C('C2 新键改值 200 即时生效+cfgRev+1', cSave.status === 200 && cSave.json.ok && cSave.json.cfgRev === revC0 + 1 && String(cSave.json.msg).includes('已保存并即时生效'));
    const iC2 = await itemsOf(tAdm);
    C('C3 改值回读 val=12/set=true', find(iC2, 'estopEscMin').val === 12 && find(iC2, 'estopEscMin').set === true);
    const cSafe = await POST('/api/admin/params', tSafe, { values: { alertDedupDays: 9 } });
    C('C4 日常档可改 safe 组新键（告警去重窗口）', cSafe.status === 200 && cSafe.json.ok);

    // ---------- D 保存格式校验与整批原子性 ----------
    const dBad1 = await POST('/api/admin/params', tAdm, { values: { reqHours: '7点到22点' } });
    C('D1 reqHours 非法 400 点名+格式提示', dBad1.status === 400 && String(dBad1.json.msg).startsWith('取值不合法：') && String(dBad1.json.msg).includes('HH:MM-HH:MM，可逗号分隔多段'));
    const dBad2 = await POST('/api/admin/params', tAdm, { values: { pushUrl: 'ftp://x' } });
    C('D2 pushUrl 非 http(s) 400', dBad2.status === 400 && String(dBad2.json.msg).includes('http(s)://地址'));
    const dBad3 = await POST('/api/admin/params', tAdm, { values: { reqHours: '25:00-26:00' } });
    C('D3 reqHours 越界时刻 400', dBad3.status === 400);
    const revD0 = await revOf();
    const dAtom = await POST('/api/admin/params', tAdm, { values: { pollSec: 33, reqHours: 'bad-seg' } });
    const iD = await itemsOf(tAdm);
    C('D4 混批一非法整批 400 零写入（合法键未动+cfgRev 未 bump）', dAtom.status === 400 && find(iD, 'pollSec').val === 25 && (await revOf()) === revD0);
    const dOk = await POST('/api/admin/params', tAdm, { values: { reqHours: '07:00-11:30,13:00-17:30' } });
    C('D5 合法多段 reqHours 200', dOk.status === 200 && dOk.json.ok);
    const dOk2 = await POST('/api/admin/params', tAdm, { values: { reqHours: '22:00-06:00' } });
    C('D6 跨天窗口合法 200', dOk2.status === 200 && dOk2.json.ok);
    const dOk3 = await POST('/api/admin/params', tAdm, { values: { reqHours: '' } });
    C('D7 留空=恢复默认语义 200（存空串）', dOk3.status === 200 && dOk3.json.ok && (await dbWait((p) => p.reqHours === '')));
    const dUnk = await POST('/api/admin/params', tAdm, { values: { noSuchKey322: 1 } });
    C('D8 未知键 400 点名', dUnk.status === 400 && String(dUnk.json.msg).includes('noSuchKey322'));
    const dRange = await POST('/api/admin/params', tAdm, { values: { pollSec: 9999 } });
    C('D9 数值越界 400 带范围提示', dRange.status === 400 && String(dRange.json.msg).includes('应 1~300'));

    // ---------- E 越权 403（POST/reset/import 同口径点名） ----------
    const e1 = await POST('/api/admin/params', tSafe, { values: { pollSec: 15 } });
    C('E1 日常档改核心键 403 点名+权限提示', e1.status === 403 && String(e1.json.msg).startsWith('无权修改核心参数：') && String(e1.json.msg).includes('RCS轮询间隔') && String(e1.json.msg).includes('（需「参数配置·核心」权限）'));
    const e2 = await POST('/api/admin/params', tCore, { values: { uiRefreshSec: 20 } });
    C('E2 核心档改日常键 403（对称分权）', e2.status === 403 && String(e2.json.msg).startsWith('无权修改核心参数：'));
    const e3 = await POST('/api/admin/params/reset', tSafe, { keys: ['rackCount'] });
    C('E3 日常档复位存储键 403', e3.status === 403 && String(e3.json.msg).includes('高架货架数'));
    const e4 = await POST('/api/admin/params/import', tSafe, { values: { pollSec: 15 } });
    C('E4 日常档导入核心键 403', e4.status === 403 && String(e4.json.msg).includes('RCS轮询间隔'));

    // ---------- F pushKey 脱敏全链路 ----------
    const fSet = await POST('/api/admin/params', tAdm, { values: { pushKey: SECRET } });
    C('F1 设密钥 200 且响应文案只落「已设置」态', fSet.status === 200 && String(fSet.json.msg).includes('推送中心密钥=已设置') && !String(fSet.json.msg).includes(SECRET));
    const iF = await itemsOf(tAdm);
    const pkF = find(iF, 'pushKey');
    C('F2 设后 GET 仍 val 空+keySet=true', !!pkF && pkF.val === '' && pkF.keySet === true);
    C('F3 密钥真值落盘（功能性存储不丢）', await dbWait((p) => p.pushKey === SECRET));
    const fHist = await GET('/api/admin/params/history?limit=1000', tAdm);
    const fDet = JSON.stringify((fHist.json && fHist.json.list) || []);
    C('F4 历史 det 无密钥明文+含已设置态', fHist.status === 200 && !fDet.includes(SECRET) && fDet.includes('推送中心密钥=未设置→已设置'));
    const fKeep = await POST('/api/admin/params', tAdm, { values: { uiRefreshSec: 46 } });
    C('F5 保存不含 pushKey=密钥保持不变', fKeep.status === 200 && (await dbWait((p) => p.pushKey === SECRET)));
    const fMe = await GET('/api/me', tAdm);
    C('F6 /api/me pushCfg 结构在（关态 key 空=功能性口径）', fMe.status === 200 && fMe.json.pushCfg && fMe.json.pushCfg.on === false && fMe.json.pushCfg.key === '');

    // ---------- G 恢复默认（按键/按组/边界） ----------
    const gSet = await POST('/api/admin/params', tAdm, { values: { gateGraceMin: 45 } });
    C('G1 预置 gateGraceMin=45 成功', gSet.status === 200);
    const revG0 = await revOf();
    const gRst = await POST('/api/admin/params/reset', tAdm, { keys: ['gateGraceMin'] });
    const iG = await itemsOf(tAdm);
    C('G2 按键复位 200+回落默认 30+set=false+bump', gRst.status === 200 && String(gRst.json.msg).includes('已恢复默认：') && find(iG, 'gateGraceMin').val === 30 && find(iG, 'gateGraceMin').set === false && gRst.json.cfgRev === revG0 + 1);
    const gNoop = await POST('/api/admin/params/reset', tAdm, { keys: ['gateGraceMin'] });
    C('G3 未自定义键复位=无改动不 bump', gNoop.status === 200 && gNoop.json.msg === '无改动' && gNoop.json.cfgRev === revG0 + 1);
    const gBoth = await POST('/api/admin/params/reset', tAdm, { keys: ['pollSec'], grp: '界面刷新' });
    C('G4 keys+grp 同给 400 二选一', gBoth.status === 400 && gBoth.json.msg === 'keys 与 grp 二选一');
    const gNeither = await POST('/api/admin/params/reset', tAdm, {});
    C('G5 都不给 400 提示', gNeither.status === 400 && gNeither.json.msg === '需指定 keys（键名数组）或 grp（组名）');
    const gUnk = await POST('/api/admin/params/reset', tAdm, { keys: ['noSuchKey322'] });
    C('G6 复位未知键 400 点名', gUnk.status === 400 && String(gUnk.json.msg).includes('noSuchKey322'));
    await POST('/api/admin/params', tAdm, { values: { pdaAgvRefSec: 12 } }); /* 界面刷新组再置一个自定义键 */
    const gGrp = await POST('/api/admin/params/reset', tAdm, { grp: '界面刷新' });
    const iG2 = await itemsOf(tAdm);
    C('G7 按组复位：组内自定义键全回落默认', gGrp.status === 200 && find(iG2, 'uiRefreshSec').val === 30 && find(iG2, 'uiRefreshSec').set === false && find(iG2, 'pdaAgvRefSec').val === 8 && find(iG2, 'pdaAgvRefSec').set === false);
    const gGrpSafe = await POST('/api/admin/params/reset', tSafe, { grp: '通知治理' });
    C('G8 日常档按组复位 safe 组放行（无自定义=无改动亦 200）', gGrpSafe.status === 200);

    // ---------- H 导出/导入往返 ----------
    const hExp = await GET('/api/admin/params/export', tAdm);
    C('H1 admin 导出结构齐全+note 逐字', hExp.status === 200 && hExp.json.ok && !!hExp.json.exportedAt && typeof hExp.json.cfgRev === 'number' && JSON.stringify(hExp.json.groups) === JSON.stringify(GROUPS) && hExp.json.note === '密钥类参数不导出' && hExp.json.count === Object.keys(hExp.json.params).length);
    C('H2 导出不含 pushKey（密钥不离开服务器）', !('pushKey' in hExp.json.params));
    C('H3 导出含自定义键值（pollSec=25/estopEscMin=12）', hExp.json.params.pollSec === 25 && hExp.json.params.estopEscMin === 12);
    const hExpSafe = await GET('/api/admin/params/export', tSafe);
    const hSafeKeys = Object.keys(hExpSafe.json.params || {});
    C('H4 日常档导出只含 safe 组已存储键', hExpSafe.status === 200 && hSafeKeys.every((k) => SAFE_GRPS.includes((find(iAdm, k) || {}).grp)) && !('pollSec' in hExpSafe.json.params));
    const hImpBad = await POST('/api/admin/params/import', tAdm, { values: { pollSec: 9999, uiRefreshSec: 40 } });
    const iH = await itemsOf(tAdm);
    C('H5 导入混非法整批 400 零写入', hImpBad.status === 400 && find(iH, 'uiRefreshSec').val === 30 && find(iH, 'pollSec').val === 25);
    const hImpNone = await POST('/api/admin/params/import', tAdm, {});
    C('H6 导入缺 values/params 400 逐字', hImpNone.status === 400 && hImpNone.json.msg === '需 values 或 params 对象');
    const hRound = await POST('/api/admin/params/import', tAdm, { params: hExp.json.params }); /* 导出件原样 {params} 形态 */
    C('H7 导出件往返导入 200（params 形态）', hRound.status === 200 && hRound.json.ok);
    await POST('/api/admin/params', tAdm, { values: { pollSec: 26 } });
    const hBack = await POST('/api/admin/params/import', tAdm, { values: { pollSec: 25 } });
    const iH2 = await itemsOf(tAdm);
    C('H8 values 形态导入覆盖生效', hBack.status === 200 && String(hBack.json.msg).includes('已导入并即时生效：') && find(iH2, 'pollSec').val === 25);
    const hImpKey = await POST('/api/admin/params/import', tAdm, { values: { pushKey: 'SHOULD-NOT-IMPORT', uiRefreshSec: 47 } });
    C('H9 导入跳过 pushKey（合法键照落，密钥不变）', hImpKey.status === 200 && (await dbWait((p) => p.pushKey === SECRET)) && find(await itemsOf(tAdm), 'uiRefreshSec').val === 47);
    const hImpUnk = await POST('/api/admin/params/import', tAdm, { values: { noSuchKey322: 1 } });
    C('H10 导入未知键 400 点名', hImpUnk.status === 400 && String(hImpUnk.json.msg).includes('noSuchKey322'));

    // ---------- I 变更历史 ----------
    const iHist = await GET('/api/admin/params/history?limit=1000', tAdm);
    const hl = (iHist.json && iHist.json.list) || [];
    C('I1 历史只含四类参数动作', iHist.status === 200 && iHist.json.ok && hl.length > 0 && hl.every((x) => P_ACTS.includes(x.act)));
    C('I2 历史倒序（t 降序）', hl.every((x, idx) => idx === 0 || (hl[idx - 1].t || 0) >= (x.t || 0)));
    C('I3 四类动作全留痕（配置/重置/导入/导出）', P_ACTS.every((a) => hl.some((x) => x.act === a)));
    C('I4 记录带操作人/设备字段', hl.every((x) => typeof x.by === 'string' && x.by.length > 0));
    const iLim = await GET('/api/admin/params/history?limit=1', tAdm);
    C('I5 limit=1 截断生效', iLim.status === 200 && iLim.json.list.length <= 1 && iLim.json.total >= hl.length);
    const iBy = await GET('/api/admin/params/history?by=' + encodeURIComponent('v322日常档'), tAdm);
    C('I6 by 过滤只回该操作人', iBy.status === 200 && (iBy.json.list || []).every((x) => x.by === 'v322日常档'));
    const iHistSafe = await GET('/api/admin/params/history', tSafe);
    C('I7 日常档可查历史（有 safe 权限即放行）', iHistSafe.status === 200 && iHistSafe.json.ok);
    C('I8 历史全文无密钥明文（含 SHOULD-NOT-IMPORT）', !JSON.stringify(hl).includes(SECRET) && !JSON.stringify(hl).includes('SHOULD-NOT-IMPORT'));

    // ---------- J 乐观锁（保存/复位/导入三路由同口径） ----------
    const staleRev = 0; /* 起点 cfgRev 必 >0（已多次 bump），0 必冲突 */
    const j1 = await POST('/api/admin/params', tAdm, { values: { pollSec: 21 }, baseRev: staleRev });
    C('J1 保存错 baseRev 409 conflict+文案', j1.status === 409 && j1.json.code === 'conflict' && String(j1.json.msg).includes('配置已被他人变更') && typeof j1.json.cfgRev === 'number');
    const j2 = await POST('/api/admin/params/reset', tAdm, { keys: ['pollSec'], baseRev: staleRev });
    C('J2 复位错 baseRev 409', j2.status === 409 && j2.json.code === 'conflict');
    const j3 = await POST('/api/admin/params/import', tAdm, { values: { pollSec: 22 }, baseRev: staleRev });
    C('J3 导入错 baseRev 409', j3.status === 409 && j3.json.code === 'conflict');
    const iJ = await itemsOf(tAdm);
    C('J4 三发 409 零写入（pollSec 仍 25）', find(iJ, 'pollSec').val === 25);
    const curRev = await revOf();
    const j5 = await POST('/api/admin/params', tAdm, { values: { pollSec: 27 }, baseRev: curRev });
    C('J5 正确 baseRev 放行 200', j5.status === 200 && j5.json.ok && j5.json.cfgRev === curRev + 1);
    const j6 = await POST('/api/admin/params', tAdm, { values: { pollSec: 28 } });
    C('J6 不带 baseRev 兼容旧端放行', j6.status === 200 && j6.json.ok);

    // ---------- K 存储结构键权限闭环 ----------
    const k1 = await POST('/api/admin/params', tCore, { values: { rackCount: 9 } });
    const iK = await itemsOf(tAdm);
    C('K1 核心档可改存储键（9 生效）', k1.status === 200 && find(iK, 'rackCount').val === 9);
    const k2 = await POST('/api/admin/params', tSafe, { values: { rackCount: 10 } });
    C('K2 日常档改存储键 403 点名', k2.status === 403 && String(k2.json.msg).includes('高架货架数'));
    const k3 = await POST('/api/admin/params/reset', tCore, { keys: ['rackCount'] });
    C('K3 核心档复位存储键回落默认 8', k3.status === 200 && find(await itemsOf(tAdm), 'rackCount').val === 8);

    // ---------- L 前端锚（console.html 字符串断言） ----------
    const html = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
    const anchors = ['async function prmResetKey(', 'async function prmResetGrp(', 'async function prmExport(', 'async function prmImport(', 'async function prmHist(', 'prmHistBox', 'prmImpFile', '↺ 本组恢复默认', '存储结构键', '已设置·留空保存=保持不变', '/api/admin/params/reset', '/api/admin/params/export', '/api/admin/params/import', '/api/admin/params/history'];
    C('L1 前端新函数/控件/文案锚全在', anchors.every((a) => html.includes(a)), anchors.filter((a) => !html.includes(a)).join(',') || 'ok');
    C('L2 密钥行渲染为 password 框（secret 分支）', html.includes('x.secret') && html.includes('type="password"'));
    C('L3 prmDef 跳过密钥行（清空密钥走该行↺）', html.includes('if(x.secret)return'));

    // ---------- M 密钥清空闭环（收尾） ----------
    const mClr = await POST('/api/admin/params/reset', tAdm, { keys: ['pushKey'] });
    C('M1 复位 pushKey 200 且 det 脱敏（已设置→默认(未设置)）', mClr.status === 200 && (await dbWait((p) => p.pushKey === undefined)));
    const mHist = await GET('/api/admin/params/history?limit=5', tAdm);
    C('M2 复位留痕无明文+回落态文案', mHist.status === 200 && JSON.stringify(mHist.json.list).includes('已设置→默认(未设置)') && !JSON.stringify(mHist.json.list).includes(SECRET));
    const iM = await itemsOf(tAdm);
    C('M3 清空后 keySet=false', find(iM, 'pushKey').keySet === false);
  } catch (e) {
    C('异常', false, String(e && e.message).split('\n')[0]);
  } finally {
    if (h) { try { await h.stop(); } catch (_) {} }
    console.log('\n结果: ' + (total - fail) + ' 通过 / ' + fail + ' 失败  （隔离副本，生产库零写入，零外联）');
    process.exit(fail ? 1 : 0);
  }
})();