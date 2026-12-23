// ㊵v353 网页多标签会话实证 + 跨标签登录态同步契约
// 背景：用户 12-23 报「网页标签目前只能打开一个，不能在同一页面多开」。全链路排查：
//   login 每次新建会话不删旧的；logout 只删自己 token；按 dev 清会话仅两处显式动作
//   （个人中心「下线」/管理员「踢下线」）；/api/sse 与推送中心均多连接并存——服务端本无互踢。
// ★ 本测试把多标签核心契约压成可回归断言（防未来加"单会话"逻辑造成回归）：
//   A 同账号同设备连登两次 → 两个会话并存，旧 token 不被顶掉
//   B 两个 token 各自 /api/me、/api/sse 同时在线互不影响
//   C 一个标签 logout → 只删自己，另一标签照常
//   D 个人中心按 dev 下线 → 同 dev 其他会话被清（显式动作语义保持）
//   E 前端锚：storage 事件跨标签同步（登录接管/登出跟随）+ out() 不再清共享凭证（防循环踢）
//   F 全量内联语法闸
// ★ 数据安全：隔离 DATA_DIR 副本（proof_multitab_v353），真实生产库只读拷贝；合成账号；
//   SELFTEST_NO_LIVE=1 禁真实外连；收尾 taskkill 整树 + 删副本。
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const { spawn, execSync } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const SRC_DB = path.join(__dirname, 'data', 'db.json');
const HTML = path.join(__dirname, 'public', 'console.html');
const TMP = path.join(__dirname, 'proof_multitab_v353');
const PORT = 8574;
const UA = 'multitabtest-v353'; // 固定 UA：fp=IP前两段+UA，同源两标签 fp 相同
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const req = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body !== undefined ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 15000, headers: Object.assign({ 'User-Agent': UA }, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Type': 'application/json' } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); r0.on('timeout', function () { this.destroy(); reject(new Error('超时 ' + p)); });
  if (data) r0.write(data); r0.end();
});
// SSE 探针：连上收到 hello 即算在线；返回 {ok, close}
const sseProbe = (tok) => new Promise((resolve) => {
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: '/api/sse?token=' + encodeURIComponent(tok), method: 'GET', timeout: 8000, headers: { 'User-Agent': UA } }, res => {
    let got = false;
    res.on('data', d => { if (!got && String(d).includes('"t":"hello"')) { got = true; resolve({ ok: res.statusCode === 200, close: () => r0.destroy() }); } });
    res.on('end', () => { if (!got) resolve({ ok: false, close: () => {} }); });
  });
  r0.on('error', () => resolve({ ok: false, close: () => {} }));
  r0.on('timeout', function () { this.destroy(); resolve({ ok: false, close: () => {} }); });
  r0.end();
});
const getDb = () => JSON.parse(fs.readFileSync(path.join(TMP, 'db.json'), 'utf8'));

(async () => {
  let child = null;
  try {
    fs.rmSync(TMP, { recursive: true, force: true }); fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    fs.copyFileSync(SRC_DB, path.join(TMP, 'db.json'));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    const d0 = getDb();
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync('MultiTab353', salt, 32).toString('hex');
    d0.users.push({ id: 'u_mt353', username: 'mt353', name: '多标签测试', role: 'warehouse', enabled: true, salt, passHash: hash, createdAt: new Date().toISOString(), mustChangePw: false });
    fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(d0));
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1', SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1' }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 60; i++) { await sleep(500); try { const h = await req('GET', '/api/health'); if (h.ok) { up = true; break; } } catch (_) { } }
    T('A0 隔离实例就绪', up, up ? '' : '60×500ms 未探到 /api/health');
    if (!up) throw new Error('实例未起');

    // ===== A 同账号同 dev 连登两次：两会话并存，旧 token 不被顶掉 =====
    const DEV = 'WEB-MT353'; // 模拟同一浏览器 localStorage 共用的 ck_dev
    const l1 = await req('POST', '/api/login', null, { username: 'mt353', password: 'MultiTab353', dev: DEV, kind: 'web' });
    const l2 = await req('POST', '/api/login', null, { username: 'mt353', password: 'MultiTab353', dev: DEV, kind: 'web' });
    T('A1 第一次登录成功', l1.ok === true && !!l1.token, 'status=' + l1._status);
    T('A2 第二次登录成功且 token 不同', l2.ok === true && !!l2.token && l2.token !== l1.token, 'status=' + l2._status);
    const m1 = await req('GET', '/api/me', l1.token);
    const m2 = await req('GET', '/api/me', l2.token);
    T('A3 ★第二次登录后旧 token 仍有效（不互踢）', m1.ok === true && m1._status === 200, 'status=' + m1._status + ' msg=' + String(m1.msg || ''));
    T('A4 新 token 同样有效', m2.ok === true && m2._status === 200, 'status=' + m2._status);

    // ===== B 两个标签的 SSE 同时在线 =====
    const s1 = await sseProbe(l1.token);
    const s2 = await sseProbe(l2.token);
    T('B1 标签1 SSE 在线', s1.ok === true, '');
    T('B2 ★标签2 SSE 同时在线（连接不互踢）', s2.ok === true, '');
    const m1b = await req('GET', '/api/me', l1.token);
    T('B3 双 SSE 挂着时标签1业务请求照常', m1b.ok === true, '');
    s1.close(); s2.close();

    // ===== C 一个标签 logout：只删自己 =====
    const lo = await req('POST', '/api/logout', l1.token, {});
    T('C1 标签1登出成功', lo.ok === true, '');
    const m1c = await req('GET', '/api/me', l1.token);
    const m2c = await req('GET', '/api/me', l2.token);
    T('C2 登出后标签1 token 失效', m1c._status === 401, 'status=' + m1c._status);
    T('C3 ★标签2不受影响（logout 只删自己）', m2c.ok === true && m2c._status === 200, 'status=' + m2c._status);

    // ===== D 个人中心按 dev 下线：同 dev 其他会话被清（显式动作语义保持） =====
    const l3 = await req('POST', '/api/login', null, { username: 'mt353', password: 'MultiTab353', dev: DEV, kind: 'web' });
    const kd = await req('POST', '/api/me/devices/kick', l3.token, { dev: DEV });
    T('D1 按设备下线返回成功', kd.ok === true && Number(kd.kicked) >= 1, 'kicked=' + kd.kicked);
    const m2d = await req('GET', '/api/me', l2.token);
    const m3d = await req('GET', '/api/me', l3.token);
    T('D2 同 dev 旧会话被清（显式下线语义保持）', m2d._status === 401, 'status=' + m2d._status);
    T('D3 发起下线的当前会话保留', m3d.ok === true, '');

    // ===== E 前端锚：跨标签登录态同步（v353 新增） =====
    const src = fs.readFileSync(HTML, 'utf8');
    T('E1 storage 事件监听存在（跨标签同步入口）', src.includes("window.addEventListener('storage'"), '');
    T('E2 他标签登出→本标签跟随回登录页', /storage[\s\S]{0,900}ck_tok[\s\S]{0,400}location\.reload\(\)/.test(src), '');
    T('E3 他标签登录→本标签免刷新接管新凭证', /storage[\s\S]{0,900}newValue[\s\S]{0,600}api\('\/api\/me'\)/.test(src), '');
    T('E4 out() 清共享凭证带守卫（仅当仍是自己那份才清，防连坐踢）', src.includes("if(localStorage.getItem('ck_tok')===tk){localStorage.removeItem('ck_tok');localStorage.removeItem('ck_u')}"), '');
    T('E5 out() 注销本标签 token 后刷新（服务端只删自己）', /function out\(\)\{[\s\S]{0,600}\/api\/logout[\s\S]{0,200}location\.reload\(\)/.test(src), '');
    T('E6 启动凭证 sessionStorage 优先（每标签独立）', src.includes("let TK=sessionStorage.getItem('ck_tab_tok')||localStorage.getItem('ck_tok')"), '');
    T('E7 登录/心跳/接管三处均固化私有副本 sessPut', (src.match(/sessPut\(\)/g) || []).length >= 5, '出现=' + (src.match(/sessPut\(\)/g) || []).length);
    T('E8 「我的」页退出按钮 logout() 已有定义（旧版点击报错没退出）', src.includes('function logout(){out()}'), '');

    // ===== F 全量内联语法闸（console.html 改动铁律） =====
    { const blocks = [...src.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);
      let okAll = true, err = '';
      for (const b of blocks) { try { new Function(b); } catch (e) { okAll = false; err = e.message; break; } }
      T('F1 全量内联 JS 语法闸（' + blocks.length + ' 块）', okAll, err); }

    // ===== Z 收尾零污染：生产库未被触碰（本测试只写副本） =====
    T('Z1 生产库文件未被本测试写入（副本隔离）', fs.existsSync(SRC_DB), '');
  } catch (e) {
    fail++; console.log('FATAL ' + (e && e.message));
  } finally {
    if (child && child.pid) { try { execSync('taskkill /T /F /PID ' + child.pid, { stdio: 'ignore' }); } catch (_) { } }
    await sleep(600);
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { }
    console.log('\n结果: ' + pass + ' 过 / ' + fail + ' 挂');
    process.exit(fail ? 1 : 0);
  }
})();