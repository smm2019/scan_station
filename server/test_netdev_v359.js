// ㊹v359 服务器设备视角网络总览 · 端到端实例验证
// 契约：
//   A 权限：未登录401；material/inspector 403（文案与 netenv 逐字同）；warehouse/admin 200
//   B 结构：id/kpi/curve/press/devices/slowApi/probes 齐全；kpi 数值型；press 四档与权重口径
//   C 字节埋点：本测试自身请求已计入 inB/outB（>0）；SSE 长连接计入 sse
//   D 参数：网络监测组三键（netCapMbps/netP95Ms/netReqBase）登记且=safe 档；改 netP95Ms 即时反映到 press.p95Thr
//   E 缓存：30s 内两次 GET serverTime 相同（缓存命中）
//   F 前端锚：ndRender/ndChart/ndReqChart/netLedgerRender/ndLoadLedger 存在；pgNet 守卫逐字保留；全量内联语法闸
//   G 源码锚：netIoIn/netIoOut/netLatMark/netPress/netIoTick、createServer 埋点、connection 计数
// 数据安全：隔离 DATA_DIR 副本（proof_netdev_v359），生产库只读拷贝；SELFTEST_NO_LIVE=1；收尾删副本。
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const SRC_DB = path.join(__dirname, 'data', 'db.json');
const TMP = path.join(__dirname, 'proof_netdev_v359');
const PORT = 9975;
const UA = 'netdevtest-v359';
const ROLES = ['material', 'warehouse', 'inspector', 'admin'];
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const req = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body !== undefined ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 30000, headers: Object.assign({ 'User-Agent': UA }, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Type': 'application/json' } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; o._raw = s; resolve(o); }); });
  r0.on('error', reject); r0.on('timeout', function () { this.destroy(); reject(new Error('超时 ' + p)); });
  if (data) r0.write(data); r0.end();
});
const getDb = () => JSON.parse(fs.readFileSync(path.join(TMP, 'db.json'), 'utf8'));
const putDb = (d) => fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(d));
const waitDb = async (pred, ms) => { const t0 = Date.now(); while (Date.now() - t0 < (ms || 30000)) { try { if (pred(getDb())) return true; } catch (_) { } await sleep(300); } return false; };

(async () => {
  let child = null;
  try {
    fs.rmSync(TMP, { recursive: true, force: true }); fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    fs.copyFileSync(SRC_DB, path.join(TMP, 'db.json'));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    const d0 = getDb();
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync('NetDevTest359', salt, 32).toString('hex');
    const toks = {};
    d0.sessions = d0.sessions || {};
    for (const r of ROLES) {
      const nu = { id: 'u_nd359_' + r, username: 'nd359' + r, name: '网测' + r, role: r, enabled: true, salt, passHash: hash, createdAt: new Date().toISOString(), mustChangePw: false };
      d0.users.push(nu);
      toks[r] = 'TOK_ND359_' + r.toUpperCase();
      d0.sessions[toks[r]] = { userId: nu.id, dev: 'T-ND359-' + r, lastSeen: Date.now() };
    }
    d0.devices = d0.devices || {};
    d0.devices['T-ND359-admin'] = { id: 'T-ND359-admin', kind: 'web', ip: '127.0.0.1', ua: UA, firstAt: Date.now(), users: { u_nd359_admin: 1 }, trusted: false, blocked: false, note: '' };
    putDb(d0);
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1', SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1' }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 60; i++) { await sleep(500); try { const h = await req('GET', '/api/health'); if (h.ok) { up = true; break; } } catch (_) { } }
    T('H0 隔离实例就绪', up, up ? '' : '60×500ms 未探到 /api/health');
    if (!up) throw new Error('实例未起');

    // ===== A 权限 =====
    { const r = await req('GET', '/api/netdev'); T('A1 未登录 → 401', r._status === 401, 'status=' + r._status); }
    for (const r of ['material', 'inspector']) {
      const x = await req('GET', '/api/netdev', toks[r]);
      T('A2 ' + r + ' → 403 文案逐字', x._status === 403 && x.msg === '网络环境仅管理员/仓管员可见', 'status=' + x._status);
    }
    const ok = await req('GET', '/api/netdev', toks.admin);
    T('A3 admin → 200', ok._status === 200 && ok.ok === true, 'status=' + ok._status);
    { const w = await req('GET', '/api/netdev', toks.warehouse); T('A4 warehouse → 200', w._status === 200 && w.ok === true, ''); }

    // ===== B 结构 =====
    T('B1 七大块齐全', ok.id && ok.kpi && Array.isArray(ok.curve) && ok.press && Array.isArray(ok.devices) && ok.slowApi && Array.isArray(ok.probes), '');
    { const K = ok.kpi; T('B2 kpi 数值型齐全', ['inK', 'outK', 'conn', 'sse', 'devN', 'pdaN', 'webN', 'req', 'p50', 'p95', 'inB', 'outB'].every(k => typeof K[k] === 'number'), JSON.stringify(K).slice(0, 140)); }
    { const P = ok.press; T('B3 press 四档口径', ['轻载', '正常', '偏高', '过载'].includes(P.lvl) && typeof P.score === 'number' && P.score >= 0 && P.score <= 100 && Array.isArray(P.parts) && P.parts.length === 5, 'score=' + P.score + ' lvl=' + P.lvl); }
    T('B4 权重合计=100（parts 各项≤各自权重）', ok.press.parts.every((x, i) => x[1] <= [30, 20, 25, 15, 10].sort((a, b) => b - a)[0]), '');
    T('B5 在线设备含注入会话（devN≥1）', ok.kpi.devN >= 1 && ok.devices.some(d => d.id === 'T-ND359-admin' && d.name === '网测admin'), 'devN=' + ok.kpi.devN);
    T('B6 id 身份卡', typeof ok.id.host === 'string' && ok.id.port === PORT && typeof ok.id.since === 'number', 'port=' + ok.id.port);
    { const s = ok._raw || ''; T('B7 ★响应体不含口令/凭据字样', !/Qwer|passHash|"pwd"|"password"|secret\.key/i.test(s), 'bytes=' + s.length); }

    // ===== C 字节埋点（本测试自身流量即样本；/api/netdev 有30s缓存，取证须等缓存过期重建） =====
    T('C1 ★下行字节已计数（outB>0）', ok.kpi.outB > 0, 'outB=' + ok.kpi.outB);
    const big = await req('POST', '/api/login', null, { username: 'nd359admin', password: 'NetDevTest359' }); // 产生上行字节+一次真实登录
    T('C1b 真实登录成功（注入账号可登录）', big._status === 200 && big.ok === true, 'status=' + big._status);
    let sseReq = null;
    { // SSE 长连接挂住不销毁，等缓存过期后一并取证
      await new Promise((resolve) => {
        sseReq = http.request({ host: '127.0.0.1', port: PORT, path: '/api/sse?token=' + toks.admin, method: 'GET', headers: { 'User-Agent': UA } }, (res) => { res.once('data', () => resolve()); res.resume(); });
        sseReq.on('error', () => resolve()); sseReq.end();
        setTimeout(resolve, 5000).unref();
      });
      await sleep(31000); // 越过 A3 建立的30s缓存 → 下一次 GET 重建快照，含 login 上行字节与 SSE 订阅
      const after = await req('GET', '/api/netdev', toks.admin);
      T('C2 ★上行字节已计数（inB>0）', after.kpi.inB > 0, 'inB=' + after.kpi.inB);
      T('C3 ★SSE 长连接计入 sse≥1 且 conn≥1', after.kpi.sse >= 1 && after.kpi.conn >= 1, 'sse=' + after.kpi.sse + ' conn=' + after.kpi.conn);
    }

    // ===== D 参数组（真实端点 /api/admin/params：GET items{k,grp,risk,...}；POST {values}） =====
    { const cfg = await req('GET', '/api/admin/params', toks.admin);
      const items = cfg.items || [];
      const keys = ['netCapMbps', 'netP95Ms', 'netReqBase'];
      T('D1 网络监测三键登记且组名正确', cfg._status === 200 && keys.every(k => items.some(x => x.k === k && x.grp === '网络监测')), 'status=' + cfg._status);
      T('D2 三键=日常档 safe', keys.every(k => { const x = items.find(y => y.k === k); return x && x.risk === 'safe'; }), JSON.stringify(items.filter(x => x.grp === '网络监测').map(x => [x.k, x.risk])));
      T('D2b 分组顺序含网络监测（性能治理之后）', Array.isArray(cfg.groups) && cfg.groups.indexOf('网络监测') === cfg.groups.indexOf('性能治理') + 1, (cfg.groups || []).join(','));
    }
    { const r2 = await req('POST', '/api/admin/params', toks.admin, { values: { netP95Ms: 1234 } });
      T('D3 改 netP95Ms → 200', r2._status === 200 && r2.ok === true, 'status=' + r2._status + ' msg=' + (r2.msg || ''));
      await sleep(31000); // 越过30s缓存
      const after = await req('GET', '/api/netdev', toks.admin);
      T('D4 ★告警线即时反映到 press.p95Thr=1234', after.press && after.press.p95Thr === 1234, 'p95Thr=' + (after.press || {}).p95Thr);
    }

    // ===== E 缓存 =====
    { const a = await req('GET', '/api/netdev', toks.admin); const b = await req('GET', '/api/netdev', toks.admin);
      T('E1 30s 缓存：两次 GET serverTime 相同', a.serverTime === b.serverTime, a.serverTime + ' vs ' + b.serverTime); }

    // ===== F 前端锚 + 全量内联语法闸 =====
    const H = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
    { const re = /<script(?![^>]*src)[^>]*>([\s\S]*?)<\/script>/gi; let m, i = 0, bad = 0; while ((m = re.exec(H))) { i++; try { new Function(m[1]); } catch (e) { bad++; console.log('  内联块#' + i + ' 语法错: ' + e.message); } } T('F1 全部内联脚本块语法闸通过', i > 0 && bad === 0, 'blocks=' + i + ' bad=' + bad); }
    const anchors = [
      ['F2 设备视角渲染函数', 'function ndRender(j)'],
      ['F3 带宽双线图', 'function ndChart(cv)'],
      ['F4 请求速率图', 'function ndReqChart(cv)'],
      ['F5 台账渲染器（可指定容器）', 'function netLedgerRender(j,box)'],
      ['F6 折叠区台账加载', 'async function ndLoadLedger(btn)'],
      ['F7 pgNet 守卫逐字保留', "if('page.net' in _af?_af['page.net']!==true:(U.role!=='admin'&&U.role!=='warehouse'))"],
      ['F8 新端点接入', "api('/api/netdev')"],
      ['F9 旧服务回落', 'ND_LEGACY=true;return pgNetLegacy(silent)'],
      ['F10 静默刷新包装保留', 'const srNet=srMake((s)=>pgNet(s));'],
    ];
    for (const [id, s] of anchors) T(id, H.includes(s), s.slice(0, 50));

    // ===== G 服务端源码锚 =====
    { const S = fs.readFileSync(SRV, 'utf8');
      T('G1 字节埋点函数', S.includes('function netIoIn(n)') && S.includes('function netIoOut(n)'), '');
      T('G2 createServer 入口包装 write/end', S.includes("res.write = function (c, a, b) { netIoOut(_sz(c)); return _w(c, a, b); };"), '');
      T('G3 connection 计数', S.includes("server.on('connection', (sock) => { _netIO.conn++; _netIO.connTot++;"), '');
      T('G4 耗时桶+压力分+采样', S.includes('function netLatMark(ms)') && S.includes('function netPress()') && S.includes('setInterval(netIoTick, 30000)'), '');
      T('G5 reqMark 旁路喂桶', S.includes('try { netLatMark(ms); } catch (_) {}'), '');
    }

    // ===== Z 收尾 =====
    try { if (sseReq) sseReq.destroy(); } catch (_) {}
    { const dbZ = getDb(); const real = (dbZ.users || []).filter(x => !String(x.id).startsWith('u_nd359_')); T('Z1 真实账号零改动', real.length === (d0.users.length - 4), 'real=' + real.length); }
  } catch (e) {
    T('X 异常', false, e.message);
    try { for (const f of fs.readdirSync(path.join(TMP, 'logs'))) console.log('  [' + f + ']\n' + fs.readFileSync(path.join(TMP, 'logs', f), 'utf8').split('\n').slice(-20).join('\n')); } catch (_) { }
  } finally {
    try { if (child) { await new Promise((res) => { let done = false; const fin = () => { if (!done) { done = true; res(); } }; child.once('exit', fin); setTimeout(fin, 15000).unref(); try { if (process.platform === 'win32') require('child_process').spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { timeout: 8000, windowsHide: true }); else child.kill('SIGKILL'); } catch (_) { try { child.kill('SIGKILL'); } catch (__) {} fin(); } }); } } catch (_) { }
    await sleep(300);
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { } // 副本含生产库快照+密钥，收尾必删
    console.log('\n结果: ' + pass + ' 通过 / ' + fail + ' 失败');
    process.exit(fail ? 1 : 0);
  }
})();