// ===================== ㉜v326 派车节奏总闸（dispatchGapSec）闭环测试 =====================
// 用户诉求："通过调度器控制排队给AGV分配任务的时间，想快就快想慢就慢，参数设置里可设。"
// 实现：新参数 dispatchGapSec（调度节奏组，0~600秒，默认0=现状）。相邻两单真实下发的最小间隔；
//   只拦排队调度器与移库补发，人工一键叫车/接单即派不受限。
// 分层验证：
//   A 组（vm 抽真实 dispatchCoolLeft/dispatchCoolMark）：0=不限、冷却计时、到期放行、参数现读即时生效。
//   B 组（隔离实例真跑参数接口）：元数据自动出现、保存/越界400/分权403/复位/导入导出/历史留痕。
//   C 组（静态锚点）：排队循环与移库补发两处冷却闸、同轮停发、两处成功记账、人工入口不受限。
// 夹具：test_conc_kit_v172 startInstance（生产库隔离副本，断外联+SELFTEST_NO_LIVE 保险丝）。
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const kit = require('./test_conc_kit_v172');

const PORT = Number(process.env.DISPATCHGAP_V326_PORT || 8526);
const PW = 'Dg326#Pass1';
const USERS = [
  { username: 'dg326_adm', role: 'admin', password: PW, name: 'v326管理员' },
  { username: 'dg326_safe', role: 'warehouse', password: PW, name: 'v326日常档' },
  { username: 'dg326_core', role: 'warehouse', password: PW, name: 'v326核心档' },
];

let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? '✅' : '❌'} ${n}${i !== undefined ? '  [' + i + ']' : ''}`); };

const SRV = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8').replace(/\r\n/g, '\n');
function grab(name) { const s0 = SRV.indexOf('function ' + name + '('); if (s0 < 0) throw new Error('未找到 ' + name); let d = 0; const i = SRV.indexOf('{', s0); for (let j = i; j < SRV.length; j++) { if (SRV[j] === '{') d++; else if (SRV[j] === '}') { d--; if (!d) return SRV.slice(s0, j + 1); } } throw new Error(name + ' 未闭合'); }

(async () => {
  console.log('=== ㉜v326 派车节奏总闸测试（端口 ' + PORT + '，隔离副本，生产库零写入）===');

  // ---------- A 组：vm 真跑冷却助手 ----------
  let fakeNow = 1000000;
  const PP = { dispatchGapSec: 0 };
  const ctx = { P: () => PP, Date: { now: () => fakeNow }, Math, Number };
  vm.createContext(ctx);
  vm.runInContext('let _lastLiveDispatch = 0;\n' + grab('dispatchCoolLeft') + '\n' + grab('dispatchCoolMark'), ctx);
  const coolLeft = (t) => vm.runInContext('dispatchCoolLeft', ctx).call(ctx, t);
  const coolMark = () => vm.runInContext('dispatchCoolMark', ctx).call(ctx);

  C('A1 默认0=不限（从未发车也恒0）', coolLeft(fakeNow) === 0);
  coolMark();
  C('A2 参数0时刚发过车也不冷却（现状行为零变化）', coolLeft(fakeNow) === 0);
  PP.dispatchGapSec = 60;
  C('A3 间隔60秒：刚发车→剩余60秒', coolLeft(fakeNow) === 60000, coolLeft(fakeNow));
  C('A4 30秒后→剩余30秒', coolLeft(fakeNow + 30000) === 30000);
  C('A5 60秒整→到期放行', coolLeft(fakeNow + 60000) === 0);
  C('A6 超过60秒→不为负', coolLeft(fakeNow + 90000) === 0);
  fakeNow += 120000; coolMark();
  C('A7 再发一单→冷却重新起算', coolLeft(fakeNow) === 60000 && coolLeft(fakeNow + 60000) === 0);
  PP.dispatchGapSec = 0;
  C('A8 运行中调回0→立即不限（参数现读即时生效）', coolLeft(fakeNow) === 0);
  PP.dispatchGapSec = 30;
  C('A9 运行中调30→按新值计时（上次发车时刻仍在）', coolLeft(fakeNow) === 30000);

  // ---------- C 组：静态锚点（先跑，不依赖实例） ----------
  C('C1 参数表含 dispatchGapSec（调度节奏组/0~600/默认0）', /dispatchGapSec:\s*\{ grp: '调度节奏', name: '派车最小间隔', unit: '秒', min: 0, max: 600, d: 0,/.test(SRV));
  C('C2 排队调度循环冷却闸（live 且冷却中整轮不发）', SRV.includes('if (live && dispatchCoolLeft(nowMs) > 0) return;'));
  C('C3 排队循环同轮停发（发满一单即止防 batch 绕过）', SRV.includes('if (live && dispatchCoolLeft(Date.now()) > 0) break;'));
  C('C4 移库补发冷却闸', SRV.includes('if (tq.length && dispatchCoolLeft(nowMs) <= 0) {'));
  C('C5 移库补发同轮停发', SRV.includes('if (dispatchCoolLeft(Date.now()) > 0) break;'));
  C('C6 出库/入库下发成功记账', SRV.includes('if (r && r.ok) { dispatchCoolMark(); stnBook[stn]'));
  C('C7 移库下发成功记账（typeof 守卫兼容 vm 抽函数测试）', SRV.includes("if (r.ok) { if (typeof dispatchCoolMark === 'function') dispatchCoolMark(); flow.n++;"));
  /* C8 人工入口不受限：一键叫车/接单即派直调 dispatchOne，不经过排队循环的冷却闸。
     判据=dispatchOne 函数体内无 dispatchCoolLeft（冷却只在 agvDispatch 循环层）。 */
  {
    const s0 = SRV.indexOf('async function dispatchOne(');
    let d = 0, end = -1; const i = SRV.indexOf('{', s0);
    for (let j = i; j < SRV.length; j++) { if (SRV[j] === '{') d++; else if (SRV[j] === '}') { d--; if (!d) { end = j; break; } } }
    const body = SRV.slice(s0, end);
    C('C8 dispatchOne 本体无冷却闸（人工叫车/接单即派不受限）', s0 > 0 && !body.includes('dispatchCoolLeft'));
  }

  // ---------- B 组：隔离实例参数接口闭环 ----------
  let h = null;
  try {
    h = await kit.startInstance({
      port: PORT, tag: 'dg326', users: USERS,
      mutate: (d) => {
        d.params = d.params || {};
        delete d.params.dispatchGapSec; /* 确定性起点=默认0 */
        for (const su of USERS) {
          const u = (d.users || []).find((x) => x.username === su.username);
          if (!u) continue;
          if (su.username === 'dg326_safe') u.allow = { params_edit_safe: true };
          if (su.username === 'dg326_core') u.allow = { params_edit_core: true };
        }
      },
    });
    let bootOk = false;
    for (let i = 0; i < 120 && !bootOk; i++) {
      const hb = await h.req('GET', '/api/health');
      if (hb.status === 200 && hb.json && hb.json.boot && hb.json.boot.ready === true) bootOk = true;
      else await kit.sleep(500);
    }
    C('B0 启动自愈在 60 秒内就绪', bootOk);
    const tAdm = await h.login('dg326_adm', PW);
    const tSafe = await h.login('dg326_safe', PW);
    const tCore = await h.login('dg326_core', PW);
    const itemsOf = async (tok) => { const r = await h.req('GET', '/api/admin/params', tok); return (r.json && r.json.items) || []; };
    const find = (items, k) => items.find((x) => x.k === k);
    const revOf = async () => { const r = await h.req('GET', '/api/admin/params', tAdm); return (r.json && r.json.cfgRev) || 0; };
    const dbParams = () => { try { return JSON.parse(fs.readFileSync(path.join(h.tdir, 'db.json'), 'utf8')).params || {}; } catch (_) { return {}; } };
    const dbWait = async (pred) => { await kit.sleep(350); for (let i = 0; i < 12; i++) { if (pred(dbParams())) return true; await kit.sleep(250); } return pred(dbParams()); };

    const iAdm = await itemsOf(tAdm);
    const g0 = find(iAdm, 'dispatchGapSec');
    C('B1 新键自动出现在参数页（调度节奏组/core档/默认0/0~600）', !!g0 && g0.grp === '调度节奏' && g0.risk === 'core' && g0.def === 0 && g0.min === 0 && g0.max === 600 && g0.val === 0 && g0.type === 'num');
    C('B2 日常档不可见（core 键）', !find(await itemsOf(tSafe), 'dispatchGapSec'));
    C('B3 核心档可见', !!find(await itemsOf(tCore), 'dispatchGapSec'));

    const rev0 = await revOf();
    const s1 = await h.req('POST', '/api/admin/params', tCore, { values: { dispatchGapSec: 45 }, baseRev: rev0 });
    C('B4 核心档保存45秒成功且 cfgRev+1', s1.status === 200 && s1.json.ok && s1.json.cfgRev === rev0 + 1);
    C('B4b 落盘核验 dispatchGapSec=45', await dbWait((p) => p.dispatchGapSec === 45));
    C('B5 GET 现值=45 且 set=true', (find(await itemsOf(tAdm), 'dispatchGapSec') || {}).val === 45 && (find(await itemsOf(tAdm), 'dispatchGapSec') || {}).set === true);

    const sBad = await h.req('POST', '/api/admin/params', tAdm, { values: { dispatchGapSec: 601 } });
    C('B6 越界601→400 且原值不动', sBad.status === 400 && (find(await itemsOf(tAdm), 'dispatchGapSec') || {}).val === 45);
    const sNeg = await h.req('POST', '/api/admin/params', tAdm, { values: { dispatchGapSec: -1 } });
    C('B7 负值→400', sNeg.status === 400);
    const sSafe = await h.req('POST', '/api/admin/params', tSafe, { values: { dispatchGapSec: 10 } });
    C('B8 日常档改核心键→403 点名', sSafe.status === 403 && String(sSafe.json.msg).includes('派车最小间隔'));

    const rev1 = await revOf();
    const rst = await h.req('POST', '/api/admin/params/reset', tAdm, { keys: ['dispatchGapSec'], baseRev: rev1 });
    C('B9 复位→回默认0', rst.status === 200 && (find(await itemsOf(tAdm), 'dispatchGapSec') || {}).val === 0);

    await h.req('POST', '/api/admin/params', tAdm, { values: { dispatchGapSec: 90 } });
    const exp = await h.req('GET', '/api/admin/params/export', tAdm);
    C('B10 导出含 dispatchGapSec=90', exp.status === 200 && exp.json && exp.json.params && exp.json.params.dispatchGapSec === 90);
    const imp = await h.req('POST', '/api/admin/params/import', tAdm, { values: { dispatchGapSec: 120 } });
    C('B11 导入120生效', imp.status === 200 && (find(await itemsOf(tAdm), 'dispatchGapSec') || {}).val === 120);
    const hist = await h.req('GET', '/api/admin/params/history', tAdm);
    const hTxt = JSON.stringify(hist.json || {});
    C('B12 变更历史含派车最小间隔留痕', hist.status === 200 && hTxt.includes('派车最小间隔'));
    /* 收尾归零：测试实例即弃，仍复位防 keepDir 调试残留 */
    await h.req('POST', '/api/admin/params/reset', tAdm, { keys: ['dispatchGapSec'] });
  } catch (e) {
    C('B组 隔离实例异常', false, String(e.message).split('\n')[0]);
  } finally {
    if (h) { try { await h.stop(); } catch (_) {} }
  }

  console.log('\n== test_dispatchgap_v326: ' + (total - fail) + ' 通过 / ' + fail + ' 失败 ==');
  process.exit(fail ? 1 : 0);
})();