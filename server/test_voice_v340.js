// ㊱v340 离线语音三修 · 静态锚 + 端到端实例验证
// 需求（12-21 用户）：①有时仍降为数字语音；②语音通知对象要推送对；③「单」读成第四声（应第一声）。
// 修法：默认引擎换 matcha（词典拼音+jieba，「单」dan1 由词典定调；piper espeak 实测 lexicon 无效）；
//   ttsAvailable 收紧须显式确认中文+setLanguage==1；crashGuard 连续第2次才停用+24小时自动放开；
//   matcha 未装时旧 piper 兜底发声不掉数字拼播，同时后台补装；speak 入口 toLowerCase 防大写缩写
//   OOV（matcha 词典键区分大小写，OOV 整句失败甚至原生 Segfault——node 实测 exit 139）。
// 通知对象：服务端 voiceLine/接收人路由 v337 已核对无误（A/C 组门禁），本文件不重复，跑 v337 佐证。
// ★ 数据安全：隔离 DATA_DIR 合成精简库（不拷生产账本）；SELFTEST_NO_LIVE=1 保险丝；收尾删隔离目录。
const fs = require('fs');
const path = require('path');
const http = require('http');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const TMP = path.join(__dirname, 'proof_voice_v340');
const PORT = 18194;
const TOK_WH = 'TOK_WH_V340';
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };
const EQ = (id, got, want) => T(id, got === want, 'got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want));
const sleep = ms => new Promise(r => setTimeout(r, ms));
const reqJson = (method, p, tok, body) => new Promise((resolve, reject) => {
  const data = body ? JSON.stringify(body) : null;
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 20000, headers: Object.assign({ 'Content-Type': 'application/json' }, tok ? { Authorization: 'Bearer ' + tok } : {}, data ? { 'Content-Length': Buffer.byteLength(data) } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 160) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); if (data) r0.write(data); r0.end();
});
const reqBuf = (p, tok) => new Promise((resolve, reject) => {
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method: 'GET', timeout: 20000, headers: tok ? { Authorization: 'Bearer ' + tok } : {} }, res => { const cs = []; res.on('data', d => cs.push(d)); res.on('end', () => resolve({ status: res.statusCode, ctype: res.headers['content-type'] || '', buf: Buffer.concat(cs) })); });
  r0.on('error', reject); r0.end();
});

let child = null;
(async () => {
  try {
    const srvSrc = fs.readFileSync(SRV, 'utf8');
    // ===== A 静态锚：服务端 matcha 分发端点（独立路径，旧端点不动）=====
    T('A1 matcha info 端点在位', srvSrc.includes("p === '/api/tts/info/matcha'") && srvSrc.includes("path.join(DATA_DIR, 'app', 'tts-model-matcha.zip')"));
    T('A2 matcha model 下载端点在位', srvSrc.includes("p === '/api/tts/model/matcha'"));
    T('A3 未放置文案（端上据此提示）', srvSrc.includes('服务器未放置标准女声语音包'));
    T('A4 旧 piper/kokoro 端点未动', srvSrc.includes("p === '/api/tts/info'") && srvSrc.includes("p === '/api/tts/model'") && srvSrc.includes("p === '/api/tts/info/kokoro'") && srvSrc.includes("p === '/api/tts/model/kokoro'"));
    T('A5 v337 voiceLine 标记对仍在位（通知对象链路不回归）', srvSrc.includes('// ㊱v337-VOICE-BEGIN') && srvSrc.includes('// ㊱v337-VOICE-END'));

    // ===== B 静态锚：端上引擎改造 =====
    const auth = fs.readFileSync(path.join(__dirname, '..', 'lib', 'app_auth.dart'), 'utf8');
    T('B1 端上 matcha 信息接口', auth.includes('ttsModelInfoMatcha()') && auth.includes('"/api/tts/info/matcha"'));
    const ns = fs.readFileSync(path.join(__dirname, '..', 'lib', 'notify_service.dart'), 'utf8');
    T('B2 speak 入口统一小写（防词典大写 OOV→整句失败/原生崩溃）', ns.includes('text = text.toLowerCase();'));
    T('B3 系统TTS判定收紧（显式中文+setLanguage==1）', ns.includes("zhOk = (await _tts.isLanguageAvailable('zh-CN')) == true;") && ns.includes("final r = await _tts.setLanguage('zh-CN');") && ns.includes('ok = r == 1;'));
    T('B4 matcha 目录与单档音色', ns.includes("static const _dirMatcha = 'tts_model_matcha';") && ns.includes("{'id': 'matcha', 'name': '标准女声（默认）'}"));
    T('B5 过渡兜底：matcha 未装旧 piper 继续出声', ns.includes('static Future<String> _engineVid() async {') && ns.includes("if (isMatcha(vid) && await installed('piper')) return 'piper';"));
    T('B6 matcha 引擎配置（词典+声码器+jieba 目录）', ns.includes('sherpa.OfflineTtsMatchaModelConfig(') && ns.includes("acousticModel: '$d/model-steps-3.int8.onnx'") && ns.includes("vocoder: '$d/vocos-22khz-univ.int8.onnx'") && ns.includes("dictDir: '$d/dict')"));
    T('B7 数字/日期/电话折读规则（㊱v348 kokoro 试验档接 *-zh.fst）', ns.includes("ruleFsts: matcha") && ns.includes("'$d/number.fst,$d/date.fst,$d/phone.fst'") && ns.includes("'$d/number-zh.fst,$d/date-zh.fst,$d/phone-zh.fst'"));
    T('B8 装包五文件硬校验（防半包怪调）', ns.includes("File('$d/model-steps-3.int8.onnx').existsSync()") && ns.includes("File('$d/vocos-22khz-univ.int8.onnx').existsSync()") && ns.includes("File('$d/lexicon.txt').existsSync()") && ns.includes("Directory('$d/dict').existsSync()"));
    T('B9 崩溃保护：连续第2次才停用+记停用时刻', ns.includes("static const _kCrashN = 'vp_crash_n';") && ns.includes("static const _kDisAt = 'vp_dis_at';") && ns.includes('if (n >= 2) {') && ns.includes('await sp.setInt(_kDisAt, DateTime.now().millisecondsSinceEpoch);'));
    T('B10 停用满24小时自动放开+清计数', ns.includes('DateTime.now().millisecondsSinceEpoch - at > 24 * 3600 * 1000') && ns.includes("LocalLog.op('语音包自动恢复'"));
    T('B11 成功建引擎清崩溃计数（偶发残留不累积）', ns.includes('if ((sp.getInt(_kCrashN) ?? 0) != 0) await sp.setInt(_kCrashN, 0);'));
    T('B12 手动重新启用清零计数/时刻', ns.includes('await sp.setInt(_kCrashN, 0); // ㊱v340 手动重新启用=清零崩溃计数') && ns.includes('await sp.remove(_kDisAt);'));
    T('B13 旧 piper 包就位后异步清理', ns.includes('static void _cleanupOldPiper()') && ns.includes('if (matcha && !legacyPack) _cleanupOldPiper();'));
    T('B14 下载走 matcha 独立端点与包名', ns.includes('await AuthApi.ttsModelInfoMatcha()') && ns.includes("matcha && !legacyPack ? '/matcha' : ''") && ns.includes("matcha && !legacyPack ? 'tts-model-matcha' : 'tts-model'"));
    T('B15 过渡期旧 piper 发声同时后台补装 matcha（㊱v348 kokoro 试验档除外）', ns.includes('if (!isMatcha(vid) && !isKokoro(vid)) {') && ns.includes('_maybeAutoDownload(); // ㊱v340 过渡期旧 piper 发声：后台补装 matcha'));
    T('B16 老音色一律迁移 matcha（㊱v348 v1.1 试验档放行）', ns.includes("if (v != 'matcha' && !isV348Kokoro(v)) {") && ns.includes("await sp.setString(_voiceKey, 'matcha');"));
    const dart = fs.readFileSync(path.join(__dirname, '..', 'lib', 'main.dart'), 'utf8');
    T('B17 设置页已装判定与播报口径一致（过渡期旧包算已装）', dart.includes('final installed = await VoicePack.ready();'));
    T('B18 设置页文案：125MB+24小时自动恢复+声调词典（㊱v347 官方包）', dart.includes('约125MB') && dart.includes('24小时后自动恢复') && dart.includes('声调按词典修正'));
    T('B19 ㊱v341 旧版无时刻停用标记一次性放开（升级不永久数字拼播）', ns.includes('if (sp.getBool(_flagPiper) == true && (sp.getInt(_kDisAt) ?? 0) == 0) {') && ns.includes("LocalLog.op('语音包自动恢复', '旧版崩溃保护无停用时刻"));
    T('B20 ㊱v341 旧服务404回退旧包端点（过渡保真人音）', ns.includes('if (matcha && info["_status"] == 404) {') && ns.includes('legacyPack = true;'));
    T('B21 ㊱v341 回退包解到 piper 目录且不清旧包', ns.includes("_dirOf(legacyPack ? 'piper' : vid)") && ns.includes('if (matcha && !legacyPack) _cleanupOldPiper();'));
    T('B22 ㊱v341 下载失败文案区分网络/未放包/待升级', ns.includes('无法连接服务器，请检查局域网后重试') && ns.includes('服务器未放置语音包，请联系管理员放置后重试') && ns.includes('服务端程序待升级且未放置旧语音包'));
    // ㊱v343 空/全OOV文本原生崩溃硬闸（12-22 同版引擎实测：空串/纯空白/℃±×…/--- → Segfault 3221225477）
    T('B23 ㊱v343 speak 空文本硬闸（trim+isEmpty 拦下不进原生）', ns.includes('text = text.trim();') && ns.includes('if (text.isEmpty || !RegExp(r\'[\\u4e00-\\u9fa5A-Za-z0-9]\').hasMatch(text)) {'));
    T('B24 ㊱v343 硬闸位于引擎加载与哨兵之前（拦下不留哨兵不建引擎）', (() => { const g = ns.indexOf('if (text.isEmpty || !RegExp'); const e = ns.indexOf('if (!await _ensureEngine())', g); const s = ns.indexOf('sent.writeAsStringSync', g); return g > 0 && e > g && s > g; })());
    T('B25 ㊱v343 硬闸在 VoicePack.speak 内（所有播报路径共用），外层 toLowerCase 保留', (() => { const at = ns.indexOf('static Future<bool> speak(String text) async {', ns.indexOf('class VoicePack')); const seg = ns.slice(at, at + 900); return at > 0 && seg.includes('text = text.trim();') && ns.includes('text = text.toLowerCase();'); })());
    // ㊱v344 下载后仍数字拼播根治（12-22 现场：停用标记不清+杀进程哨兵假阳性）
    T('B26 ㊱v344 下载成功清停用标记（换包=显式修复，新包从零重试）', ns.includes('if (await disabled(vid)) {') && ns.includes('await setDisabled(false, vid);') && ns.includes("LocalLog.op('语音包自动恢复', '语音包重新下载成功，崩溃保护停用标记已清除，离线语音恢复')"));
    T('B27 ㊱v344 哨兵新鲜度窗（>10分钟残留按杀进程/断电不计崩溃）', ns.includes('var fresh = true;') && ns.includes('DateTime.now().difference(t) > const Duration(minutes: 10)') && ns.includes('if (!fresh) {'));
    T('B28 ㊱v344 重新启用重置播放器错误态', ns.includes('_vpBroken = false; // ㊱v344 重新启用一并重置播放器错误态，下次播报干净重建'));
    T('B29 ㊱v344 设置页停用态可见一键恢复按钮', dart.includes("future: VoicePack.disabled(),") && dart.includes("const Text('重新启用',") && dart.includes('离线语音已重新启用，下一条通知即用真人音色'));
    T('B30 ㊱v345 设置页停用态先判（停用不再被当未安装弹下载框，恢复/删除入口可达）', (() => { const at = dart.indexOf('Future<void> _voicePackAction()'); const seg = dart.slice(at, at + 2600); const d = seg.indexOf('final dis = await VoicePack.disabled(vid);'); const r = seg.indexOf('final installed = await VoicePack.ready();'); return at > 0 && d > 0 && r > d; })());
    // ㊱v346 缩包在本机真崩（259 新鲜哨兵实证）→ 一次即隔离 matcha、自动回退缩包前 piper
    T('B31 ㊱v346 崩在 matcha 只隔离该档（哨兵按音色三分流）', ns.includes('matchaCrashed = false;') && ns.includes('} else if (isMatcha(vid)) {') && ns.includes('matchaCrashed = true;'));
    T('B32 ㊱v346 隔离即回退 piper 且旧包已清则后台补回', ns.includes("static const _kBadMatcha = 'vp_bad_matcha';") && ns.includes('if (sp.getBool(_kBadMatcha) == true) {') && ns.includes("_maybeAutoDownload('piper');") && ns.includes('if (!await installed(\'piper\')) _maybeAutoDownload(\'piper\');'));
    T('B33 ㊱v346 保留旧 piper 包不删（崩溃兜底）+ 显式下载解除隔离', ns.includes('static void _cleanupOldPiper() {}') && ns.includes('if (matcha && !legacyPack) await clearMatchaQuarantine();'));
    T('B34 ㊱v346 隔离态设置页如实展示 + 自动补装可指定档', ns.includes('static Future<bool> matchaQuarantined()') && ns.includes('离线语音引擎（新包本机不稳定，已回退旧引擎）') && ns.includes('static void _maybeAutoDownload([String? wantVid])') && ns.includes('await download(null, wantVid);'));
    // ㊱v347 换芯保名：分发包内模型换官方 fp32 原版、文件名沿用 int8 旧约定 →
    // 258-260 存量设备零改动识别新包（自量化 int8 在部分 ARM 工业机原生崩溃，官方组合 PC 24例零崩溃）
    T('B35 ㊱v347 换芯保名：装配/已装判定沿用单一文件名约定（换包只动分发不动代码）', ns.includes("acousticModel: '$d/model-steps-3.int8.onnx'") && ns.includes("File('$d/model-steps-3.int8.onnx').existsSync()") && ns.includes('㊱v347 分发换芯保名'));
    T('B36 ㊱v347 设置页文案如实标官方原版与体积', dart.includes('约125MB官方原版模型在本地') && dart.includes('约125MB官方原版中文语音模型'));
    // ㊱v348 Kokoro v1.1 官方 int8 作为可切换第二音色（用户拍板：matcha 默认不动，真机确认后才全量）
    T('B37 ㊱v348 双试验档音色表与放行判定', ns.includes("{'id': 'kokoro1', 'name': 'Kokoro 清亮女声（试验）'}") && ns.includes("{'id': 'kokoro56', 'name': 'Kokoro 沉稳男声（试验）'}") && ns.includes("static bool isV348Kokoro(String vid) => vid == 'kokoro1' || vid == 'kokoro56';"));
    T('B38 ㊱v348 补装目标=当前档（kokoro 试验档不误下 matcha）', ns.includes('_maybeAutoDownload(vid); // ㉖v333 模型缺失：后台补装当前档') && ns.includes('if (!isMatcha(vid) && !isKokoro(vid)) {') && ns.includes('_maybeAutoDownload(await voiceId());'));
    T('B39 ㊱v348 设置页音色切换入口与按档文案', dart.includes('Future<void> _voicePickAction()') && dart.includes("const Text('播报音色'") && dart.includes('约186MB Kokoro v1.1 官方') && dart.includes('await VoicePack.setVoiceId(pick);'));

    // ===== C 端到端：隔离实例（合成精简库，不拷生产账本）=====
    fs.mkdirSync(TMP, { recursive: true });
    const db0 = {
      users: [{ id: 'u_wh', username: 'v340wh', name: '测试仓管', role: 'warehouse', enabled: true, pwHash: 'x' }],
      sessions: { [TOK_WH]: { userId: 'u_wh', dev: 'T-V340W', lastSeen: Date.now() } },
      features: {}, ledger: [], scanlog: [], outbound: [], agvQueue: [], notifications: [], ops: [], params: {}, requisitions: [],
      wmasConfig: { host: '' }, rcsConfig: { host: '' }, agvDispatchMode: 'dry'
    };
    fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(db0));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    // 端口预检：被占=上一轮残留实例还活着（Windows kill 只杀外壳时服务进程可能存活）→明确报错不硬跑
    const portBusy = await new Promise(r => { const s = require('net').connect(PORT, '127.0.0.1'); s.on('connect', () => { s.destroy(); r(true); }); s.on('error', () => r(false)); });
    if (portBusy) throw new Error('端口 ' + PORT + ' 被占用：请先清理残留测试实例再跑（netstat -ano | findstr ' + PORT + '）');
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1', DATA_DIR: TMP, PORT: String(PORT), HOST: '127.0.0.1' }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 50; i++) { await sleep(400); try { const h = await reqJson('GET', '/api/health', null, null); if (h && h.ok !== undefined) { up = true; break; } } catch (_) { } }
    T('C0 隔离实例就绪', up);
    if (!up) throw new Error('实例未起');
    // C1 未放包：info ok:false 带提示；model 404（端上 download 据此不空转）
    const i0 = await reqJson('GET', '/api/tts/info/matcha', TOK_WH, null);
    T('C1a 未放包 info ok:false+提示文案', i0._status === 200 && i0.ok === false && String(i0.msg).includes('未放置'), JSON.stringify(i0).slice(0, 140));
    const m0 = await reqBuf('/api/tts/model/matcha', TOK_WH);
    EQ('C1b 未放包 model 404', m0.status, 404);
    // C2 未登录 401（语音包分发仍走登录闸，不开匿名口）
    const a1 = await reqJson('GET', '/api/tts/info/matcha', null, null);
    EQ('C2a 未登录 info 401', a1._status, 401);
    const a2 = await reqBuf('/api/tts/model/matcha', null);
    EQ('C2b 未登录 model 401', a2.status, 401);
    // C3 放合成 zip：info size 一致；model 200 字节逐一相等（分发链路完整）
    const appDir = path.join(TMP, 'app'); fs.mkdirSync(appDir, { recursive: true });
    const fake = Buffer.concat([Buffer.from('PK\x03\x04'), Buffer.from('v340-synthetic-matcha-pack-'.repeat(64))]);
    fs.writeFileSync(path.join(appDir, 'tts-model-matcha.zip'), fake);
    const i1 = await reqJson('GET', '/api/tts/info/matcha', TOK_WH, null);
    T('C3a 放包后 info ok:true+size 一致', i1.ok === true && i1.size === fake.length, JSON.stringify(i1).slice(0, 140));
    const m1 = await reqBuf('/api/tts/model/matcha', TOK_WH);
    T('C3b model 200 zip 类型+字节一致', m1.status === 200 && m1.ctype.includes('zip') && m1.buf.equals(fake), 'got=' + m1.buf.length + ' want=' + fake.length);
    // C4 旧 piper 端点不受影响（隔离目录未放旧包→仍是原口径）
    const oi = await reqJson('GET', '/api/tts/info', TOK_WH, null);
    T('C4a 旧 piper info 口径不变', oi.ok === false && String(oi.msg).includes('tts-model.zip'), JSON.stringify(oi).slice(0, 140));
    const om = await reqBuf('/api/tts/model', TOK_WH);
    EQ('C4b 旧 piper model 404 不变', om.status, 404);

    console.log('\n===== v340 离线语音三修 实例证明 ' + pass + '/' + (pass + fail) + ' 通过 =====');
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