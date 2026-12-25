// ㉖v296 领料页现场反馈改造 · 实例证明
// 痛点（领料员 12-01 四条反馈）：①"已备齐"看不出该谁干活 → 对外叫法统一改「待签收」
//   ②进度条只到步、步内没数字 → 卡片新增发料进度行（备料中=已扫X框Y件·还需Z件；待签收=共N框M件）
//   ③"我下的"对物料员零效果（服务器只下发本人单）、"在办"=三段并集重复 → 删；四终态合并🗂归档
//   ④（本轮不改）30秒轮询保持
// 手法：Node 逐字复刻 reqIssueProgress 跑真实 db.json + 边界单测 + 两端源码锚点
const fs = require('fs'); const path = require('path');
const d = JSON.parse(fs.readFileSync(path.join(__dirname, 'data', 'db.json'), 'utf8'));
const dart = fs.readFileSync(path.join(__dirname, '..', 'lib', 'requisition_page.dart'), 'utf8');
const srv = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8');
let fail = 0, total = 0;
const T = (n, a, b) => { total++; const ok = JSON.stringify(a) === JSON.stringify(b); if (!ok) { fail++; console.log('FAIL ' + n + '\n  实际=' + JSON.stringify(a) + '\n  期望=' + JSON.stringify(b)); } else console.log('PASS ' + n); };
const TT = (n, c) => { total++; if (!c) { fail++; console.log('FAIL ' + n); } else console.log('PASS ' + n); };

// ===== 复刻 reqIssueProgress（与 Dart 逐字同逻辑）=====
function reqIssueProgress(r) {
  const st = String(r.status || '');
  if (st !== 'accepted' && st !== 'ready') return null;
  let boxes = 0, qty = 0, need = 0, hasQty = false;
  const num2 = (v) => { const n = Number(v); return Number.isFinite(n) ? n : 0; };
  const fmt = (q) => (q === Math.round(q) ? String(q) : q.toFixed(2));
  for (const e of (r.items || [])) {
    for (const x of (e.issued || [])) {
      boxes++; // 字符串旧标签也算 1 框
      if (x && typeof x === 'object') { const q = num2(x.q); if (q > 0) hasQty = true; qty += q; }
    }
    if (e.skipped !== true) need += num2(e.qty);
  }
  if (boxes === 0 && qty <= 0) return null;
  if (st === 'accepted') {
    if (!hasQty) return `🔧 已扫 ${boxes} 框`; // 旧格式无件数：不用0冒充
    const left = need - qty;
    return left > 0 ? `🔧 已扫 ${boxes} 框 ${fmt(qty)} 件 · 还需 ${fmt(left)} 件` : `🔧 已扫 ${boxes} 框 ${fmt(qty)} 件`;
  }
  return hasQty ? `📦 共 ${boxes} 框 ${fmt(qty)} 件 待签收` : `📦 共 ${boxes} 框 待签收`;
}
const box = (c, q) => ({ c, q });

// ===== ① 边界单测 =====
T('P1 pending 不显示', reqIssueProgress({ status: 'pending', items: [{ qty: 100 }] }), null);
T('P2 done 不显示', reqIssueProgress({ status: 'done', items: [{ qty: 100, issued: [box('A', 100)] }] }), null);
T('P3 accepted 零发料记录不显示（刚接单）', reqIssueProgress({ status: 'accepted', items: [{ qty: 100 }] }), null);
T('P4 accepted 备一半报还需', reqIssueProgress({ status: 'accepted', items: [{ qty: 1160, issued: [box('A', 280), box('B', 280)] }] }), '🔧 已扫 2 框 560 件 · 还需 600 件');
T('P5 accepted 刚好扫齐不报还需', reqIssueProgress({ status: 'accepted', items: [{ qty: 560, issued: [box('A', 280), box('B', 280)] }] }), '🔧 已扫 2 框 560 件');
T('P6 accepted 旧格式纯字符串只报框数（0不冒充件数）', reqIssueProgress({ status: 'accepted', items: [{ qty: 1160, issued: ['AAA', 'BBB'] }] }), '🔧 已扫 2 框');
T('P7 accepted 混合（新框有件数+旧框无）件数只算新框', reqIssueProgress({ status: 'accepted', items: [{ qty: 1160, issued: [box('A', 280), 'OLDC'] }] }), '🔧 已扫 2 框 280 件 · 还需 880 件');
T('P8 accepted 跳过行不计入还需', reqIssueProgress({ status: 'accepted', items: [{ qty: 600, issued: [box('A', 600)] }, { qty: 999, skipped: true }] }), '🔧 已扫 1 框 600 件');
T('P9 accepted 小数件数两位格式', reqIssueProgress({ status: 'accepted', items: [{ qty: 10.5, issued: [box('A', 4.25)] }] }), '🔧 已扫 1 框 4.25 件 · 还需 6.25 件');
T('P10 accepted 数量字符串兼容', reqIssueProgress({ status: 'accepted', items: [{ qty: '1160', issued: [{ c: 'A', q: '280' }, { c: 'B', q: '280' }] }] }), '🔧 已扫 2 框 560 件 · 还需 600 件');
T('P11 ready 报合计框数件数', reqIssueProgress({ status: 'ready', items: [{ qty: 1160, issued: [box('A', 280), box('B', 280), box('C', 600)] }] }), '📦 共 3 框 1160 件 待签收');
T('P12 ready 旧格式只报框数', reqIssueProgress({ status: 'ready', items: [{ qty: 100, issued: ['X', 'Y'] }] }), '📦 共 2 框 待签收');
T('P13 ready 行未issued但整单空转(0发料)不显示', reqIssueProgress({ status: 'ready', items: [{ qty: 100, skipped: true }] }), null);
T('P14 items 缺失容错', reqIssueProgress({ status: 'ready' }), null);

// ===== ② 真实数据：现网在办单全部能算出进度（或按语义合理为 null）=====
{
  const live = (d.requisitions || []).filter((r) => ['accepted', 'ready'].includes(r.status));
  let err = 0;
  const rows = [];
  for (const r of live) {
    try {
      const p = reqIssueProgress(r);
      if (p !== null && !/^(🔧 已扫|📦 共)/.test(p)) err++;
      if (p !== null && /NaN|Infinity|undefined/.test(p)) err++;
      rows.push(r.no + ' [' + r.status + '] ' + (p ?? '(无发料记录,不显示)'));
    } catch (e) { err++; console.log('EX ' + r.no + ' ' + e.message); }
  }
  T('R1 现网在办单进度行全部无异常/无NaN', err, 0);
  console.log('  [现网实况] 在办 ' + live.length + ' 张，进度行样例：');
  rows.slice(0, 8).forEach((x) => console.log('    ' + x));
}

// ===== ③ 两端源码锚点（改动在位）=====
TT('A1 服务器 REQ_STATUS_TEXT ready=待签收', srv.includes("ready: '待签收'") && !srv.includes("ready: '已备齐'"));
TT('A2 PDA 页签三段末段=📦待签收', dart.includes('["ready", "📦待签收"]'));
TT('A3 详情弹层状态名同步待签收', dart.includes("'ready': '待签收'"));
TT('A4 备齐通知改已备好待签收（两条）', (srv.match(/已备好待签收/g) || []).length >= 2 && !srv.includes("'已备齐'"));
TT('A5 流程条步骤名"备齐"保留不改', dart.includes('final labels = ["下单", "接单", "备齐", "签收"];'));
TT('A6 在办页签已删+todo码保留兼容', !dart.includes('["todo", "🕓在办"]') && dart.includes('case "todo":'));
TT('A7 我下的按角色渲染', dart.includes('final isMt = Auth.user?.role == "material";') && dart.includes('if (!isMt) ["mine", "我下的"],'));
TT('A8 四终态合并arch', dart.includes('case "arch":') && dart.includes('["done", "rejected", "cancelled", "closed"].contains(st)') && dart.includes('["arch", "🗂归档"]'));
TT('A9 全状态遍历渲染已移除', !dart.includes('for (final e in _stNames.entries)') && !dart.includes('_stNames'));
TT('A10 进度函数在位且挂卡片', dart.includes('String? reqIssueProgress(Map r)') && dart.includes('final progTxt = reqIssueProgress(r);') && dart.includes('if (progTxt != null)'));
TT('A11 旧格式0件冒充防护在位', dart.includes('if (!hasQty) return "🔧 已扫 $boxes 框";'));
TT('A12 版本升档 266（12-25 v360/b 采集归属提醒闸对齐与预检补试+v361 零在架件数历史均值折算与未折算警示+v362 网页模板载入对齐PDA零在架剔除随 266 出包；须高于现场已装265/264/262/261/260/259/258/257/256/254/253/252/250）', fs.readFileSync(path.join(__dirname, '..', 'pubspec.yaml'), 'utf8').includes('version: 1.0.0+266'));

console.log('\n===== v296 领料页现场反馈改造 实例证明 ' + (total - fail) + '/' + total + ' 通过 =====');
process.exit(fail ? 1 : 0);
