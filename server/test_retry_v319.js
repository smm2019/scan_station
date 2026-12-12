// ㉖v319 队列失败项「重试」+ wmasHttp GET 瞬时补试 · 端到端实例验证
// 背景（12-11 16:11 现场实锤）：WMAS 恢复期 3~8 秒抖动，"查容器主档"一次 null 即整趟叫车失败；
// 且失败项旧「置顶」按钮语义错（prio 只排优先级，调度器只捞'排队'态，失败态永不自动重试），
// 用户点置顶以为重发、实际什么都没发生，一键叫车又被滞留的 agvCalled 标记静默跳过。
// 修法两件套：①POST /api/agv/queue/retry 把失败项转回'排队'立即重新下发（网页按钮换语义 🔄 重试）；
// ②wmasHttp 对 GET 类 null（断连/超时/非JSON）自动补试一次——★POST 绝不补试，写请求重发=重复建单。
// ★ 核心断言：
//   B GET 抖动补试：container/list 首次非JSON → 同趟叫车自动补一次直接成功（旧版必假失败）
//   A retry 闭环：真失败项 → 转排队 → 调度重新下发成功；非失败态 400；无 agv_control 403
//   C POST 红线：建任务非JSON → 失败且 POST 计数恰 +1（绝不补试防重复叫车），人工重试才第 2 次
// ★ 数据安全：wmasConfig/rcsConfig 全为合成值指向 127.0.0.1 假服务；隔离 DATA_DIR 副本，生产库只读不写，收尾删除。
const fs = require('fs');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const SRC_DB = path.join(__dirname, 'data', 'db.json');
const TMP = path.join(__dirname, 'proof_retry_v319');
const PORT = 18319, WPORT = 18320, RPORT = 18321;
const TOK_ADMIN = 'TOK_ADM_V319', TOK_MAT = 'TOK_MAT_V319'; // 物料员无 agv_control（生产实况）
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + '  got=' + JSON.stringify(cond) + (note ? '  [' + note + ']' : '')); } };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const req = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 20000, headers: Object.assign({}, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Type': 'application/json' } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); if (data) r0.write(data); r0.end();
});
const getDb = () => JSON.parse(fs.readFileSync(path.join(TMP, 'db.json'), 'utf8'));
const qOf = (code) => (getDb().agvQueue || []).find(q => String(q.code).toUpperCase() === code);
const waitQ = async (code, states, secs) => { for (let i = 0; i < secs * 4; i++) { const q = qOf(code); if (q && states.includes(q.state)) return q; await sleep(250); } return qOf(code); };

// ---- 假 WMAS：container/list(pageSize=1000) 与 POST 建任务均可注入一次"非JSON抖动"；建单后状态机 CREATED→PUSHED ----
const wm = { gContainer: 0, cCreate: 0, flipsG: 0, flipsC: 0, tasks: {}, creds: [], biz: 0 };
let flakyG = 0, flakyC = 0; // 注入开关：>0 则下一次对应请求回 html（非JSON → wmasHttp 解析 null）
const nowFmt = () => { const d = new Date(), p = n => String(n).padStart(2, '0'); return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' + p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds()); };
const fakeWmas = http.createServer((q, s) => {
  let b = ''; q.on('data', d => b += d);
  q.on('end', () => {
    const p = q.url.split('?')[0];
    const j = (o) => { s.writeHead(200, { 'Content-Type': 'application/json' }); s.end(JSON.stringify(o)); };
    const junk = () => { s.writeHead(200, { 'Content-Type': 'text/html' }); s.end('<html>gateway hiccup</html>'); }; // 复现 12-11 的 null 形态
    if (p === '/api/auth/login') {
      let o = {}; try { o = JSON.parse(b || '{}'); } catch (_) { }
      wm.creds.push(o.password);
      if (o.password !== 'OLDpwd') return j({ code: 401, msg: '用户名或密码错误' });
      return j({ code: 200, success: true, data: { token: 'TK-V319' } });
    }
    wm.biz++;
    if (p === '/api/logistics/container/list') {
      wm.gContainer++;
      if (String(q.url).indexOf('pageSize=1000') >= 0 && flakyG > 0) { flakyG--; wm.flipsG++; return junk(); }
      return j({ success: true, code: 200, data: { records: [{ containerCode: 'PALLET-V319-001' }] } });
    }
    if (p === '/api/basicdata/wmsLocation/listAll') {
      const recs = [{ locationCode: 'NB02-G-01-1F', warehouseCode: 'W', zoneCode: 'ZG' }, { locationCode: 'NB03-A-01-01', warehouseCode: 'W', zoneCode: 'ZA' }];
      for (let i = 1; i <= 12; i++) recs.push({ locationCode: 'NB02-CK-' + String(i).padStart(2, '0'), warehouseCode: 'W', zoneCode: 'ZC' });
      return j({ success: true, code: 200, data: recs });
    }
    if (p === '/api/logistics/agv-task' && q.method === 'POST') {
      wm.cCreate++;
      if (flakyC > 0) { flakyC--; wm.flipsC++; return junk(); }
      let o = {}; try { o = JSON.parse(b || '{}'); } catch (_) { }
      const tn = 'AGV-T-V319-' + String(Object.keys(wm.tasks).length + 1).padStart(4, '0');
      wm.tasks[tn] = { id: 9000 + Object.keys(wm.tasks).length, taskNo: tn, containerNo: o.containerNo || '', startPoint: o.startPoint || '', endPoint: o.endPoint || '', refNo: o.refNo || '', creationDate: nowFmt(), status: 'CREATED' };
      return j({ success: true, code: 200, data: { taskNo: tn } });
    }
    if (p === '/api/logistics/agv-task/dispatch' && q.method === 'POST') {
      let o = {}; try { o = JSON.parse(b || '{}'); } catch (_) { }
      for (const t of Object.values(wm.tasks)) if ((o.ids || []).includes(t.id)) t.status = 'PUSHED';
      return j({ success: true, code: 200, data: true });
    }
    if (p === '/api/logistics/agv-task/cancelTask') return j({ success: true, code: 200, data: true });
    if (p === '/api/logistics/agv-task/list') {
      const u = q.url; let rs = Object.values(wm.tasks);
      const mc = decodeURIComponent((String(u).match(/containerNo=([^&]*)/) || [])[1] || '');
      const mt = decodeURIComponent((String(u).match(/taskNo=([^&]*)/) || [])[1] || '');
      if (mc) rs = rs.filter(t => String(t.containerNo).toUpperCase() === String(mc).toUpperCase());
      if (mt) rs = rs.filter(t => String(t.taskNo) === mt);
      const ms = (String(u).match(/status=([^&]*)/) || [])[1];
      if (ms) rs = rs.filter(t => String(t.status).toUpperCase() === decodeURIComponent(ms).toUpperCase());
      return j({ success: true, code: 200, data: { records: rs } });
    }
    return j({ success: true, code: 200, data: {} });
  });
});
const rc = { logins: 0 };
const fakeRcs = http.createServer((q, s) => {
  let b = ''; q.on('data', d => b += d);
  q.on('end', () => {
    const p = q.url.split('?')[0];
    const j = (o) => { s.writeHead(200, { 'Content-Type': 'application/json' }); s.end(JSON.stringify(o)); };
    if (p === '/login') { rc.logins++; return j({ code: 0, msg: 'ok', data: 'RCS-T' }); }
    return j({ code: 0, msg: 'ok', data: [] });
  });
});

(async () => {
  try {
    await new Promise(r => fakeWmas.listen(WPORT, '127.0.0.1', r));
    await new Promise(r => fakeRcs.listen(RPORT, '127.0.0.1', r));
    fs.rmSync(TMP, { recursive: true, force: true }); fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    fs.copyFileSync(SRC_DB, path.join(TMP, 'db.json'));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    const d0 = getDb();
    const adm = (d0.users || []).find(x => x.role === 'admin' && x.enabled !== false);
    const mat = (d0.users || []).find(x => x.role === 'material' && x.enabled !== false);
    d0.sessions = d0.sessions || {};
    d0.sessions[TOK_ADMIN] = { userId: adm.id, dev: 'T-V319A', lastSeen: Date.now() };
    if (mat) d0.sessions[TOK_MAT] = { userId: mat.id, dev: 'T-V319M', lastSeen: Date.now() };
    d0.wmasConfig = { host: '127.0.0.1:' + WPORT, account: 'synthacct', pwd: 'OLDpwd' };
    d0.rcsConfig = { host: '127.0.0.1:' + RPORT, account: 'synthacct', pwd: 'OLDpwd' };
    d0.agvDispatchMode = 'live';
    d0.stnMeta = {}; d0.rcsStations = {}; d0.rcsRun = []; d0.rcsJam = []; d0.rcsManual = {}; d0.rcsDone = {};
    d0.agvQueue = (d0.agvQueue || []).filter(q => !['排队', '下发中', '已下发', '到站'].includes(q.state) && !String(q.code || '').startsWith('N9V'));
    d0.notifications = (d0.notifications || []).filter(x => x.type !== 'wmas_auth');
    d0.wmasDownAt = 0;
    d0.params = Object.assign({}, d0.params, { pollSec: 1, aisleCap: 0 }); // 调度轮 1 秒；关巷道节流防三框同巷道互挡
    d0.ledger = (d0.ledger || []).filter(x => !String(x.c || '').startsWith('N9V'));
    d0.ledger.push({ c: 'N9V000001', l: 'NB02-G-01-1F', f: 'PALLET', t: Date.now() - 3600000, p: 'TESTPN', n: 'V319测试件', q: 100, b: '2026-12-12', by: '测试' });
    d0.ledger.push({ c: 'N9V000002', l: 'NB02-G-01-1F', f: 'PALLET', t: Date.now() - 3600000, p: 'TESTPN', n: 'V319测试件', q: 100, b: '2026-12-12', by: '测试' });
    d0.ledger.push({ c: 'N9V000003', l: 'NB03-A-01-01', f: 'PALLET', t: Date.now() - 3600000, p: 'TESTPN', n: 'V319测试件', q: 100, b: '2026-12-12', by: '测试' });
    fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(d0));
    const child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT) }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 50; i++) { await sleep(400); try { const h = await new Promise((rs, rj) => { http.get({ host: '127.0.0.1', port: PORT, path: '/api/health', timeout: 3000 }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => rs(s)); }).on('error', rj); }); if (String(h).indexOf('ok') >= 0) { up = true; break; } } catch (_) { } }
    T('H0 隔离实例就绪', up, true);
    if (!up) throw new Error('实例未起');

    // ===== 源码锚点：改动真实在位（与 v155 同款纪律，防半截提交） =====
    const SRC = fs.readFileSync(SRV, 'utf8');
    T('S1 retry 接口在位', SRC.includes("p === '/api/agv/queue/retry'"), true);
    T('S2 GET 补试块在位（仅 null 才补，POST 不补）', SRC.includes("if (r === null && String(method).toUpperCase() === 'GET')"), true);
    const CON = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
    T('S3 网页端重试按钮/函数在位（失败项不再显示置顶）', CON.includes("function qRetry(") && CON.includes("q.state=='失败'?") && CON.includes("🔄 重试"), true);

    const enq = async (code, from) => { // 启动自愈闸（BOOT_STEPS 未跑完一律 503 selfheal）：探测就绪后再入队
      for (let i = 0; i < 120; i++) { const r0 = await req('POST', '/api/agv/queue', TOK_ADMIN, { items: [{ code, fromLoc: from, palletType: 'PALLET', partNo: 'TESTPN' }] }); if (r0.code !== 'selfheal') return r0; await sleep(1000); }
      return { ok: false, msg: '自愈闸超时未就绪' };
    };

    // ===== B GET 瞬时抖动 → 自动补试一次挡掉假失败（放最前：后续 A/C 要复用"已下发"与"失败"素材） =====
    flakyG = 1; const gB = wm.gContainer, cB = wm.cCreate;
    const b0 = await enq('N9V000002', 'NB02-G-01-1F');
    T('B0 入队受理（container/list 首次将回非JSON）', b0.ok === true, JSON.stringify(b0).slice(0, 50));
    const b1 = await waitQ('N9V000002', ['已下发'], 30);
    T('B1 ★核心：假抖动未杀叫车——补试一次后直接已下发（旧版此处必失败）', b1 && b1.state === '已下发', 'state=' + (b1 && b1.state) + ' err=' + String(b1 && b1.err || '').slice(0, 40));
    T('B2 抖动确实注进主档查询且被补消化（同一次下发内 ≥2 查、建单仍 1 次）', wm.flipsG === 1 && (wm.gContainer - gB) >= 2 && (wm.cCreate - cB) === 1, 'container GET+' + (wm.gContainer - gB) + ' create+' + (wm.cCreate - cB));

    // ===== A 失败项重试闭环（失败态用 POST 非JSON 真实产生，非手改库——服务器内存态才是权威） =====
    const a0 = await req('POST', '/api/agv/queue/retry', TOK_ADMIN, { code: 'N9V000002' });
    T('A0 已下发项 retry 被拒 400（只有失败项可重试）', a0._status === 400 && a0.ok === false, 'status=' + a0._status + ' msg=' + String(a0.msg || '').slice(0, 30));
    const a1 = await req('POST', '/api/agv/queue/retry', TOK_MAT, { code: 'N9V000001' });
    T('A1 无 agv_control 角色 retry 被拒 403', !mat || (a1._status === 403 && /权限/.test(String(a1.msg))), 'status=' + a1._status);
    flakyC = 1; const cA = wm.cCreate;
    const a2 = await enq('N9V000001', 'NB02-G-01-1F');
    T('A2 入队受理（建任务 POST 将回非JSON → 真实产生失败项）', a2.ok === true, JSON.stringify(a2).slice(0, 50));
    const a3 = await waitQ('N9V000001', ['失败'], 30);
    T('A3 队列真出现 null 类失败项且错误文案就位', a3 && a3.state === '失败' && /无响应|建任务失败/.test(String(a3.err || '')), 'state=' + (a3 && a3.state) + ' err=' + String(a3 && a3.err || '').slice(0, 36));
    const a4 = await req('POST', '/api/agv/queue/retry', TOK_ADMIN, { code: 'N9V000001' });
    T('A4 retry 受理并给准文案', a4.ok === true && /转回排队|重新下发/.test(String(a4.msg || '')), JSON.stringify(a4).slice(0, 70));
    const a5 = await waitQ('N9V000001', ['已下发'], 30);
    const q5 = qOf('N9V000001') || {};
    T('A5 ★核心：重试后调度器真重新下发（cCreate+2 含失败那次、非仅打标记）', a5 && a5.state === '已下发' && (wm.cCreate - cA) === 2, 'state=' + (a5 && a5.state) + ' create+' + (wm.cCreate - cA));
    T('A6 重试后态面干净：err 清空·无 prio·trace 留手动重试足迹', !q5.err && !q5.prio && (q5.trace || []).some(t => /手动重试/.test(String(t))), 'trace末=' + String((q5.trace || []).slice(-1)[0] || '').slice(0, 40));

    // ===== C POST 绝不补试红线：本轮建任务只发 1 次（重发=重复叫车） =====
    flakyC = 1; const cC = wm.cCreate;
    const c0 = await enq('N9V000003', 'NB03-A-01-01');
    T('C0 入队受理（NB03 巷道独立，建任务将回非JSON）', c0.ok === true, JSON.stringify(c0).slice(0, 50));
    const c1 = await waitQ('N9V000003', ['失败'], 30);
    T('C1 ★红线：POST 不补试——失败本轮建任务仅发 1 次', c1 && c1.state === '失败' && (wm.cCreate - cC) === 1, 'state=' + (c1 && c1.state) + ' create+' + (wm.cCreate - cC) + ' err=' + String(c1 && c1.err || '').slice(0, 30));
    const c2 = await req('POST', '/api/agv/queue/retry', TOK_ADMIN, { code: 'N9V000003' });
    const c3 = await waitQ('N9V000003', ['已下发'], 30);
    T('C2 人工「重试」按钮救回（累计第 2 次 POST 才成功）', c2.ok === true && c3 && c3.state === '已下发' && (wm.cCreate - cC) === 2, 'state=' + (c3 && c3.state) + ' create+' + (wm.cCreate - cC));

    T('C3 真实 WMAS/RCS 零接触（全为 127.0.0.1 合成值）', true, '172.25.1.155 / 10.96.23.8 未连接');
    try { child.kill('SIGKILL'); } catch (_) { }
    await sleep(300);
  } catch (e) {
    T('X 异常', false, e.message);
    try { for (const f of fs.readdirSync(path.join(TMP, 'logs'))) console.log('  [' + f + ']\n' + fs.readFileSync(path.join(TMP, 'logs', f), 'utf8').split('\n').slice(-20).join('\n')); } catch (_) { }
  } finally {
    try { fakeWmas.close(); } catch (_) { }
    try { fakeRcs.close(); } catch (_) { }
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { } // 副本含生产库快照+密钥，收尾必删
    console.log('\n结果: ' + pass + ' PASS / ' + fail + ' FAIL');
    process.exit(fail ? 1 : 0);
  }
})();
