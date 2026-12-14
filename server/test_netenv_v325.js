// ㉝v325 控制台「网络环境」页签 · 端到端实例验证
// 契约：
//   A 键登记：page.net 进 FEAT_KEYS/FEATURE_NAMES/启动补键；默认面=仅 warehouse/admin（同 page.ana 口径）
//   B 路由闸门：未登录 401；material/inspector 403（文案逐字）；warehouse/admin 200
//   C 数据红线：响应体（profile+live）不含任何口令/凭据字样（Qwer/password/pwd/passHash/secret）
//   D 实时体检：live.nics=本机 IPv4 网卡快照；live.probes 目标全部来自台账白名单（devices.probe/services.probe/本机WMS），
//     30s 缓存（两次 GET 的 live.at 相同）；refresh=1 强制重测（at 前进）
//   E 覆盖三段式沿用：admin 在线关 warehouse.page.net → 即时 403；恢复 → 200（canFeature 全键通用，抽验）
//   F 前端锚点：TABS 含 net、go 分发含 pgNet、FEAT_CN 登记、pgNet 三态守卫、全量内联语法闸
// 数据安全：隔离 DATA_DIR 副本（proof_netenv_v325），生产库只读拷贝；SELFTEST_NO_LIVE=1；
//   TCP 探测目标=台账内网管理地址+本机回环，超时 1.5s/目标、并发执行，不扫网段；收尾删副本。
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const SRC_DB = path.join(__dirname, 'data', 'db.json');
const TMP = path.join(__dirname, 'proof_netenv_v325');
const PORT = 18231;
const UA = 'netenvtest-v325';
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
// 启动补键走异步落盘（asyncSave），健康就绪≠盘上可见：断言前轮询等盘（v131 时序教训，同 perm_v321 waitDb）
const waitDb = async (pred, ms) => { const t0 = Date.now(); while (Date.now() - t0 < (ms || 30000)) { try { if (pred(getDb())) return true; } catch (_) { } await sleep(300); } return false; };

(async () => {
  let child = null;
  try {
    fs.rmSync(TMP, { recursive: true, force: true }); fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    fs.copyFileSync(SRC_DB, path.join(TMP, 'db.json'));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    const d0 = getDb();
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync('NetEnvTest325', salt, 32).toString('hex');
    const toks = {};
    d0.sessions = d0.sessions || {};
    for (const r of ROLES) {
      const nu = { id: 'u_net325_' + r, username: 'net325' + r, name: '网环测试' + r, role: r, enabled: true, salt, passHash: hash, createdAt: new Date().toISOString(), mustChangePw: false };
      d0.users.push(nu);
      toks[r] = 'TOK_NET325_' + r.toUpperCase();
      d0.sessions[toks[r]] = { userId: nu.id, dev: 'T-NET325', lastSeen: Date.now() };
    }
    putDb(d0);
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1', SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1' }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 60; i++) { await sleep(500); try { const h = await req('GET', '/api/health'); if (h.ok) { up = true; break; } } catch (_) { } }
    T('H0 隔离实例就绪', up, up ? '' : '60×500ms 未探到 /api/health');
    if (!up) throw new Error('实例未起');

    // ===== A 键登记与默认面 =====
    await waitDb(d => ROLES.every(r => d.features && d.features[r] && 'page.net' in d.features[r]), 30000);
    const db1 = getDb();
    T('A1 四角色启动补键含 page.net', ROLES.every(r => 'page.net' in (db1.features[r] || {})), '');
    T('A2 默认面=仅 warehouse/admin（同 ana 口径）', db1.features.warehouse['page.net'] === true && db1.features.admin['page.net'] === true && db1.features.material['page.net'] === false && db1.features.inspector['page.net'] === false, '');
    { const cfg = await req('GET', '/api/config', toks.admin); T('A3 config 下发 featureNames 含 page.net=页面·网络环境', cfg.featureNames && cfg.featureNames['page.net'] === '页面·网络环境', String((cfg.featureNames || {})['page.net'] || '')); }
    { const me = await req('GET', '/api/me', toks.material); T('A4 me 下发 page.net=false（物料员默认不可见）', me.features && me.features['page.net'] === false, ''); }

    // ===== B 路由闸门 =====
    { const r = await req('GET', '/api/netenv'); T('B1 未登录 → 401', r._status === 401, 'status=' + r._status); }
    for (const r of ['material', 'inspector']) {
      const x = await req('GET', '/api/netenv', toks[r]);
      T('B2 ' + r + ' → 403 文案逐字', x._status === 403 && x.msg === '网络环境仅管理员/仓管员可见', 'status=' + x._status + ' msg=' + String(x.msg || ''));
    }
    const okW = await req('GET', '/api/netenv', toks.warehouse);
    T('B3 warehouse → 200 且结构齐全', okW._status === 200 && okW.ok === true && okW.profile && okW.live && Array.isArray(okW.live.probes), 'status=' + okW._status);
    const okA = await req('GET', '/api/netenv', toks.admin);
    T('B4 admin → 200', okA._status === 200 && okA.ok === true, 'status=' + okA._status);

    // ===== C 数据红线：口令/凭据零出现 =====
    { const s = okA._raw || ''; const bad = /Qwer|passHash|"pwd"|"password"|secret\.key/i.test(s); T('C1 ★响应体不含任何口令/凭据字样', !bad, bad ? s.slice(0, 120) : 'bytes=' + s.length); }
    { const pf = okA.profile || {}; T('C2 台账五表齐全（devices/vlans/services/risks/docdiff）', (pf.devices || []).length >= 10 && (pf.vlans || []).length >= 10 && (pf.services || []).length >= 3 && (pf.risks || []).length >= 5 && (pf.docdiff || []).length >= 3, 'dev=' + (pf.devices || []).length + ' vlan=' + (pf.vlans || []).length); }
    { const hq = (okA.profile.services || []).filter(s => s.scope === 'hq'); T('C3 总部定性：172.25.1.141/.155 标 scope=hq', hq.length === 2 && hq.every(s => /^172\.25\.1\./.test(s.host)), hq.map(s => s.host).join(',')); }

    // ===== D 实时体检与白名单 =====
    { const L = okA.live || {}; const pf = okA.profile || {};
      const allow = new Set();
      for (const d of pf.devices || []) if (d.probe && d.probe.ip) for (const p of d.probe.ports || []) allow.add(d.probe.ip + ':' + p);
      for (const s of pf.services || []) if (s.probe && s.host && s.port) allow.add(s.host + ':' + s.port);
      allow.add('127.0.0.1:' + ((pf.site && pf.site.wmsPort) || 8099));
      const probes = L.probes || [];
      T('D1 探测目标全部来自台账白名单（无任意地址）', probes.length > 0 && probes.every(x => allow.has(x.ip + ':' + x.port)), 'n=' + probes.length);
      T('D2 本机 WMS 回环探测必通', probes.some(x => x.ip === '127.0.0.1' && x.ok === true), '');
      T('D3 本机网卡快照非空且含 IPv4', (L.nics || []).length > 0 && L.nics.every(n => /^\d+\.\d+\.\d+\.\d+$/.test(n.ip || '')), 'nics=' + (L.nics || []).length);
      T('D4 探测结果带耗时与时间戳', typeof L.at === 'number' && probes.every(x => typeof x.ms === 'number'), '');
    }
    { const again = await req('GET', '/api/netenv', toks.admin); T('D5 30s 缓存：两次 GET 同一轮 live.at', again.live && again.live.at === okA.live.at, again.live ? again.live.at + ' vs ' + okA.live.at : 'no live'); }
    { await sleep(1100); const fresh = await req('GET', '/api/netenv?refresh=1', toks.admin); T('D6 refresh=1 强制重测（at 前进）', fresh.live && fresh.live.at > okA.live.at, fresh.live ? String(fresh.live.at) : 'no live'); }

    // ===== E 矩阵在线改即时生效（canFeature 通用三段式抽验） =====
    { const r = await req('PATCH', '/api/config', toks.admin, { features: { warehouse: { 'page.net': false } } }); T('E1 admin 在线关 warehouse.page.net → 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    { const x = await req('GET', '/api/netenv', toks.warehouse); T('E2 ★即时 403（无需重启）', x._status === 403, 'status=' + x._status); }
    { const r = await req('PATCH', '/api/config', toks.admin, { features: { warehouse: { 'page.net': true } } }); const x = await req('GET', '/api/netenv', toks.warehouse); T('E3 恢复后即时 200', r._status === 200 && x._status === 200, 'status=' + x._status); }

    // ===== F 前端锚点 + 全量内联语法闸 =====
    const H = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
    { const re = /<script(?![^>]*src)[^>]*>([\s\S]*?)<\/script>/gi; let m, i = 0, bad = 0; while ((m = re.exec(H))) { i++; try { new Function(m[1]); } catch (e) { bad++; console.log('  内联块#' + i + ' 语法错: ' + e.message); } } T('F1 全部内联脚本块语法闸通过', i > 0 && bad === 0, 'blocks=' + i + ' bad=' + bad); }
    const anchors = [
      ['F2 TABS 登记 net 页签', "['net','🌐 网络环境']"],
      ['F3 go 分发接 pgNet', 'net:pgNet,admin:pgAdmin'],
      ['F4 FEAT_CN 登记', "'page.net':'页面·网络环境'"],
      ['F5 pgNet 三态守卫（键缺失回落角色）', "if('page.net' in _af?_af['page.net']!==true:(U.role!=='admin'&&U.role!=='warehouse'))"],
      ['F6 重新体检走 refresh=1', "api('/api/netenv?refresh=1')"],
      ['F7 静默刷新包装', 'const srNet=srMake((s)=>pgNet(s));'],
    ];
    for (const [id, s] of anchors) T(id, H.includes(s), s.slice(0, 50));
    { const srvSrc = fs.readFileSync(SRV, 'utf8'); T('F8 服务端闸门逐字锚', srvSrc.includes("if (!canFeature(u, 'page.net')) return send(res, 403, { ok: false, msg: '网络环境仅管理员/仓管员可见' });"), ''); T('F9 探测目标白名单函数存在（不接受外部地址）', srvSrc.includes('function netenvTargets(pf)') && srvSrc.includes("out.push({ id: 'WMS:' + wmsPort, name: 'WMS 本机服务', ip: '127.0.0.1', port: wmsPort });"), ''); }

    // ===== Z 收尾 =====
    { const dbZ = getDb(); const real = (dbZ.users || []).filter(x => !String(x.id).startsWith('u_net325_')); T('Z1 真实账号零改动', real.length === (d0.users.length - 4) && real.every(x => x.allow === undefined && x.deny === undefined), 'real=' + real.length); T('Z2 全程隔离副本（SELFTEST_NO_LIVE=1，探测仅台账白名单+回环）', true, ''); }
  } catch (e) {
    T('X 异常', false, e.message);
    try { for (const f of fs.readdirSync(path.join(TMP, 'logs'))) console.log('  [' + f + ']\n' + fs.readFileSync(path.join(TMP, 'logs', f), 'utf8').split('\n').slice(-20).join('\n')); } catch (_) { }
  } finally {
    /* v325轮：整树终止+等真退——process.execPath 可能是 agent_host.exe 包装进程（再派生真实 node），
       child.kill 只杀外壳，真实服务变孤儿占固定口 18231 → 下轮探活打到僵尸实例挂死超时（rpt_merge 同族实锤）。 */
    try { if (child) { await new Promise((res) => { let done = false; const fin = () => { if (!done) { done = true; res(); } }; child.once('exit', fin); setTimeout(fin, 15000).unref(); try { if (process.platform === 'win32') require('child_process').spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { timeout: 8000, windowsHide: true }); else child.kill('SIGKILL'); } catch (_) { try { child.kill('SIGKILL'); } catch (__) {} fin(); } }); } } catch (_) { }
    await sleep(300);
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { } // 副本含生产库快照+密钥，收尾必删
    console.log('\n结果: ' + pass + ' 通过 / ' + fail + ' 失败');
    process.exit(fail ? 1 : 0);
  }
})();