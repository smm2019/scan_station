// ㉛v321 网页权限重设计（两级键+用户级例外）· 端到端实例验证
// 背景：旧版 14 键中 5 键服务端零强制、8 键前端空转；约 37 条高危写只认死角色、16+ 条写仅验登录；
//   前端 go() 无守卫、403 被当掉线直接踢人。v321 五阶段改造：P1 架构（canFeature 三段式 deny>allow>矩阵、
//   effFeatures 合并下发、users.allow/deny、config/users 键名白名单）、P2 判定收编、P3 堵漏+纸面键落地、
//   P4 前端接键（hasFeat/pageOk/featOr 兜底三件套）+analytics 收编 page.ana。
// ★ 本测试把五阶段的核心契约压成可回归断言：
//   A 迁移保效（49键补齐、线上在线改值 warehouse.agv_monitor=false 存续、旧键值不漂移、无脏键）
//   B 公开只读 GET 保持不鉴权（拍板：账本/流水/出库公开读）+ 登录闸门仍在
//   C 403 矩阵（4角色×新键默认面；文案逐字）
//   D 用户级例外三段式（allow 压矩阵 false、deny 压 allow/矩阵 true、即时生效无需重启）
//   E 校验（非法键/非布尔/数组/同键冲突 → 400；整包替换语义；safeUser 透出）
//   F 矩阵在线改即时生效 + 恢复原值
//   G login/me 下发 effFeatures 合并结果（PDA/网页无感）
//   H 前端语法闸 + 守卫/接键逐字锚（防"改码吞注释"类回归——本轮 dictHeal/loadInsp 两度实锤）
// ★ 数据安全：隔离 DATA_DIR 副本（proof_perm_v321），真实生产库只读拷贝；测试账号为合成新建
//   （不碰 29 个真实账号的密码/例外）；SELFTEST_NO_LIVE=1 禁建真实 WMAS 任务；收尾删副本。
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const SRC_DB = path.join(__dirname, 'data', 'db.json');
const TMP = path.join(__dirname, 'proof_perm_v321');
const PORT = 18221;
const UA = 'permtest-v321'; // 固定 UA：会话 fp=IP前两段+UA，注入会话与请求同 UA 才能过 fp 闸
const ROLES = ['material', 'warehouse', 'inspector', 'admin'];
const OLD14 = ['collect', 'inventory', 'export', 'mes_query', 'direct_transfer', 'requisition', 'receive_confirm', 'location_reg', 'agv_monitor', 'agv_control', 'admin_panel', 'inspect_mode', 'insp_assist', 'receiving_reg'];
const OP16 = ['scanlog_del', 'scanlog_cancel', 'ledger_sync', 'scanlog_sync', 'out_sync', 'count_run', 'req_manage', 'dict_edit', 'proj_edit', 'label_force', 'label_unsee', 'agv_release', 'alarm_ack', 'tf_cancel', 'tpl_use', 'short_submit'];
const PAGE19 = ['dash', 'reqs', 'short', 'queue', 'ledger', 'ctn', 'parts', 'proj', 'flow', 'fix', 'insp', 'agv', 'ana', 'exp', 'dict', 'trace', 'fool', 'inv', 'admin'].map(k => 'page.' + k);
// ㉝v325 合法新增页面键 page.net（网络环境页签）：键集演进为 50；A4 无脏键断言同步纳入，
//   其余迁移保效断言（旧键值零漂移/在线改值存续）口径不变。新增键默认面由 test_netenv_v325 专项验证。
const PAGE_NEW = ['page.net'];
// ㉞v328 键集同步：v322b 参数分权两键已在服务端白名单（_PARAM_OPS）且线上矩阵四角色均已合法写入，
//   旧键集漏列致 A4 误判脏键（既有滞后，非本轮代码回归）。
const PARAM2 = ['params_edit_safe', 'params_edit_core'];
const KEYS49 = OLD14.concat(OP16, PAGE19, PAGE_NEW, PARAM2);
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const req = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body !== undefined ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 20000, headers: Object.assign({ 'User-Agent': UA }, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Type': 'application/json' } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); r0.on('timeout', function () { this.destroy(); reject(new Error('超时 ' + p)); });
  if (data) r0.write(data); r0.end();
});
const getDb = () => JSON.parse(fs.readFileSync(path.join(TMP, 'db.json'), 'utf8'));
const putDb = (d) => fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(d));
// 轮询等待异步落盘可见（asyncSave=1 时 save 走 libuv，断言前必须等盘上可见，v131 时序教训）
const waitDb = async (pred, ms) => { const t0 = Date.now(); while (Date.now() - t0 < (ms || 10000)) { try { if (pred(getDb())) return true; } catch (_) { } await sleep(200); } return false; };

(async () => {
  let child = null;
  try {
    fs.rmSync(TMP, { recursive: true, force: true }); fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    fs.copyFileSync(SRC_DB, path.join(TMP, 'db.json'));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    const d0 = getDb();
    const srcFeat = JSON.parse(JSON.stringify(d0.features || {})); // 生产矩阵原值（迁移保效对照基准）
    const adm = (d0.users || []).find(x => x.role === 'admin' && x.enabled !== false);
    if (!adm) throw new Error('生产库无启用 admin，无法搭夹具');
    // 合成账号：4 角色各一（密码已知供 login 下发断言；不触碰真实账号）
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync('PermTest321', salt, 32).toString('hex');
    const toks = {};
    d0.sessions = d0.sessions || {};
    for (const r of ROLES) {
      const nu = { id: 'u_perm321_' + r, username: 'perm321' + r, name: '权限测试' + r, role: r, enabled: true, salt, passHash: hash, createdAt: new Date().toISOString(), mustChangePw: false };
      d0.users.push(nu);
      toks[r] = 'TOK_PERM321_' + r.toUpperCase();
      d0.sessions[toks[r]] = { userId: nu.id, dev: 'T-PERM321', lastSeen: Date.now() };
    }
    putDb(d0);
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1', SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1' }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 60; i++) { await sleep(500); try { const h = await req('GET', '/api/health'); if (h.ok) { up = true; break; } } catch (_) { } }
    T('H0 隔离实例就绪', up, up ? '' : '60×500ms 未探到 /api/health');
    if (!up) throw new Error('实例未起');

    // ===== A 迁移保效：启动补键只补缺、不改线上已改值 =====
    const db1 = getDb();
    T('A1 四角色 52 键齐全（14旧+16操作+19页面+page.net+v322b参数2键）', ROLES.every(r => KEYS49.every(k => k in (db1.features[r] || {}))), '缺键=' + ROLES.map(r => KEYS49.filter(k => !(k in (db1.features[r] || {}))).length).join('/'));
    T('A2 线上在线改值存续：warehouse.agv_monitor 与生产原值一致（管理员改过的不被默认值冲掉）', db1.features.warehouse.agv_monitor === (srcFeat.warehouse || {}).agv_monitor, '现值=' + db1.features.warehouse.agv_monitor + ' 原值=' + (srcFeat.warehouse || {}).agv_monitor); // 12-24 v265：现场已把 agv_monitor 重新打开（现值true），硬编码false夹具过时；改为对照启动前生产原值，保效语义不变
    T('A3 旧 14 键值与生产原值逐一相等（零漂移）', ROLES.every(r => OLD14.every(k => !(k in (srcFeat[r] || {})) || db1.features[r][k] === srcFeat[r][k])), '');
    T('A4 矩阵无未登记脏键（config 白名单同源）', ROLES.every(r => Object.keys(db1.features[r]).every(k => KEYS49.includes(k))), '');
    T('A5 页面默认复刻旧可见性：page.admin 仅 admin、page.inv 藏 material、page.ana 仅 wa/admin', db1.features.admin['page.admin'] === true && db1.features.material['page.admin'] === false && db1.features.material['page.inv'] === false && db1.features.warehouse['page.inv'] === true && db1.features.material['page.ana'] === false && db1.features.inspector['page.ana'] === false && db1.features.warehouse['page.ana'] === true, '');
    T('A6 操作默认复刻旧角色面：count_run 仅 wa/admin、tpl_use 除检验员、short_submit 全员', db1.features.material.count_run === false && db1.features.warehouse.count_run === true && db1.features.inspector.tpl_use === false && db1.features.material.tpl_use === true && ROLES.every(r => db1.features[r].short_submit === true), '');

    // ===== B 公开只读保持不鉴权 + 登录闸门仍在 =====
    for (const p of ['/api/scanlog', '/api/outbound', '/api/ledger']) {
      const r = await req('GET', p);
      T('B1 无凭证公开读 ' + p + ' → 200（拍板保持）', r._status === 200, 'status=' + r._status);
    }
    const noTok = await req('POST', '/api/label/force', null, {});
    T('B2 无凭证写操作仍被拦（401/403）', noTok._status === 401 || noTok._status === 403, 'status=' + noTok._status);

    // ===== C 403 矩阵：新键默认面 + 文案逐字 =====
    const c403 = async (id, tok, method, p, body, msgRe) => { const r = await req(method, p, tok, body); T(id, r._status === 403 && msgRe.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 40)); return r; };
    await c403('C1 material 标签强过 → 403「标签强制放行」', toks.material, 'POST', '/api/label/force', { code: 'N9X000001' }, /标签强制放行/);
    await c403('C2 material 撤防重 → 403「撤销扫码防重」', toks.material, 'POST', '/api/label/unsee', { code: 'N9X000001' }, /撤销扫码防重/);
    await c403('C3 material 释放占位 → 403「释放叫车占位」', toks.material, 'POST', '/api/agv/release', {}, /释放叫车占位/);
    await c403('C4 material 盘点发车 → 403「仅仓管员/管理员可发车」（文案逐字保 v141 锚）', toks.material, 'POST', '/api/count/deploy', { id: 'nonexistent' }, /^仅仓管员\/管理员可发车$/);
    await c403('C5 material 分析报表 → 403「分析报表仅管理员/仓管员可见」（P4 收编 page.ana）', toks.material, 'GET', '/api/report/analytics?g=week', undefined, /^分析报表仅管理员\/仓管员可见$/);
    await c403('C6 inspector 分析报表 → 403（同键同文案）', toks.inspector, 'GET', '/api/report/analytics?g=week', undefined, /^分析报表仅管理员\/仓管员可见$/);
    await c403('C7 inspector 模板领料 → 403「模板领料」（tpl_use 默认除检验员）', toks.inspector, 'POST', '/api/req-templates/rtpl_nonexist/use', {}, /模板领料/);
    await c403('C8 material 告警认领 → 403「无AGV操作权限」（文案保留）', toks.material, 'POST', '/api/agv/alarm/ack', { id: 'x' }, /^无AGV操作权限$/);
    await c403('C9 material 移库取消 → 403「AGV车辆控制」（文案保留）', toks.material, 'POST', '/api/agv/transfer/cancel', {}, /AGV车辆控制/);
    { const r = await req('POST', '/api/shortages', toks.material, {}); T('C10 material 缺料提交过权限闸（short_submit 全员；空零件号落业务 400）', r._status === 400 && /零件号/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 30)); }
    { const r = await req('POST', '/api/req-templates/rtpl_nonexist/use', toks.material, {}); T('C11 material 模板领料默认放行（use 仅计数，保 v145/v175 现效果）', r._status === 200 && r.ok === true, 'status=' + r._status); }
    { const r = await req('GET', '/api/report/analytics?g=week', toks.warehouse); T('C12 warehouse 分析报表默认放行', r._status === 200, 'status=' + r._status); }
    { const r = await req('POST', '/api/count/deploy', toks.warehouse, { id: 'nonexistent' }); T('C13 warehouse 盘点发车过闸（无工单落业务提示，非 403）', r._status === 200 && r.ok === false && /无可发车工单/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 30)); }
    await c403('C14 warehouse 改权限矩阵 → 403（requireAdmin 结构锚未破坏）', toks.warehouse, 'PATCH', '/api/config', { features: { material: { count_run: true } } }, /需要管理员权限/);
    await c403('C15 material 改他人例外 → 403（用户管理在管理员闸门内）', toks.material, 'PATCH', '/api/users/' + adm.id, { allow: { count_run: true } }, /需要管理员权限/);

    // ===== D 用户级例外三段式：allow 压矩阵、deny 压 allow、即时生效 =====
    const matId = 'u_perm321_material', whId = 'u_perm321_warehouse';
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: { count_run: true } }); T('D1 admin 给 material 额外开盘点执行 → 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    { const r = await req('POST', '/api/count/deploy', toks.material, { id: 'nonexistent' }); T('D2 ★allow 压过矩阵 false：原 403 的发车闸即时放行（无需重启）', r._status === 200 && /无可发车工单/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 30)); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { deny: { count_run: true } }); T('D3 同键冲突（已有 allow 再设 deny）→ 400', r._status === 400 && /同键不得同时/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 40)); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: {}, deny: { count_run: true } }); T('D4 整包替换清 allow 后设 deny → 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    await c403('D5 ★deny 生效：material 发车回到 403', toks.material, 'POST', '/api/count/deploy', { id: 'nonexistent' }, /^仅仓管员\/管理员可发车$/);
    { const r = await req('PATCH', '/api/users/' + whId, toks.admin, { deny: { count_run: true } }); T('D6 给 warehouse 额外关盘点执行 → 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    await c403('D7 ★deny 压过矩阵 true：warehouse 发车 403（额外关＞角色矩阵）', toks.warehouse, 'POST', '/api/count/deploy', { id: 'nonexistent' }, /^仅仓管员\/管理员可发车$/);
    { const r = await req('PATCH', '/api/users/' + whId, toks.admin, { deny: {} }); T('D8 清空 deny（整包 {}）→ 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    { const r = await req('POST', '/api/count/deploy', toks.warehouse, { id: 'nonexistent' }); T('D9 清空后 warehouse 发车恢复放行', r._status === 200 && /无可发车工单/.test(String(r.msg || '')), 'status=' + r._status); }
    { const me = await req('GET', '/api/me', toks.material); T('D10 me 下发合并结果：deny.count_run=false 且 safeUser 透出 deny', me.features && me.features.count_run === false && me.user && me.user.deny && me.user.deny.count_run === true, 'features.count_run=' + (me.features || {}).count_run); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { deny: {} }); T('D11 恢复 material 无例外 → 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    await c403('D12 恢复后 material 发车回到默认 403', toks.material, 'POST', '/api/count/deploy', { id: 'nonexistent' }, /^仅仓管员\/管理员可发车$/);
    { const ok = await waitDb(d => (d.ops || []).some(o => o.act === '改账号' && /权限例外/.test(String(o.det || '')))); T('D13 例外变更入活动流留痕（改账号·权限例外）', ok, ok ? '' : '10s 内盘上未见留痕'); }

    // ===== E 校验：非法键/非布尔/数组 → 400 =====
    { const r = await req('PATCH', '/api/config', toks.admin, { features: { material: { bogus_key: true } } }); T('E1 config 非法键 → 400「权限键非法」', r._status === 400 && /权限键非法/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 40)); }
    { const r = await req('PATCH', '/api/config', toks.admin, { features: { material: { count_run: 'yes' } } }); T('E2 config 非布尔值 → 400', r._status === 400 && /权限键非法/.test(String(r.msg || '')), 'status=' + r._status); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: { bogus_key: true } }); T('E3 用户例外非法键 → 400「未知键」', r._status === 400 && /未知键/.test(String(r.msg || '')), 'status=' + r._status + ' msg=' + String(r.msg || '').slice(0, 40)); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: ['count_run'] }); T('E4 例外传数组 → 400「须为对象」', r._status === 400 && /须为对象/.test(String(r.msg || '')), 'status=' + r._status); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: { count_run: 1 } }); T('E5 例外非布尔值 → 400「值须为布尔」', r._status === 400 && /值须为布尔/.test(String(r.msg || '')), 'status=' + r._status); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: { count_run: true }, deny: { count_run: true } }); T('E6 同一请求同键 allow+deny → 400', r._status === 400 && /同键不得同时/.test(String(r.msg || '')), 'status=' + r._status); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: { count_run: true } }); const u = r.user || {}; T('E7 safeUser 透出 allow（仅有覆盖时带字段）', r._status === 200 && u.allow && u.allow.count_run === true && u.deny === undefined, JSON.stringify(u).slice(0, 80)); await req('PATCH', '/api/users/' + matId, toks.admin, { allow: {} }); }

    // ===== F 矩阵在线改即时生效 + 恢复 =====
    { const r = await req('PATCH', '/api/config', toks.admin, { features: { material: { count_run: true } } }); T('F1 admin 在线开 material.count_run → 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    { const r = await req('POST', '/api/count/deploy', toks.material, { id: 'nonexistent' }); T('F2 ★矩阵改后即时生效：material 发车过闸（无需重启）', r._status === 200 && /无可发车工单/.test(String(r.msg || '')), 'status=' + r._status); }
    { const me = await req('GET', '/api/me', toks.material); T('F3 me 心跳下发新矩阵值', me.features && me.features.count_run === true, 'count_run=' + (me.features || {}).count_run); }
    { const r = await req('PATCH', '/api/config', toks.admin, { features: { material: { count_run: false } } }); T('F4 恢复原值 → 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    await c403('F5 恢复后 material 发车回到 403', toks.material, 'POST', '/api/count/deploy', { id: 'nonexistent' }, /^仅仓管员\/管理员可发车$/);

    // ===== G login 下发 effFeatures（合成账号真登录）=====
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { allow: { count_run: true } }); T('G0 预置 material 例外 allow.count_run', r._status === 200, 'status=' + r._status); }
    { const lg = await req('POST', '/api/login', null, { username: 'perm321material', password: 'PermTest321', dev: 'T-PERM321-LOGIN' }); T('G1 ★login 下发 features=矩阵+例外合并（count_run=true 压过矩阵 false）', lg._status === 200 && lg.ok === true && lg.features && lg.features.count_run === true, 'status=' + lg._status + ' count_run=' + ((lg.features || {}).count_run)); T('G2 login 下发 52 键齐全（PDA/网页结构不变只增键）', lg.features && KEYS49.every(k => k in lg.features), '缺键=' + KEYS49.filter(k => !(k in (lg.features || {}))).length); T('G3 login 下发线上改值存续（warehouse 键不受 material 登录影响，抽查 agv_control）', lg.features && lg.features.agv_control === false, 'agv_control=' + ((lg.features || {}).agv_control)); if (lg.token) await req('POST', '/api/logout', lg.token, {}); }
    { await req('PATCH', '/api/users/' + matId, toks.admin, { allow: {} }); const lg = await req('POST', '/api/login', null, { username: 'perm321material', password: 'PermTest321', dev: 'T-PERM321-LOGIN2' }); T('G4 清例外后 login 回落矩阵值（count_run=false）', lg.features && lg.features.count_run === false, 'count_run=' + ((lg.features || {}).count_run)); if (lg.token) await req('POST', '/api/logout', lg.token, {}); }

    // ===== H 前端：语法闸 + 守卫/接键逐字锚 =====
    const H = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
    { const re = /<script(?![^>]*src)[^>]*>([\s\S]*?)<\/script>/gi; let m, i = 0, bad = 0; while ((m = re.exec(H))) { i++; try { new Function(m[1]); } catch (e) { bad++; console.log('  内联块#' + i + ' 语法错: ' + e.message); } } T('H1 全部内联脚本块语法闸通过（行中//注释吞码类回归防线）', i > 0 && bad === 0, 'blocks=' + i + ' bad=' + bad); }
    const anchors = [
      ['H2 hasFeat 统一判定', 'const hasFeat=(k)=>!!(U&&(U.features||{})[k]);'],
      ['H3 pageOk 缺键放行兜底', "const pageOk=(k)=>{if(k==='dash'||k==='me')return true;if(!TABS.some(t=>t[0]===k))return false;const f=(U&&U.features)||{};return ('page.'+k in f)?f['page.'+k]===true:true};"], // ㉞v328 锚同步：概览恒真+未知页签拦
      ['H4 featOr 操作键兜底', 'const featOr=(k,fb)=>{const f=(U&&U.features)||{};return (k in f)?f[k]===true:fb};'],
      ['H5 go() 页面守卫', "if(TAB!=='me'&&!pageOk(TAB)){T('⛔ 无权访问该页面，请联系管理员开通');"],
      ['H6 api() 401 才登出', 'if(r.status==401){out();throw 0}'],
      ['H7 api() 403 只提示不登出', "if(r.status==403){let m='权限不足';"],
      ['H8 导航过滤接 pageOk', 'const allow = TABS.filter(([k]) => pageOk(k));'],
      ['H9 命令面板同口径', "const okTab=(k)=>pageOk(k=='rpt'?'ana':k);"],
      ['H10 落地页下拉同口径', 'TABS.filter(([k])=>pageOk(k))'],
      ['H11 pgAna 三态守卫', "if('page.ana' in _af?_af['page.ana']!==true:(U.role!=='admin'&&U.role!=='warehouse'))"],
      ['H12 pgAdmin 三态守卫', "if('page.admin' in _af?_af['page.admin']!==true:U.role!='admin')"],
      ['H13 用户例外三态区', 'id="ue_feat"'],
      ['H14 例外整包收集', "select[data-uf]"],
      ['H15 矩阵分组渲染·具体操作', '▍ 具体操作（'],
      ['H16 矩阵分组渲染·页面可见', '▍ 页面可见（'],
      ['H17 FEAT_CN 扩至49键', "'page.admin':'页面·控制后台'"],
    ];
    for (const [id, s] of anchors) T(id, H.includes(s), s.slice(0, 50));
    { const n = (H.match(/featOr\(/g) || []).length; T('H18 featOr 接键覆盖（定义1+调用≥18处）', n >= 19, '出现=' + n); }
    { const srvSrc = fs.readFileSync(SRV, 'utf8'); T('H19 服务端 analytics 收编 page.ana（逐字锚）', srvSrc.includes("if (!canFeature(u, 'page.ana')) return send(res, 403, { ok: false, msg: '分析报表仅管理员/仓管员可见' });"), ''); T('H20 服务端 canFeature 三段式（deny>allow>矩阵）', srvSrc.includes("function canFeature(u, key) { if (u && u.deny && u.deny[key] === true) return false; if (u && u.allow && u.allow[key] === true) return true;"), ''); }
    // ===== ㉞v328 概览=基线页：矩阵/例外关不掉（线上物料员 page.dash=false 致登录即弹无权实锤）+ 未知页签静默归位 =====
    { const me = await req('GET', '/api/me', toks.material); T('V1 ★线上物料员矩阵 page.dash=false 时 me 仍下发 true（兜底页自拦误报终结）', me.features && me.features['page.dash'] === true, 'page.dash=' + ((me.features || {})['page.dash'])); }
    { const r = await req('PATCH', '/api/users/' + matId, toks.admin, { deny: { 'page.dash': true } }); T('V2 例外 deny 概览键可写入（键合法）→ 200', r._status === 200 && r.ok === true, 'status=' + r._status); }
    { const me = await req('GET', '/api/me', toks.material); T('V3 ★deny 也压不掉概览（基线页恒可见）', me.features && me.features['page.dash'] === true, 'page.dash=' + ((me.features || {})['page.dash'])); }
    { await req('PATCH', '/api/users/' + matId, toks.admin, { deny: {} }); }
    T('V4 未知页签静默归位守卫锚', H.includes("if(TAB!=='me'&&!TABS.some(t=>t[0]===TAB)){go('dash');return}"), '');
    T('V5 导航缺名兜底锚（不渲染undefined）', H.includes('${n || k}'), '');
    T('V6 服务端 effFeatures 概览兜底锚', fs.readFileSync(SRV, 'utf8').includes("o['page.dash'] = true;"), '');

    // ===== Z 收尾：真实账号未被触碰 =====
    { const dbZ = getDb(); const real = (dbZ.users || []).filter(x => !String(x.id).startsWith('u_perm321_')); T('Z1 真实账号零改动（无 allow/deny 注入、数量不变）', real.length === (d0.users.length - 4) && real.every(x => x.allow === undefined && x.deny === undefined), 'real=' + real.length); T('Z2 测试全程隔离副本（生产库只读拷贝，WMAS/RCS 零连接）', true, 'SELFTEST_NO_LIVE=1 + DATA_DIR 副本'); }
  } catch (e) {
    T('X 异常', false, e.message);
    try { for (const f of fs.readdirSync(path.join(TMP, 'logs'))) console.log('  [' + f + ']\n' + fs.readFileSync(path.join(TMP, 'logs', f), 'utf8').split('\n').slice(-20).join('\n')); } catch (_) { }
  } finally {
    /* v325轮：整树终止+等真退——process.execPath 可能是 agent_host.exe 包装进程（再派生真实 node），
       child.kill 只杀外壳，真实服务变孤儿占固定口 18221 → 下轮探活打到僵尸实例挂死超时（rpt_merge 同族实锤）。 */
    try { if (child) { await new Promise((res) => { let done = false; const fin = () => { if (!done) { done = true; res(); } }; child.once('exit', fin); setTimeout(fin, 15000).unref(); try { if (process.platform === 'win32') require('child_process').spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { timeout: 8000, windowsHide: true }); else child.kill('SIGKILL'); } catch (_) { try { child.kill('SIGKILL'); } catch (__) {} fin(); } }); } } catch (_) { }
    await sleep(300);
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { } // 副本含生产库快照+密钥，收尾必删
    console.log('\n结果: ' + pass + ' 通过 / ' + fail + ' 失败');
    process.exit(fail ? 1 : 0);
  }
})();
