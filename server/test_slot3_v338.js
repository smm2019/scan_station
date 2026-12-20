// ㊲v338 NB03 地面格号三位数根治验证（纯 vm 沙箱 + 静态锚，不起服务、不碰生产库）
// 现场实锤（2026-12-20）：E-11 排 groundSlots=160、账本恰占满 01–99，服务器 nb03AssignFree
// 正确分出第 100 格 NB03-E-11-100（padStart(2,'0') 对 ≥100 天然输出 3 位），但全链路格号
// 正则停在 \d{1,2}：PDA 保存闸拒"格式不符…本筐未入账本"（N26L200422/423 反复作废重扫），
// 服务端 locStrict 也会拒账本推送 → 死锁。修法=格号段放宽 \d{1,3}（格数上限 200 不动，
// v103 C1/C2 语义保留），NB02 层号 [1-4]F / NB04 固定排2格3 一律不动。
// 本测试三层验证：A 沙箱抽真函数复现分格；B locStrict 镜像逐值断言；C 全链路静态锚（无残留两位闸）。
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const SRV = path.join(__dirname, 'server.js');
const SRC = fs.readFileSync(SRV, 'utf8').replace(/\r\n/g, '\n');
const ROOT = path.join(__dirname, '..');

let pass = 0, fail = 0;
const T = (name, got, want, det) => { const ok = got === want; ok ? pass++ : fail++; console.log(`${ok ? 'PASS' : 'FAIL!'} [${name}]${det ? ' ' + det : ''}`); };

// 与 test_slot_atomic_v163.js H 组同款顶层函数抽取器（逐字复用，防口径漂移）
const topFn = (name) => {
  const i = SRC.indexOf('function ' + name + '(');
  if (i < 0) throw new Error('未找到 ' + name);
  for (let j = i; j < SRC.length; j++) if (SRC.slice(j, j + 2) === '\n}' && (j + 2 >= SRC.length || SRC[j + 2] === '\n')) return SRC.slice(i, j + 2);
  throw new Error('闭合失败 ' + name);
};
const FN_SRC = topFn('resTtlMs') + '\n' + topFn('pruneReserve') + '\n' + topFn('nb03AssignFree');
const mkCtx = (dbS) => { const c = vm.createContext({ db: dbS, P: () => ({ reserveTtlMin: 10, gndCols: 12 }), Date }); vm.runInContext(FN_SRC, c); return c; };
const PFX = 'NB03-E-11';
const slot = (n) => PFX + '-' + String(n).padStart(2, '0');

console.log('== A. 沙箱抽真函数：E-11 占满 01–99 后第 100 格必须分出三位格号 ==');
{
  // 复现现场：99 行账本占满 01–99（他码他件，托号空=保守占用），groundSlots=160
  const led = []; for (let i = 1; i <= 99; i++) led.push({ c: 'N9S3' + String(i).padStart(4, '0'), l: slot(i), p: '6608513121', pid: '', q: 120 });
  const dbS = { ledger: led, locReserve: {}, scanlog: {}, groundSlots: { [PFX]: 160 }, gndRowOff: {} };
  const ctx = mkCtx(dbS);
  const r1 = vm.runInContext('nb03AssignFree("N9S30100","E11","6608513121","宋明明")', ctx);
  T('A1 ★第100格分出 NB03-E-11-100（现场死锁点复现）', r1.loc === PFX + '-100', true, r1.loc || r1.msg);
  T('A2 分配即写预占（v163 原子语义不回归）', vm.runInContext('String((db.locReserve["' + PFX + '-100"]||{}).code||"")', ctx) === 'N9S30100', true);
  const r2 = vm.runInContext('nb03AssignFree("N9S30101","E11","6608513121","宋明明")', ctx);
  T('A3 第101格顺延 NB03-E-11-101', r2.loc === PFX + '-101', true, r2.loc || r2.msg);
  const r3 = vm.runInContext('nb03AssignFree("N9S30100","E11","6608513121","宋明明")', ctx);
  T('A4 同码重扫幂等回原格（kept，不跳格不重复占）', r3.loc === PFX + '-100' && r3.kept === true, true, r3.loc + ' kept=' + r3.kept);
  const r4 = vm.runInContext('nb03AssignFree("N9S30102","E-11","6608513121","宋明明")', ctx);
  T('A5 带连字符区排写法 E-11 同样分三位格', r4.loc === PFX + '-102', true, r4.loc || r4.msg);
}
{
  // 满格边界：160 格全占（99 账本 + 61 预占）→ 如实拒绝，文案含实际格数 160
  const led = []; for (let i = 1; i <= 99; i++) led.push({ c: 'N9S3' + String(i).padStart(4, '0'), l: slot(i), p: 'P1', pid: '' });
  const R = {}; for (let i = 100; i <= 160; i++) R[PFX + '-' + i] = { code: 'N9S3' + String(i).padStart(4, '0'), by: 'x', at: Date.now() };
  const ctx = mkCtx({ ledger: led, locReserve: R, scanlog: {}, groundSlots: { [PFX]: 160 }, gndRowOff: {} });
  const r = vm.runInContext('nb03AssignFree("N9S30200","E11","P2","测试")', ctx);
  T('A6 160格全占后如实拒绝且文案含实际格数160', r.loc === '' && /160 格位已满/.test(String(r.msg)), true, String(r.msg).slice(0, 60));
}
{
  // 上限 200 语义保留（v103 C1/C2 同源）：配置 250 仍钳 200
  const led = []; for (let i = 1; i <= 200; i++) led.push({ c: 'N9S4' + String(i).padStart(4, '0'), l: slot(i), p: 'P1', pid: '' });
  const ctx = mkCtx({ ledger: led, locReserve: {}, scanlog: {}, groundSlots: { [PFX]: 250 }, gndRowOff: {} });
  const r = vm.runInContext('nb03AssignFree("N9S40300","E11","P2","测试")', ctx);
  T('A7 配置250仍钳200（v103上限语义不回归）', r.loc === '' && /200 格位已满/.test(String(r.msg)), true, String(r.msg).slice(0, 60));
}
{
  // 老链路零影响：缺省 gndCols=12 的空排从 01 起分；停用排拒绝
  const ctx = mkCtx({ ledger: [], locReserve: {}, scanlog: {}, groundSlots: {}, gndRowOff: {} });
  const r = vm.runInContext('nb03AssignFree("N9S40400","C12","P2","测试")', ctx);
  T('A8 缺省12格空排从01起分（老链路不变）', r.loc === 'NB03-C-12-01', true, r.loc || r.msg);
  const ctx2 = mkCtx({ ledger: [], locReserve: {}, scanlog: {}, groundSlots: {}, gndRowOff: { 'NB03-D-13': 1 } });
  const r2 = vm.runInContext('nb03AssignFree("N9S40401","D13","P2","测试")', ctx2);
  T('A9 停用排拒绝分配（不回归）', r2.loc === '' && /停用/.test(String(r2.msg)), true, String(r2.msg).slice(0, 50));
}
T('A10 padStart(2,"0") 对 100 天然输出三位（拼格逻辑无需改）', String(100).padStart(2, '0') === '100', true);

console.log('== B. locStrict 镜像（与 server.js 现行实现逐字一致）：三位放行、越界仍拦 ==');
const locStrict = (l) => { const s = String(l || '').trim().toUpperCase(); return /^NB02-[A-H]-\d{1,2}-[1-4]F$/.test(s) || /^NB03-[A-H]-\d{1,2}-\d{1,3}$/.test(s) || /^NB04-[A-H]-\d{2}-\d{3}$/.test(s); }; // ㊲v338 地面格号放宽3位
T('B1 地面格100放行', locStrict('NB03-E-11-100'), true);
T('B2 地面格200(上限边界)放行', locStrict('NB03-E-11-200'), true);
T('B3 地面格01(两位老形态)放行', locStrict('NB03-E-11-01'), true);
T('B4 地面格1000(4位)拒', locStrict('NB03-E-11-1000'), false);
T('B5 高架尾段数字100仍拒(只认层号F)', locStrict('NB02-A-08-100'), false);
T('B6 地面格层号混用仍拒', locStrict('NB03-A-01-1F'), false);
T('B7 地面粗码仍拒', locStrict('NB03-E-11'), false);
T('B8 NB04 固定位数不变', locStrict('NB04-A-01-003') && !locStrict('NB04-A-1-003'), true);

console.log('== C. 全链路静态锚：13处已放宽、无残留两位格号闸、上限与镜像同步 ==');
{
  const olds = [
    ['NB03 纯地面两位闸(告警/豁免/locStrict/跟位/绑定闸)', 'NB03-[A-H]-\\d{1,2}-\\d{1,2}'],
    ['NB0[23] 带层号两位闸(fullAlert/deadSweep/locOk)', 'NB0[23]-[A-H]-\\d{1,2}-(\\d{1,2}|[1-4]F)'],
    ['NB0[234] 带层号两位闸(dupFlow/invariant)', 'NB0[234]-[A-H]-\\d{1,2}-(\\d{1,2}|[1-4]F)'],
    ['迁移占用索引两位闸', '(NB\\d{2})-([A-H])-(\\d{1,2})-(\\d{1,2})'],
    ['流水回填两位闸', 'NB\\d{2}-[A-H]-\\d{1,2}-\\d{1,2}'],
    ['地图聚合两位闸', 'NB03-([A-Z])-(\\d{2})-(\\d{1,2})'],
  ];
  for (const [name, pat] of olds) T('C 残留检查: ' + name, SRC.includes(pat), false, '残留=' + SRC.includes(pat));
  T('C7 server.js locStrict 已含三位 NB03 段', SRC.includes('/^NB03-[A-H]-\\d{1,2}-\\d{1,3}$/.test(s)'), true);
  T('C8 格数上限200钳制仍在（v103语义锚）', SRC.includes('Math.min(200,'), true);
  T('C9 拼格 padStart(2,\'0\') 未被误改', SRC.includes("const loc = prefix + '-' + String(s).padStart(2, '0');"), true);
  // 放宽后的三位形态至少覆盖：locStrict/告警FULL×3/slotM/isCell/_gnd/跟位/地图/locOk/_gndOk/迁移/回填
  const n3 = (SRC.match(/NB03-\[A-H\]-\\d\{1,2\}-\\d\{1,3\}/g) || []).length;
  T('C10 NB03 纯地面三位闸 5 处（locStrict/粗码告警/重上架豁免/跟位/绑定闸）', n3 === 5, true, '实数=' + n3);
  const nMix = (SRC.match(/NB0\[23\]-\[A-H\]-\\d\{1,2\}-\(\\d\{1,3\}\|\[1-4\]F\)/g) || []).length;
  T('C11 NB0[23] 带层号三位闸 ≥3 处（fullAlert/deadSweep/locOk）', nMix >= 3, true, '实数=' + nMix);
}
{
  const dart = (f) => fs.readFileSync(path.join(ROOT, 'lib', f), 'utf8');
  const main = dart('main.dart'), col = dart('collection_ledger.dart'), inv = dart('inventory_page.dart');
  const oldDart = 'NB0[23]-[A-H]-\\d{1,2}-(\\d{1,2}|[1-4]F)';
  T('C12 PDA 保存闸已放宽三位', main.includes('NB0[23]-[A-H]-\\d{1,2}-(\\d{1,3}|[1-4]F)') && !main.includes(oldDart), true);
  T('C13 PDA 作废重建闸已放宽三位', col.includes('NB0[23]-[A-H]-\\d{1,2}-(\\d{1,3}|[1-4]F)') && !col.includes(oldDart), true);
  T('C14 盘点页货位识别已放宽三位', inv.includes('NB0[234]-[A-H]-\\d{1,2}(-(\\d{1,3}|[1-4]F))?') && !inv.includes('NB0[234]-[A-H]-\\d{1,2}(-(\\d{1,2}|[1-4]F))?'), true);
  const guard = fs.readFileSync(path.join(__dirname, 'test_loc_guard_v100.js'), 'utf8');
  const replay = fs.readFileSync(path.join(__dirname, 'test_loc_replay_v100.js'), 'utf8');
  T('C15 v100 守卫测试镜像已同步三位', guard.includes('/^NB03-[A-H]-\\d{1,2}-\\d{1,3}$/.test(s)'), true);
  T('C16 v100 回放测试镜像已同步三位', replay.includes('/^NB03-[A-H]-\\d{1,2}-\\d{1,3}$/.test(s)'), true);
}

console.log(`\n===== ㊲v338 三位格号根治：${pass} PASS / ${fail} FAIL =====`);
process.exit(fail ? 1 : 0);
