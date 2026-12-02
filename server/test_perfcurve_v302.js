// ㉖v302 事件循环延迟「血压计」验收（用户需求："卡"要留下可回看的证据，不用再猜）：
// 覆盖：①/api/health 新增 perf 摘要（只增字段）②perfcurve 端点鉴权 ③曲线逐拍字段完整
// ④摘要与曲线长度自洽 ⑤拉取即持久化 perfCurve.json ⑥重启后曲线读回 ⑦老「事件循环延迟」
// 面板项原文格式保留（v111 R6 靠 超时\d+次 正则取值，锚点不许动）⑧新「延迟曲线」归因项
// ⑨诊断快照带曲线行。全程隔离 DATA_DIR，零写生产 db.json。
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto');
const TDIR = path.join(__dirname, 'data_e2e_perfcurve_v302');
const PORT = 8422, BASE = 'http://127.0.0.1:' + PORT;
fs.rmSync(TDIR, { recursive: true, force: true }); fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(__dirname, 'data', 'db.json'), path.join(TDIR, 'db.json'));
fs.copyFileSync(path.join(__dirname, 'data', 'secret.key'), path.join(TDIR, 'secret.key'));
const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, 'db.json'), 'utf8'));
const salt = crypto.randomBytes(8).toString('hex');
const hashPw = (pw, s) => crypto.scryptSync(String(pw), s, 32).toString('hex');
db0.users = db0.users || [];
db0.users.push({ username: 'v302_ad', id: 'u_v302', name: 'V302管理', role: 'admin', enabled: true, salt, passHash: hashPw('E2e#P3!pw', salt) });
fs.writeFileSync(path.join(TDIR, 'db.json'), JSON.stringify(db0));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fail = 0, total = 0;
const chkT = (n, c, why) => { total++; if (!c) fail++; console.log(`${c ? 'PASS' : 'FAIL!'} [${n}]${c ? '' : ' ←' + (why || '')}`); };
const H = (tk) => ({ Authorization: 'Bearer ' + tk });
(async () => {
  const env = Object.assign({}, process.env, { SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1', PORT: String(PORT), HOST: '127.0.0.1', DATA_DIR: TDIR });
  let srv = cp.spawn(process.execPath, [path.join(__dirname, 'server.js')], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  const bootLog = []; srv.stderr.on('data', (d) => bootLog.push(String(d))); srv.stdout.on('data', (d) => bootLog.push(String(d)));
  let up = false; for (let i = 0; i < 40 && !up; i++) { await sleep(250); try { up = (await fetch(BASE + '/api/health', { signal: AbortSignal.timeout(1200) })).ok; } catch (_) {} }
  if (!up) { console.log('FAIL! 服务未就绪', bootLog.join('').slice(0, 2000)); srv.kill(); process.exit(1); }
  let tk = '';
  try {
    // ① health 只增 perf 摘要
    const h0 = await (await fetch(BASE + '/api/health')).json();
    chkT('P1 health 新增 perf 摘要字段完整', !!h0.perf && typeof h0.perf.n === 'number' && typeof h0.perf.winMin === 'number' && typeof h0.perf.pk === 'number' && typeof h0.perf.pov === 'number' && typeof h0.perf.attrSave === 'number' && typeof h0.perf.attrOther === 'number' && typeof h0.perf.peak === 'number', JSON.stringify(h0.perf));
    chkT('P2 health 原有字段原样（ok/uptime/memMB/boot/netmap 不丢）', h0.ok === true && typeof h0.uptime === 'number' && typeof h0.memMB === 'number' && !!h0.boot && !!h0.netmap, '');
    // ② 鉴权
    const anonR = await fetch(BASE + '/api/admin/perfcurve');
    chkT('P3 perfcurve 未登录=401', anonR.status === 401, 'status=' + anonR.status);
    const lg = await (await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ username: 'v302_ad', password: 'E2e#P3!pw' }) })).json();
    tk = lg.token; chkT('P4 管理员登录成功', !!tk, JSON.stringify(lg).slice(0, 120));
    // ③ 等首拍（30秒节拍）出现，最多再等60秒
    let cur = [], sum = null;
    for (let i = 0; i < 20; i++) { await sleep(3000); const j = await (await fetch(BASE + '/api/admin/perfcurve?full=1', { headers: H(tk) })).json(); sum = j.sum; cur = j.curve || []; if (cur.length >= 1) break; }
    chkT('P5 曲线60秒内≥1拍且逐拍字段为数字', cur.length >= 1 && typeof cur[0].at === 'number' && typeof cur[0].p50 === 'number' && typeof cur[0].p99 === 'number' && typeof cur[0].mx === 'number' && typeof cur[0].w === 'number', JSON.stringify(cur.slice(0, 2)));
    chkT('P6 摘要 n 与曲线长度自洽', !!sum && sum.n === cur.length, 'n=' + (sum && sum.n) + ' curve=' + cur.length);
    chkT('P7 延迟值非负且为整数', cur.every((x) => x.p50 >= 0 && x.p99 >= 0 && x.mx >= 0 && x.w >= 0 && Number.isInteger(x.p50) && Number.isInteger(x.p99)), '');
    // ④ 拉取即持久化
    chkT('P8 拉取触发 perfCurve.json 落盘', fs.existsSync(path.join(TDIR, 'perfCurve.json')), '');
    let pc = null; try { pc = JSON.parse(fs.readFileSync(path.join(TDIR, 'perfCurve.json'), 'utf8')); } catch (_) {}
    chkT('P9 持久化曲线与内存环一致', !!pc && Array.isArray(pc.curve) && pc.curve.length === cur.length, pc ? 'file=' + pc.curve.length : '无文件');
    // ⑤ 面板两项：老项格式原样（v111 R6 锚点）+ 新归因项
    const hs = await (await fetch(BASE + '/api/admin/healthscore', { headers: H(tk) })).json();
    const lagItem = (hs.items || []).find((x) => x.name === '事件循环延迟');
    const pcItem = (hs.items || []).find((x) => /^延迟曲线\(/.test(String(x.name || '')));
    chkT('P10 老「事件循环延迟」项保留且 超时N次 格式原样（R6锚点）', !!lagItem && /超时\d+次/.test(lagItem.val) && /当前\d+ms\/峰值\d+ms/.test(lagItem.val), lagItem && lagItem.val);
    chkT('P11 面板新增「延迟曲线」归因项含落盘归因', !!pcItem && /落盘归因\d+\/其他\d+/.test(pcItem.val), pcItem && pcItem.val);
    chkT('P12 healthscore 响应带 perfCurve 摘要不炸结构（score/items 原样）', typeof hs.score === 'number' && Array.isArray(hs.items), 'score=' + hs.score);
    // ⑥ 诊断快照带曲线行
    const dg = await (await fetch(BASE + '/api/admin/diagnose', { headers: H(tk) })).text();
    chkT('P13 诊断快照含延迟曲线行', /延迟曲线\(近/.test(dg) && /窗内最坏\d+ms/.test(dg), dg.slice(0, 200));
    // ⑦ 重启读回：曲线从 perfCurve.json 复活（重启不丢=血压计核心卖点）
    srv.kill(); await sleep(1800);
    srv = cp.spawn(process.execPath, [path.join(__dirname, 'server.js')], { env, stdio: ['ignore', 'pipe', 'pipe'] });
    let up2 = false; for (let i = 0; i < 40 && !up2; i++) { await sleep(250); try { up2 = (await fetch(BASE + '/api/health', { signal: AbortSignal.timeout(1200) })).ok; } catch (_) {} }
    const h2 = up2 ? await (await fetch(BASE + '/api/health')).json() : {};
    chkT('P14 重启后曲线读回（perf.n=持久化拍数>0）', up2 && (h2.perf || {}).n > 0, 'perf=' + JSON.stringify(h2.perf));
    chkT('P15 重启后曲线不超环上限', up2 && (h2.perf || {}).n <= 120, 'n=' + (h2.perf || {}).n);
    console.log(`\n结果：${total - fail}/${total} 通过` + (fail ? ` —— FAIL! ${fail}` : ' ✅'));
    process.exitCode = fail ? 1 : 0;
  } catch (e) { console.log('FAIL! 异常', e); process.exitCode = 1; } finally { try { srv.kill(); } catch (_) {} }
})();
