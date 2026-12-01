// ㉖v297 移库三修取证测试（只读隔离：从 server.js 源码抽 agvStage 函数注入 db stub 跑断言，零写 db.json）
// 覆盖：①agvStage 到站证据 agvTasks 沉淀旁证 ②_qByWms taskNo 索引 ③回收循环/流水线/体检源码锚点 ④PDA 端锚点
'use strict';
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const SRV = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8');
const PDA = fs.readFileSync(path.join(__dirname, '..', 'lib', 'agv_api.dart'), 'utf8');

let pass = 0, fail = 0;
function T(name, cond, extra) {
  if (cond) { pass++; console.log('PASS ' + name); }
  else { fail++; console.log('FAIL ' + name + (extra ? ' → ' + extra : '')); }
}

// ---- 抽取 agvStage 函数源码（花括号配平，函数体内字符串无花括号干扰） ----
function extractFn(src, header) {
  const i = src.indexOf(header);
  if (i < 0) throw new Error('未找到函数: ' + header);
  let d = 0, j = src.indexOf('{', i);
  for (let k = j; k < src.length; k++) {
    if (src[k] === '{') d++;
    else if (src[k] === '}') { d--; if (d === 0) return src.slice(i, k + 1); }
  }
  throw new Error('函数括号未配平: ' + header);
}
const stageSrc = extractFn(SRV, 'function agvStage(q) {');
function mkStage(db) {
  const ctx = { db };
  vm.createContext(ctx);
  vm.runInContext(stageSrc + '\nthis.agvStage = agvStage;', ctx);
  return ctx.agvStage;
}

const FIN = 1700000000000; // 沉淀完成时刻
const Q_TR = { type: 'transfer', code: 'N26TEST01', from: 'NB02-A-01-2F', to: 'NB02-CK-05', state: '已下发', taskNo: 'AGV-778899' };

// TST1 移库送达：agvTasks 沉淀(fin>0, ep=目的地) + 站台有货含本框 → 5 到站待清台
{
  const db = {
    rcsRun: [], // 完成后 RCS 在途清单已消失（现场实锤形态）
    agvTasks: { 'AGV-778899': { st: 2, fin: FIN, sp: 'NB02-A-01-2F', ep: 'NB02-CK-05', ck: 'out' } },
    rcsStations: { 'NB02-CK-05': { state: '有货', codes: ['N26TEST01'], ts: FIN } },
  };
  T('TST1 移库送达+沉淀旁证→stage=5', mkStage(db)(Q_TR) === 5, 'got ' + mkStage(db)(Q_TR));
}

// TST2 防回归：无沉淀无在途（任务还没真执行），站上有货也不能信 → 2（v286 收紧口径保留）
{
  const db = { rcsRun: [], agvTasks: {}, rcsStations: { 'NB02-CK-05': { state: '有货', codes: ['N26TEST01'] } } };
  T('TST2 无卸放证据不误判到站→stage=2', mkStage(db)(Q_TR) === 2, 'got ' + mkStage(db)(Q_TR));
}

// TST3 沉淀终点≠本项目地（RCS 换台且未回写）→ 不算到站证据
{
  const db = {
    rcsRun: [],
    agvTasks: { 'AGV-778899': { st: 2, fin: FIN, sp: 'NB02-A-01-2F', ep: 'NB02-CK-09', ck: 'out' } },
    rcsStations: {},
  };
  T('TST3 沉淀台不匹配→stage=2', mkStage(db)(Q_TR) === 2, 'got ' + mkStage(db)(Q_TR));
}

// TST4 出库项 state=到站 老路径不受影响
{
  const db = { rcsRun: [], agvTasks: {}, rcsStations: {} };
  T('TST4 出库到站态直达→5', mkStage(db)({ type: 'outbound', code: 'X1', station: 'NB02-CK-03', state: '到站', wmsTask: 'LL123' }) === 5);
}

// TST5 rcsRun putAt 旁证老路径保留
{
  const db = {
    rcsRun: [{ no: 'AGV-778899', putAt: FIN }],
    agvTasks: {},
    rcsStations: { 'NB02-CK-05': { state: '有货', codes: ['N26TEST01'] } },
  };
  T('TST5 putAt旁证→5', mkStage(db)(Q_TR) === 5);
}

// TST6 载货在途（rr.pickAt，无putAt）不误升到5
{
  const db = {
    rcsRun: [{ no: 'AGV-778899', pickAt: FIN }],
    agvTasks: {},
    rcsStations: {},
  };
  T('TST6 叉出未卸放→4', mkStage(db)(Q_TR) === 4, 'got ' + mkStage(db)(Q_TR));
}

// TST7 完成/失败/取消终态短路
{
  const db = { rcsRun: [], agvTasks: {}, rcsStations: {} };
  const f = mkStage(db);
  T('TST7 终态 0/-1/-2', f({ ...Q_TR, state: '完成' }) === 0 && f({ ...Q_TR, state: '失败' }) === -1 && f({ ...Q_TR, state: '取消' }) === -2);
}

// TST8 出库项 wmsTask 形态沉淀旁证同样生效（读侧统一 q.wmsTask||q.taskNo）
{
  const db = {
    rcsRun: [],
    agvTasks: { 'LL556677': { st: 2, fin: FIN, ep: 'NB02-CK-03' } },
    rcsStations: { 'NB02-CK-03': { state: '有货', codes: ['X9'] } },
  };
  T('TST8 出库wmsTask沉淀旁证→5', mkStage(db)({ type: 'outbound', code: 'X9', station: 'NB02-CK-03', state: '已下发', wmsTask: 'LL556677' }) === 5, 'got ' + mkStage(db)({ type: 'outbound', code: 'X9', station: 'NB02-CK-03', state: '已下发', wmsTask: 'LL556677' }));
}

// ---- _qByWms 索引复刻（与 server.js 6597 同逻辑）：transfer 只有 taskNo 也须命中 ----
{
  const queue = [
    { type: 'outbound', code: 'A1', state: '已下发', wmsTask: 'LL001' },
    { type: 'transfer', code: 'N26TEST01', state: '已下发', taskNo: 'AGV-778899' },
    { type: 'transfer', code: 'OLD01', state: '完成', taskNo: 'AGV-000001' },
  ];
  const _qByWms = {};
  for (const q of queue) { if (['完成', '取消', '失败'].includes(q.state)) continue; if (q.wmsTask) _qByWms[String(q.wmsTask).toUpperCase()] = q; if (q.taskNo) _qByWms[String(q.taskNo).toUpperCase()] = q; }
  T('TST9 索引: taskNo命中transfer', _qByWms['AGV-778899'] && _qByWms['AGV-778899'].type === 'transfer');
  T('TST10 索引: wmsTask兼容出库', _qByWms['LL001'] && _qByWms['LL001'].type === 'outbound');
  T('TST11 索引: 完成项排除', !_qByWms['AGV-000001']);
}

// ---- 源码锚点：服务端改动确实落盘 ----
T('TST12 锚点: 回收循环 _dst 查找', SRV.includes("const _dst = String(q.station || q.to || '').toUpperCase()") && SRV.includes("const s = (db.rcsStations || {})[_dst] || (db.rcsStations || {})[q.station];"));
T('TST13 锚点: agvStage 沉淀旁证', SRV.includes('const _sink = _tn ? ((db.agvTasks || {})[_tn] || (db.agvTasks || {})[_tn.toUpperCase()]) : null;'));
T('TST14 锚点: pipeline 沉淀旁证+to兜底', SRV.includes('const _snk = q.wmsTask || q.taskNo ?') && SRV.includes("to: stnDisp(q.station || q.to || (rr ? (rr.ep || '') : ''))"));
T('TST15 锚点: _qByWms 补 taskNo', SRV.includes('if (q.taskNo) _qByWms[String(q.taskNo).toUpperCase()] = q;'));
T('TST16 锚点: 体检⑤提示词补 q.to', SRV.includes("add('到站滞留', String(q.code || ''), q.station || q.to || ''"));
// transfer 的 wmsTask 保持不写（铁律）：tryDispatchTransfer 段不得出现 item.wmsTask=
{
  const seg = SRV.slice(SRV.indexOf('async function tryDispatchTransfer'), SRV.indexOf('async function tryDispatchTransfer') + 4000);
  T('TST17 锚点: transfer 不写 wmsTask', !/item\.wmsTask\s*=/.test(seg));
}

// ---- PDA 端锚点 ----
T('TST18 锚点: PDA 货物回退终点', PDA.includes('final cargo = _cargo[stLoc] ?? (ep.isNotEmpty ? _cargo[ep] : null);'));
T('TST19 锚点: PDA locs 收站台位', PDA.includes('if (v.isNotEmpty) locs.add(v);') && !PDA.includes("if (v.isNotEmpty && !v.contains('-CK-'))"));
T('TST20 锚点: PDA stage 文字映射', PDA.includes('到站待清台') && PDA.includes('载货在途') && PDA.includes('压站滞留'));

console.log('\n== test_transfer_v297: ' + pass + ' 通过 / ' + fail + ' 失败 ==');
process.exit(fail ? 1 : 0);
