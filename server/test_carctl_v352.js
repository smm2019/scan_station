// ㊵v352 指挥舱车辆「禁用/启用/清除车辆站点」· 端到端隔离验证
// 背景：用户要求网页指挥舱复刻 RCS 原生调试页两操作。端点形态经假值探针+原生前端 JS 反查定案：
//   禁用/启用 = POST /uds/car/enableCar  multipart FormData{agvId, enable:0|1}
//     ★实测怪癖：query/JSON 形态恒 code=500；且对不存在的 agvId 也回 code=0"操作成功"（不校验存在性）
//     → 服务端必须先核 /uds/car/getCarInfoList 真车列表，防假成功。
//   清站点 = PUT /agv/cleanDisconnectCarSite?agvId=（RCS 自校验存在性；原生页前置"执行任务中无法清除"）
//     → 服务端同款前置（读 getCarListForStatus，executeTaskNo 非空拒清）。
// 证法：起本机假 RCS（记录收到的方法/路径/Content-Type/body）+ 隔离实例（DATA_DIR 副本，rcsConfig.host
//   指向假 RCS，wmasConfig 清空断 WMAS 外连），真 login 拿票后打 /api/rcs/carAct 三新动作 + 旧动作回归。
// 数据安全：生产库只读拷贝、收尾删副本；全程零真实 RCS/WMAS 连接；SELFTEST_NO_LIVE=1。
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const SRC_DB = path.join(__dirname, 'data', 'db.json');
const TMP = path.join(__dirname, 'proof_carctl_v352');
const PORT = 8572, RPORT = 8573;
const UA = 'carctltest-v352';
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };
const sleep = ms => new Promise(r => setTimeout(r, ms));

// ---- 假 RCS：真车 5/6 启用空闲、7 执行任务中、8 已禁用；999999 不存在 ----
const cars = [
  { agvId: 5, carName: 'AGV05', carIp: '10.99.0.5', enable: 1, communicationBreak: false, carState: 'idle', autoMode: true, power: 80 },
  { agvId: 6, carName: 'AGV06', carIp: '10.99.0.6', enable: 1, communicationBreak: false, carState: 'idle', autoMode: true, power: 70 },
  { agvId: 7, carName: 'AGV07', carIp: '10.99.0.7', enable: 1, communicationBreak: false, carState: 'running', autoMode: true, power: 60, executeTaskNo: 'LL-TEST-352' },
  { agvId: 8, carName: 'AGV08', carIp: '10.99.0.8', enable: 0, communicationBreak: false, carState: 'idle', autoMode: true, power: 50 },
];
const hits = []; // {method,url,ctype,body}
const fake = http.createServer((req, res) => {
  let s = ''; req.on('data', d => s += d);
  req.on('end', () => {
    hits.push({ method: req.method, url: req.url, ctype: String(req.headers['content-type'] || ''), body: s });
    const J = (o) => { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(o)); };
    if (req.url === '/login') return J({ code: 0, data: { token: 'FAKETK352' } });
    if (req.url.startsWith('/uds/car/getCarInfoList')) return J({ code: 0, data: JSON.stringify(cars) });
    if (req.url.startsWith('/agv/debug/getCarListForStatus')) return J({ code: 0, data: JSON.stringify(cars.map(c => ({ agvId: c.agvId, carName: c.carName, carIp: c.carIp, enable: c.enable, currentSite: 1807, executeTaskNo: c.executeTaskNo || '' }))) });
    if (req.url.startsWith('/agv/debug/getLockResourceListForStatus')) return J({ code: 0, data: JSON.stringify({ landmarkLocks: { landmarkOwners: {} }, zoneLocks: { zoneList: [] } }) });
    if (req.url.startsWith('/uds/car/enableCar')) {
      if (req.method !== 'POST' || !/multipart\/form-data/.test(String(req.headers['content-type'] || ''))) return J({ code: 500, msg: '服务器内部异常' }); // 复刻实测：非 FormData 恒 500
      const idm = s.match(/name="agvId"\r\n\r\n(\d+)/), enm = s.match(/name="enable"\r\n\r\n([01])/);
      const c = cars.find(x => x.agvId === Number(idm && idm[1]));
      if (c && enm) c.enable = Number(enm[1]);
      return J({ code: 0, msg: '操作成功' }); // 复刻怪癖：不存在 id 也回成功
    }
    if (req.url.startsWith('/agv/cleanDisconnectCarSite')) {
      const id = Number((req.url.match(/agvId=(\d+)/) || [])[1]);
      if (!cars.some(x => x.agvId === id)) return J({ code: 1, msg: '当前车辆(' + id + ')信息不存在，清除掉线车辆的点位失败' });
      return J({ code: 0, msg: '清除成功' });
    }
    if (/^\/agv\/(carToCharge|carToStandby|resetCar|stopAgv|startAgv|relocationAgv)/.test(req.url)) return J({ code: 0, msg: '成功' });
    J({ code: 1, msg: '未知路径 ' + req.url });
  });
});

const req = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body !== undefined ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 20000, headers: Object.assign({ 'User-Agent': UA }, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Type': 'application/json' } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); r0.on('timeout', function () { this.destroy(); reject(new Error('超时 ' + p)); });
  if (data) r0.write(data); r0.end();
});
const getDb = () => JSON.parse(fs.readFileSync(path.join(TMP, 'db.json'), 'utf8'));

(async () => {
  let child = null;
  try {
    fake.listen(RPORT, '127.0.0.1');
    fs.rmSync(TMP, { recursive: true, force: true }); fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    fs.copyFileSync(SRC_DB, path.join(TMP, 'db.json'));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    const d0 = getDb();
    d0.rcsConfig = { host: '127.0.0.1:' + RPORT, account: 'fake', pwd: 'fake' }; // 假 RCS，票据置空走假登录
    d0.rcsToken = ''; d0.rcsTokenExp = 0;
    d0.wmasConfig = { host: '', account: '', pwd: '' }; // 断 WMAS 外连
    d0.agvQueue = []; // 清空队列防调度副作用
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync('CarCtl352', salt, 32).toString('hex');
    d0.sessions = d0.sessions || {};
    const mk = (role, denyCtl) => { const nu = { id: 'u_car352_' + role, username: 'car352' + role, name: '车控测试' + role, role, enabled: true, salt, passHash: hash, createdAt: new Date().toISOString(), mustChangePw: false }; if (denyCtl) nu.deny = { agv_control: true }; d0.users.push(nu); return nu; };
    mk('admin', false); const mat = mk('material', true);
    const TOKA = 'TOK_CAR352_A', TOKM = 'TOK_CAR352_M';
    d0.sessions[TOKA] = { userId: 'u_car352_admin', dev: 'T-CAR352', lastSeen: Date.now() };
    d0.sessions[TOKM] = { userId: mat.id, dev: 'T-CAR352', lastSeen: Date.now() };
    fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(d0));
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1', SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1' }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 60; i++) { await sleep(500); try { const h = await req('GET', '/api/health'); if (h.ok) { up = true; break; } } catch (_) { } }
    T('H0 隔离实例就绪', up, up ? '' : '60×500ms 未探到 /api/health');
    if (!up) throw new Error('实例未起');

    // ===== A 车辆列表透出启用态 =====
    { const j = await req('GET', '/api/rcs/cars', TOKA); const cs = j.cars || [];
      T('A1 cars 下发 4 台且含 en 字段', j.ok === true && cs.length === 4 && cs.every(c => typeof c.en === 'boolean'), 'n=' + cs.length);
      const c8 = cs.find(c => c.id === 8);
      T('A2 已禁用车 en=false 且 online=false（前端据此显示「已禁用」）', c8 && c8.en === false && c8.online === false, JSON.stringify(c8 && { en: c8.en, online: c8.online }));
      const c5 = cs.find(c => c.id === 5);
      T('A3 启用车 en=true 且 online=true', c5 && c5.en === true && c5.online === true, ''); }

    // ===== B 权限闸 =====
    { const r = await req('POST', '/api/rcs/carAct', TOKM, { action: 'disable', id: 5 }); T('B1 deny.agv_control 用户禁用 → 403', r._status === 403 && /AGV车辆控制/.test(String(r.msg || '')), 'status=' + r._status); }
    { const r = await req('POST', '/api/rcs/carAct', null, { action: 'disable', id: 5 }); T('B2 无凭证 → 401/403', r._status === 401 || r._status === 403, 'status=' + r._status); }

    // ===== C 参数校验 =====
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'disable' }); T('C1 禁用缺 id → 400', r._status === 400 && /车辆编号/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 30)); }
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'clearSite', id: 'abc' }); T('C2 清站点 id 非法 → 400', r._status === 400, 'status=' + r._status); }
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'charge' }); T('C3 旧动作缺 ip 仍 400（校验不放松）', r._status === 400 && /车辆IP/.test(String(r.msg || '')), 'status=' + r._status); }
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'bogus', ip: '1.2.3.4' }); T('C4 未知动作 → 400', r._status === 400 && /未知操作/.test(String(r.msg || '')), 'status=' + r._status); }

    // ===== D 禁用：FormData 形态 + 真车核验 =====
    hits.length = 0;
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'disable', id: 5, ip: '10.99.0.5' });
      T('D1 禁用真车 → ok', r._status === 200 && r.ok === true, 'msg=' + String(r.msg || ''));
      const h = hits.find(x => x.url.startsWith('/uds/car/enableCar'));
      T('D2 ★上游=POST multipart FormData{agvId:5,enable:0}（非 query/JSON）', h && h.method === 'POST' && /multipart\/form-data/.test(h.ctype) && /name="agvId"\r\n\r\n5/.test(h.body) && /name="enable"\r\n\r\n0/.test(h.body), h ? h.method + ' ' + h.ctype.slice(0, 40) : '未收到');
      T('D3 禁用后假 RCS 车辆态翻转（幂等生效）', cars.find(c => c.agvId === 5).enable === 0, ''); }
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'disable', id: 999999 }); T('D4 ★不存在 id 禁用被服务端拦下（RCS 假成功怪癖防线）', r._status === 200 && r.ok === false && /不在RCS车辆列表/.test(String(r.msg || '')), 'msg=' + String(r.msg || '')); }
    await sleep(8200); // 过 rcsGetCache 8s TTL，强制真打假 RCS
    { const j = await req('GET', '/api/rcs/cars', TOKA); const c5 = (j.cars || []).find(c => c.id === 5); T('D5 禁用后 cars 反映 en=false 且 online=false', c5 && c5.en === false && c5.online === false, 'en=' + (c5 && c5.en) + ' online=' + (c5 && c5.online)); }

    // ===== E 启用 =====
    hits.length = 0;
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'enable', id: 5 });
      T('E1 启用 → ok 且 FormData enable:1', r.ok === true && (() => { const h = hits.find(x => x.url.startsWith('/uds/car/enableCar')); return h && /name="enable"\r\n\r\n1/.test(h.body); })(), '');
      T('E2 启用后车辆态恢复', cars.find(c => c.agvId === 5).enable === 1, ''); }

    // ===== F 清站点：执行中拦截 + 存在性 =====
    hits.length = 0;
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'clearSite', id: 7 }); T('F1 ★执行任务中清站点被拒（原生页同款前置）', r._status === 200 && r.ok === false && /正在执行任务/.test(String(r.msg || '')), 'msg=' + String(r.msg || ''));
      T('F2 被拒时未打上游清站点端点', !hits.some(x => x.url.startsWith('/agv/cleanDisconnectCarSite')), ''); }
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'clearSite', id: 999999 }); T('F3 不存在 id 清站点被拒', r.ok === false && /不在RCS车辆列表/.test(String(r.msg || '')), 'msg=' + String(r.msg || '')); }
    hits.length = 0;
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'clearSite', id: 6 });
      T('F4 空闲车清站点 → ok', r.ok === true, 'msg=' + String(r.msg || ''));
      const h = hits.find(x => x.url.startsWith('/agv/cleanDisconnectCarSite'));
      T('F5 ★上游=PUT cleanDisconnectCarSite?agvId=6', h && h.method === 'PUT' && /agvId=6/.test(h.url), h ? h.method + ' ' + h.url : '未收到'); }

    // ===== G 旧六动作回归（ip 路径不受影响）=====
    hits.length = 0;
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'charge', ip: '10.99.0.6' });
      const h = hits.find(x => x.url.startsWith('/agv/carToCharge'));
      T('G1 充电仍走 PUT ?ip=（旧形态零回归）', r.ok === true && h && h.method === 'PUT' && /ip=10\.99\.0\.6/.test(h.url), ''); }
    { const r = await req('POST', '/api/rcs/carAct', TOKA, { action: 'reloc', ip: '10.99.0.6' }); T('G2 重定位回归', r.ok === true, ''); }

    // ===== H 源码锚 + 前端语法闸 =====
    const src = fs.readFileSync(SRV, 'utf8');
    T('H1 服务端 rcsForm 组包函数存在', src.includes('function rcsForm(fields)'), '');
    T('H2 enableCar 走 POST+rcsForm（非 query）', src.includes("await rcsReq2('/uds/car/enableCar', 'POST', null, rcsForm({ agvId: String(id), enable: act === 'enable' ? '1' : '0' }))"), '');
    T('H3 清站点前置执行中拦截锚', src.includes("if (me.executeTaskNo) return send(res, 200, { ok: false, msg: '当前车辆正在执行任务，无法清除站点!' });"), '');
    T('H4 存在性核验锚（防 RCS 假成功）', src.includes("if (!Array.isArray(arr) || !arr.some((x) => Number(x.agvId) === id)) return send(res, 200, { ok: false, msg: '车辆 ' + id + ' 不在RCS车辆列表' });"), '');
    const H = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
    { const re = /<script(?![^>]*src)[^>]*>([\s\S]*?)<\/script>/gi; let m, i = 0, bad = 0; while ((m = re.exec(H))) { i++; try { new Function(m[1]); } catch (e) { bad++; console.log('  内联块#' + i + ' 语法错: ' + e.message); } } T('H5 全部内联脚本块语法闸通过', i > 0 && bad === 0, 'blocks=' + i + ' bad=' + bad); }
    T('H6 前端三新按钮渲染锚', H.includes("btn('disable',c.ip,c.name,'⊘禁用','r',c.id)") && H.includes("btn('enable',c.ip,c.name,'✔启用','g',c.id)") && H.includes("btn('clearSite',c.ip,c.name,'🧹清站点','q',c.id)"), '');
    T('H7 禁用态徽标最优先锚', H.includes("const stTxt=(c)=>c.en===false?'已禁用':"), '');
    T('H8 清站点确认含手册关机警示', H.includes('仅在车辆【已关机】时清除') && H.includes('车没关机请先现场【重定位】'), '');
    T('H9 rCarAct 提交带 id', H.includes("body:{action:act,ip,id:id==null?undefined:id}"), '');

    // ===== Z 收尾 =====
    { const dbZ = getDb(); const real = (dbZ.users || []).filter(x => !String(x.id).startsWith('u_car352_')); T('Z1 真实账号零改动', real.length === d0.users.length - 2, 'real=' + real.length); }
  } catch (e) {
    T('X 异常', false, e.message);
    try { for (const f of fs.readdirSync(path.join(TMP, 'logs'))) console.log('  [' + f + ']\n' + fs.readFileSync(path.join(TMP, 'logs', f), 'utf8').split('\n').slice(-20).join('\n')); } catch (_) { }
  } finally {
    try { if (child) { await new Promise((res) => { let done = false; const fin = () => { if (!done) { done = true; res(); } }; child.once('exit', fin); setTimeout(fin, 15000).unref(); try { if (process.platform === 'win32') require('child_process').spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { timeout: 8000, windowsHide: true }); else child.kill('SIGKILL'); } catch (_) { try { child.kill('SIGKILL'); } catch (__) { } fin(); } }); } } catch (_) { }
    await sleep(300);
    try { fake.close(); } catch (_) { }
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { } // 副本含生产库快照+密钥，收尾必删
    console.log('\n结果: ' + pass + ' 通过 / ' + fail + ' 失败');
    process.exit(fail ? 1 : 0);
  }
})();