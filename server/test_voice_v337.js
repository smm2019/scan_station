// ㊱v337 语音通知「谁干了什么」· 单元 + 静态锚 + 端到端实例验证
// 需求（12-19 用户）：语音通知精简为"谁干了什么"——新领料单读"张金飞下了领料单"，
// 急料单读"张金飞下了急料领料单"。方案=服务端在 notify() 诞生点提炼 voiceLine（≤24字人话，
// 单号/零件号/明细不进语音），随通知下发 voice 字段；PDA 优先朗读，旧包/未匹配类型回退端上精简。
// 顺手修真缺陷：keyOf 缺 'req_rush' → 急料通知被语音白名单当"未订阅"跳过（最该响的反而不响）。
// ★ 数据安全：隔离 DATA_DIR 合成精简库（不拷生产账本）；SELFTEST_NO_LIVE=1 保险丝；收尾删隔离目录。
const fs = require('fs');
const path = require('path');
const http = require('http');
const vm = require('vm');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const TMP = path.join(__dirname, 'proof_voice_v337');
const PORT = 18193;
const TOK_MAT = 'TOK_MAT_V337', TOK_WH = 'TOK_WH_V337';
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };
const EQ = (id, got, want) => T(id, got === want, 'got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want));
const sleep = ms => new Promise(r => setTimeout(r, ms));
const reqJson = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 20000, headers: Object.assign({ 'Content-Type': 'application/json' }, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Length': Buffer.byteLength(data) } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 160) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); if (data) r0.write(data); r0.end();
});

let child = null;
(async () => {
  try {
    // ===== A 单元：vm 按标记对抽取 voiceLine（标记被改/函数被删则此处红）=====
    const srvSrc = fs.readFileSync(SRV, 'utf8');
    const mB = srvSrc.indexOf('// ㊱v337-VOICE-BEGIN'), mE = srvSrc.indexOf('// ㊱v337-VOICE-END');
    T('A0 源码标记对在位（提炼函数未被移除/改名）', mB > 0 && mE > mB);
    const ctx = { db: { requisitions: [{ id: 'rq1', byName: '张金飞', rush: false }, { id: 'rq2', byName: '张金飞', rush: true }] }, RegExp, String, Number, console };
    vm.createContext(ctx);
    vm.runInContext(srvSrc.slice(mB, mE) + '\nthis.__vl = voiceLine;', ctx, { filename: 'v337_block.js' });
    const vl = (ty, tx, rid) => ctx.__vl(ty, tx, rid);
    // 用户点名句式（逐字）
    EQ('A1 新领料单=谁下了领料单', vl('req_new', '张金飞 提交了领料单 LL20261219001：8894086418×10', 'rq1'), '张金飞下了领料单');
    EQ('A2 急料单=谁下了急料领料单', vl('req_rush', '🔥急料｜张金飞 提交了领料单 LL20261219002：8894086418×10\n请优先接单（AGV 已按急料插队）', 'rq2'), '张金飞下了急料领料单');
    EQ('A3 单据rush标志兜底（文案无急料字样也加急）', vl('req_new', '张金飞 提交了领料单 LL20261219003：x', 'rq2'), '张金飞下了急料领料单');
    EQ('A4 指定备料带指向', vl('req_new', '🔥急料｜张金飞 指定你备料：领料单 LL01：x（30分钟内未接单将放开给全部仓管）', 'rq2'), '张金飞下了急料领料单，指定你备料');
    EQ('A5 急料挂起催办', vl('req_rush', '⏰ 急料单 LL01（张金飞）已挂 10 分钟无人接单，请优先处理', 'rq2'), '急料单无人接单，请优先处理');
    EQ('A6 接单=谁接单备料了', vl('req_accept', '你的领料单 LL01 已由 李仓管 接单备料', 'rq1'), '李仓管接单备料了');
    EQ('A7 备齐=谁标记备齐请签收', vl('req_ready', '领料单 LL01 已被 李仓管 标记备齐（注意：1 行未发齐，原因：x），请确认收货', 'rq1'), '李仓管标记备齐，请签收');
    EQ('A8 备好待签收（无人名）', vl('req_ready', '你的领料单 LL01 已备好待签收，请确认收货', 'rq1'), '领料单备好了，请签收');
    EQ('A9 零发料不误读成备好', vl('req_ready', '你的领料单 LL01 0 发料空转（若系重复提交请直接取消本单），请核对处理', 'rq1'), '领料单零发料，请核对');
    EQ('A10 急货入库提醒不误读成备好', vl('req_ready', '📦 急货入库提醒：领料单 LL01（张金飞）所缺零件 X 尚缺约 5 件，刚有货上账（王五 登记），可安排领用', 'rq1'), '你缺的零件到货了，可安排领用');
    EQ('A11 签收=谁签收了领料单', vl('req_done', '张金飞 已签收领料单 LL01', 'rq1'), '张金飞签收了领料单');
    EQ('A12 取消=谁取消了领料单', vl('req_cancel', '张金飞 取消了领料单 LL01', 'rq1'), '张金飞取消了领料单');
    EQ('A13 关闭语义保留', vl('req_cancel', '张金飞 关闭了领料单 LL01（2 框已退回货架）', 'rq1'), '张金飞关闭了领料单');
    EQ('A14 拒绝=谁拒绝了你的单', vl('req_reject', '你的领料单 LL01 被 李仓管 拒绝：原因x', 'rq1'), '李仓管拒绝了你的领料单');
    EQ('A15 催备料', vl('req_urge', '⏰ 张金飞 催备料：领料单 LL01', 'rq1'), '张金飞催备料了');
    EQ('A16 催接单', vl('req_urge', '⏰ 张金飞 催接单：领料单 LL01（备注）', 'rq1'), '张金飞催接单了');
    EQ('A17 转派给谁', vl('req_reassign', '你的领料单 LL01 已由管理员从 王五 转派给 赵六', 'rq1'), '领料单转派给赵六了');
    EQ('A18 被指定单被人接（防白备料）', vl('req_reassign', '📢 你被指定的领料单 LL01 已由 李仓管 接单，请勿再备料', 'rq1'), '李仓管接了你被指定的单');
    EQ('A19 退回继续备料', vl('req_flow', '你的领料单 LL01 被 管理员 退回继续备料：备注，暂缓签收', 'rq1'), '管理员退回了单，继续备料');
    EQ('A20 预约到齐自动开单', vl('watch_in', '✅ 预约达成：零件 X 到料 3/3 框，已为你开领料单 LL01（30 件）', 'rq1'), '预约到齐，已自动开领料单');
    EQ('A21 不够数先开单', vl('watch_in', '✅ 不够数先开单：零件 X 到料 2/3 框，已为你开领料单 LL01（20 件）', 'rq1'), '预约到料，已先开领料单');
    EQ('A22 预约逾期', vl('watch_in', '⏰ 预约逾期：零件 X 超期望日 12-19 仍未到齐（1/3 框）。可调整期望日', ''), '预约逾期未到齐，请处理');
    EQ('A23 断料带零件号', vl('stock_out', '⚠️ 断料预警：零件 8894086418 在架已清零（张三 操作后），请安排补货', ''), '零件8894086418断料了，请补货');
    EQ('A24 车辆告警带车名（㊶v356 字母转中文谐音：AGV不再被词典读成"诶记微"）', vl('car_alarm', '🚨 AGV07 车辆告警：急停（持续超15分钟，非瞬时抖动）', ''), '诶记维07车辆告警，请查看');
    EQ('A25 WMAS掉线（㊶v356 谐音）', vl('car_alarm', '⚠️ WMAS 调度服务探活失败（mom-logistics 可能掉线）：叫车/容器主档将不可用', ''), '达布溜艾姆诶艾丝调度掉线，叫车不可用');
    EQ('A26 检验协助=谁请求', vl('inspect', '🤝 检验协助请求：张三 申请下架 CODE1（零件x）于 NB01，请协助', ''), '张三请求检验协助');
    EQ('A27 缺料反馈=谁反馈（真实tip格式）', vl('shortage', '🧯 缺料反馈：8894086418 垫片（张三：产线急用）', ''), '张三反馈了缺料');
    EQ('A28 账实自检', vl('ghost_out', '👻 账实自检：CODE1（NB01）MES 已出库但本地账本仍显示在架——请核对', ''), '账实自检发现异常，请核对');
    EQ('A29 到站催扫（急）', vl('req_arrive', '⏰ 🔥急料到站催扫：框 C1 已到站台 A16 超5分钟未扫码发料（领料单 LL01），请尽快清台', 'rq2'), '急料框到站超时，请快扫码');
    EQ('A30 未匹配类型回退空串', vl('sys_status', '任意文案', ''), '');
    EQ('A31 空文案不抛异常', vl('req_new', '', ''), '新领料单待接单');
    T('A32 全部输出≤24字且只含可朗读字符', ['req_new', 'req_rush', 'req_accept', 'req_ready', 'req_done', 'req_cancel', 'req_reject', 'req_urge', 'req_reassign', 'req_flow', 'req_arrive', 'watch_in', 'stock_out', 'ghost_out', 'car_alarm', 'inspect', 'shortage', 'freeze_out'].every(ty => { const s = vl(ty, '🔥急料｜张金飞 提交了领料单 LL01：8894086418×10（张三：备注）已由 李仓管 接单备料 已签收 取消了 关闭了 被 拒绝 催备料 转派给 赵六 退回继续备料 到站催扫 预约达成 已为你开领料单 零件 X 在架已清零 账实自检 车辆告警 检验协助请求 申请下架 缺料反馈：X（张三） 触发逾期签收冻结', 'rq2'); return s.length <= 24 && /^[一-龥A-Za-z0-9，。]*$/.test(s); }));

    EQ('A33 ㊶v356 PDA拦截上报谐音（PDA→批迪诶）', vl('sys_err', 'PDA拦截上报：x', ''), '批迪诶有拦截上报，请查看');
    T('A34 ㊶v356 全部输出不再含拉丁字母（旧语音包也读对）', ['car_alarm', 'wmas_auth', 'sys_err'].every(ty => !/[A-Za-z]/.test(vl(ty, '🚨 AGV07 车辆告警：x WMAS 调度服务探活失败 PDA拦截上报', ''))));

    // ===== B 静态锚：挂点/端上优先/回退保留/急料映射/版本253 =====
    T('B1 notify落库带voice字段', srvSrc.includes("const vl = voiceLine(type, text, reqId);") && srvSrc.includes("read: false, voice: vl }"));
    T('B2 SSE与推送中心转发同带voice', srvSrc.includes("reqId: reqId || '', voice: vl });") && srvSrc.includes("read: false, voice: vl }); // ㉖v291"));
    T('B3 聚合/限流合并清空voice防失真', srvSrc.includes("db.notifications[idx].voice = '';") && srvSrc.includes("newest.voice = '';"));
    const dart = fs.readFileSync(path.join(__dirname, '..', 'lib', 'main.dart'), 'utf8');
    T('B4 PDA优先朗读服务端voice短句', dart.includes('final vl = (m["voice"] ?? "").toString().trim();') && dart.includes('if (vl.isNotEmpty) {') && dart.includes('await NotifyService.speak(line)'));
    T('B5 旧回退保留（briefVoice+标题拼接不删）', dart.includes('NotifyService.briefVoice(') && dart.includes("line = '$title，$body';"));
    const nsvc = fs.readFileSync(path.join(__dirname, '..', 'lib', 'notify_service.dart'), 'utf8');
    T('B6 keyOf补req_rush（急料不再被白名单跳过）', nsvc.includes("'req_new' || 'req_rush' || 'req_timeout' || 'req_reassign' => _kNew"));
    T('B7 briefVoice回退函数仍在位', nsvc.includes('static String briefVoice('));
    const pub = fs.readFileSync(path.join(__dirname, '..', 'pubspec.yaml'), 'utf8');
    const upd = fs.readFileSync(path.join(__dirname, '..', 'lib', 'update_page.dart'), 'utf8');
    T('B8 版本265三处同步（pubspec/localBuild/防回退锚）', pub.includes('version: 1.0.0+265') && upd.includes('static const localBuild = 265;') && fs.readFileSync(path.join(__dirname, 'test_req_chips_v296.js'), 'utf8').includes("version: 1.0.0+265")); // ㊵v355-v359c 随升版265同步（发料档案+语音谐音+归因+异常日志+网络环境+多页签根治出包）

    // ===== C 端到端：隔离实例（合成精简库）=====
    fs.mkdirSync(TMP, { recursive: true });
    const db0 = {
      users: [
        { id: 'u_mat', username: 'v337mat', name: '张金飞', role: 'material', enabled: true, pwHash: 'x' },
        { id: 'u_wh', username: 'v337wh', name: '李仓管', role: 'warehouse', enabled: true, pwHash: 'x' },
        { id: 'u_adm', username: 'v337adm', name: '测试管理员', role: 'admin', enabled: true, pwHash: 'x' }
      ],
      sessions: { [TOK_MAT]: { userId: 'u_mat', dev: 'T-V337M', lastSeen: Date.now() }, [TOK_WH]: { userId: 'u_wh', dev: 'T-V337W', lastSeen: Date.now() } },
      features: {}, ledger: [], scanlog: [], outbound: [], agvQueue: [], notifications: [], ops: [], params: {}, requisitions: [],
      wmasConfig: { host: '' }, rcsConfig: { host: '' }, agvDispatchMode: 'dry'
    };
    fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(db0));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    // 端口预检：被占=上一轮残留实例还活着（Windows 下 kill 只杀外壳、服务进程可能存活）——
    // 新实例 bind 失败后 fetch 会打到旧实例的旧内存库，产生 throttle/找不到通知等假象。明确报错不硬跑。
    const portBusy = await new Promise(r => { const s = require('net').connect(PORT, '127.0.0.1'); s.on('connect', () => { s.destroy(); r(true); }); s.on('error', () => r(false)); });
    if (portBusy) throw new Error('端口 ' + PORT + ' 被占用：请先清理残留测试实例再跑（netstat -ano | findstr ' + PORT + '）');
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1', DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1' }), stdio: 'ignore' }); // NO_SHGATE=既有测试豁免（v292）：探活白名单放行≠自愈完成，业务口须等ready或豁免
    let up = false;
    for (let i = 0; i < 50; i++) { await sleep(400); try { const h = await reqJson('GET', '/api/health', null, null); if (h && h.ok !== undefined) { up = true; break; } } catch (_) { } }
    T('C0 隔离实例就绪', up);
    if (!up) throw new Error('实例未起');
    const whNotifs = async () => (await reqJson('GET', '/api/notifications', TOK_WH, null)).notifications || [];
    const matNotifs = async () => (await reqJson('GET', '/api/notifications', TOK_MAT, null)).notifications || [];
    // C1 普通单：仓管收到 req_new，voice=张金飞下了领料单
    const r1 = await reqJson('POST', '/api/requisitions', TOK_MAT, { items: [{ partNo: 'TESTPN001', qty: 10 }] });
    T('C1a 普通单创建成功', r1.ok === true && r1.req && r1.req.id, JSON.stringify(r1).slice(0, 140));
    let wn = await whNotifs();
    let n1 = wn.find(n => n.type === 'req_new' && n.reqId === (r1.req || {}).id);
    T('C1b 仓管通知带voice=张金飞下了领料单', !!n1 && n1.voice === '张金飞下了领料单', JSON.stringify(n1 || {}).slice(0, 160));
    T('C1c 通知原文不变（单号明细仍在text，消息中心不受影响）', !!n1 && String(n1.text).includes('提交了领料单') && String(n1.text).includes('TESTPN001'));
    // C2 急料单：voice=张金飞下了急料领料单（type=req_rush）
    const r2 = await reqJson('POST', '/api/requisitions', TOK_MAT, { rush: true, items: [{ partNo: 'TESTPN002', qty: 5 }] });
    T('C2a 急料单创建成功', r2.ok === true && r2.req && r2.req.rush === true, JSON.stringify(r2).slice(0, 140));
    wn = await whNotifs();
    const n2 = wn.find(n => n.type === 'req_rush' && n.reqId === (r2.req || {}).id);
    T('C2b 急料通知voice=张金飞下了急料领料单', !!n2 && n2.voice === '张金飞下了急料领料单', JSON.stringify(n2 || {}).slice(0, 160));
    // C3 接单：物料员收到 req_accept，voice=李仓管接单备料了
    const a1 = await reqJson('POST', '/api/requisitions/' + r1.req.id + '/accept', TOK_WH, {});
    T('C3a 接单成功', a1.ok === true, JSON.stringify(a1).slice(0, 140));
    let mn = await matNotifs();
    const n3 = mn.find(n => n.type === 'req_accept' && n.reqId === r1.req.id);
    T('C3b 物料员通知voice=李仓管接单备料了', !!n3 && n3.voice === '李仓管接单备料了', JSON.stringify(n3 || {}).slice(0, 160));
    // C4 历史/未读接口同带voice（网页铃铛与消息中心口径一致）
    const hist = (await reqJson('GET', '/api/notifications/history?limit=30', TOK_WH, null)).notifications || [];
    const h1 = hist.find(n => n.reqId === r1.req.id && n.type === 'req_new');
    T('C4a history带voice', !!h1 && h1.voice === '张金飞下了领料单');
    const un = await reqJson('GET', '/api/notifications/unread', TOK_WH, null);
    const u1 = (un.notifications || []).find(n => n.reqId === r1.req.id && n.type === 'req_new');
    T('C4b unread带voice', !!u1 && u1.voice === '张金飞下了领料单');
    // C5 落库口径：所有通知 voice 字段存在（string），无 undefined。
    //    账本防抖延迟落盘（saveDebounceMs 默认120ms+异步写）：读盘前等落定，防读早了误红
    await sleep(1500);
    const dbNow = JSON.parse(fs.readFileSync(path.join(TMP, 'db.json'), 'utf8'));
    T('C5 落库通知全部带voice字符串字段（旧数据无此字段也不崩）', (dbNow.notifications || []).length > 0 && dbNow.notifications.every(n => typeof n.voice === 'string'), 'n=' + (dbNow.notifications || []).length);

    console.log('\n===== v337 语音「谁干了什么」 实例证明 ' + pass + '/' + (pass + fail) + ' 通过 =====');
  } catch (e) {
    fail++; console.log('FAIL 异常中断  ' + (e && e.stack || e));
  } finally {
    // Windows 实锤：spawn 经执行外壳时 child.kill() 只杀外壳、node 服务进程存活占端口 →
    // 下一轮误连旧实例。用 taskkill /T 杀整棵进程树（只杀本测试自启的树，不碰其他进程）。
    try { if (child && child.pid) require('child_process').execSync('taskkill /PID ' + child.pid + ' /T /F', { stdio: 'ignore' }); } catch (_) { try { if (child) child.kill(); } catch (_) { } }
    await sleep(800);
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { }
    process.exit(fail ? 1 : 0);
  }
})();