// ㉖v327 异步漏网异常治理 · 源码锚点证明
// 现场实锤两条「未捕获」：①12-15 PDA-17977 AndroidAudioError MEDIA_ERROR(-38)——播放器命令
// 重入竞态+setReleaseMode 裸奔，错误从插件内部事件流抛出、调用点 catch 接不住；②12-14
// PDA-75948 缺料分享面板关闭后快照异步回来调已销毁 State 的 setState 空崩溃。
// 修法三件套：播放串行队列+全异步链守卫（notify_service）、面板存活标志+摘钩子+核算降级
// （requisition_page）、根 zone 兜底+音频类留痕分流（main）。本套件锁锚防回退。
const fs = require('fs');
const path = require('path');
const rd = (p) => fs.readFileSync(path.join(__dirname, '..', 'lib', p), 'utf8').replace(/\r\n/g, '\n');
const ns = rd('notify_service.dart'), rq = rd('requisition_page.dart'), mn = rd('main.dart');
let t = 0, f = 0;
const chk = (n, c, x) => { t++; if (!c) { f++; console.log('FAIL! [' + n + '] ' + (x || '')); } else console.log('PASS [' + n + ']'); };

// ===== A 播放串行队列与异步守卫（notify_service）=====
chk('A1 串行队列助手在位（链只排队不传错）', ns.includes('Future<T> _audioSerial<T>(Future<T> Function() fn)') && /_audioChain = run\.then<void>\(\(_\) \{\}, onError: \(Object _\) \{\}\)/.test(ns), '');
chk('A2 音频异常留痕助手在位', /void _audioErr\(Object e\)/.test(ns) && /LocalLog\.err\('音频', e, StackTrace\.current\)/.test(ns), '');
// ㉖v335 锚随根因修复升级：拼播改常驻工厂 _newDigPlayer()+ReleaseMode.stop——旧 release 播完即释放
// 原生播放器、下次 stop 必报 -38（12-18 PDA-17977 实锤），串行队列消不了释放态。队列/守卫语义不变，锁新形态。
// ㊱v342 锚再升级：常驻只堵「播完释放」一类 -38；mediaserver 瞬时错误进 Error 态后每条命令皆非法
// （12-21 20:01 同分钟4连报实锤）——错误置坏标记+队列内丢弃重建自愈，锁 pl 新形态。
const digAt = ns.indexOf('final p = _digPlayer ??= _newDigPlayer();');
const digSeg = ns.slice(digAt, digAt + 1400);
chk('A3 拼播三步入串行队列（v335 常驻stop模式+v342 重建自愈）', digAt > 0 && digSeg.includes('await _audioSerial(() async {') && digSeg.includes('pl.stop().catchError') && digSeg.includes('pl.setReleaseMode(ReleaseMode.stop).catchError') && digSeg.includes('pl.play(DeviceFileSource(wav)).catchError'), '');
chk('A3b 拼播不得回退 release 模式（-38 根因防回退）', !ns.includes('pl.setReleaseMode(ReleaseMode.release)'), '');
chk('A4 拼播 setReleaseMode 不再裸奔（旧逃逸源）', !/await p\.setReleaseMode\(ReleaseMode\.release\);\s*\n\s*unawaited/.test(ns), '');
// ===== A8-A12 ㊱v342 播放器错误态自愈（12-21 20:01 审计日志同分钟4条-38实锤）=====
chk('A8 拼播错误态标记+事件流置坏', ns.includes('static bool _digBroken = false;') && /p\.onPlayerComplete\.listen\(\(_\) \{\}, onError: \(Object e\) \{\s*\n\s*_digBroken = true;/.test(ns), '');
chk('A9 拼播队列内坏态丢弃重建（Error态唯一可靠恢复）', digSeg.includes('if (_digBroken) {') && digSeg.includes('p.dispose().catchError') && digSeg.includes('final pl = _digPlayer ??= _newDigPlayer();'), '');
chk('A10 拼播命令路径错误同样置坏', /pl\.play\(DeviceFileSource\(wav\)\)\.catchError\(\(Object e\) \{\s*\n\s*_digBroken = true;/.test(ns), '');
chk('A11 离线播放器同口径自愈（_vpBroken+队列内重建）', ns.includes('static bool _vpBroken = false;') && /p\.onPlayerComplete\.listen\(\(_\) \{\}, onError: \(Object e\) \{\s*\n\s*_vpBroken = true;/.test(ns) && ns.includes('if (_vpBroken) {') && ns.includes('_player = _newOfflinePlayer();') && /pf\.catchError\(\(Object e\) \{\s*\n\s*_vpBroken = true;/.test(ns), '');
chk('A12 拼播固定文件名复用+启动清旧随机名残留（缓存不再无限膨胀）', ns.includes("final wav = '${dir.path}/sp_last.wav';") && !ns.includes('sp_${DateTime.now().microsecondsSinceEpoch}') && ns.includes("nm.startsWith('sp_') && nm.endsWith('.wav') && nm != 'sp_last.wav'"), '');
const vpAt = ns.indexOf('static Future<bool> speak(String text)');
const vpSeg = ns.slice(vpAt, ns.indexOf('static void stop()', vpAt));
chk('A5 离线播放三步入串行队列且守卫先挂', vpAt > 0 && vpSeg.includes('await _audioSerial(() async {') && vpSeg.includes('_player.setReleaseMode(ReleaseMode.stop).catchError') && /final pf = _player\.play\(DeviceFileSource\(wav\)\);\s*\n\s*pf\.catchError/.test(vpSeg) && vpSeg.includes('pf.timeout(const Duration(seconds: 3)'), '');
const stAt = ns.indexOf('static void stop()');
const stSeg = ns.slice(stAt, stAt + 600);
chk('A6 停止入口入队列+异步守卫（不与在途play交错）', stAt > 0 && stSeg.includes('_audioSerial(() => _player.stop()).catchError'), '');
// 全文件不允许裸 setReleaseMode（必须带 catchError 或入串行守卫段）
let bare = 0, oc = -1;
while ((oc = ns.indexOf('.setReleaseMode(', oc + 1)) >= 0) {
  const tail = ns.slice(oc, oc + 120);
  if (!/\.catchError/.test(tail)) bare++;
}
chk('A7 全文件无裸 setReleaseMode 调用', bare === 0, 'bare=' + bare);

// ===== B 分享面板存活守卫（requisition_page）=====
const shAt = rq.indexOf('void _showShortShareSheet(');
const shEnd = rq.indexOf('void _applyAssignee()', shAt);
const sh = rq.slice(shAt, shEnd);
chk('B1 面板存活标志在位', shAt > 0 && sh.includes('var sheetAlive = true;'), '');
chk('B2 重绘钩子双守卫（存活+mounted才setState）', sh.includes('if (sheetAlive && c2.mounted) setS(() {});'), '');
chk('B3 关闭收尾摘钩子（whenComplete置假+null）', /\.whenComplete\(\(\) \{[\s\S]{0,200}sheetAlive = false;\s*\n\s*rebuild = null;/.test(sh), '');
chk('B4 快照核算try/catch降级裸模板不卡预览', sh.includes('} catch (e) {') && sh.includes('gapFail = true;') && sh.includes("LocalLog.err('缺料分享核算'"), '');
chk('B5 核算就绪刷面板带存活守卫', sh.includes('if (sheetAlive) rebuild?.call();'), '');
chk('B6 在途任务兜底接收者', sh.includes('loadTask.catchError((Object _) {});'), '');
chk('B7 预览异步链存活检查+错误接收者', sh.includes('if (sheetAlive && pvSeq == mySeq) preview = t;') && sh.includes("LocalLog.err('缺料分享预览'"), '');

// ===== C 全局兜底（main）=====
// ㉖v335 zone 兜底与 onError 同口径音频归类：旧版先记「未捕获zone」再交 onError 记「音频」=同错双报，锚升级锁三元形态
chk('C1 根zone兜底包住启动（初始化段异常有接收者+音频归类）', /await runZonedGuarded\(\(\) async \{\s*\n\s*await _boot\(\);/.test(mn) && /\? '音频'\s*\n\s*: '未捕获zone',/.test(mn), '');
chk('C2 zone回调空安全转交Flutter默认处理', mn.includes('WidgetsBinding.instance.platformDispatcher.onError?.call(e, s);'), '');
chk('C3 全局钩子音频类分流留痕（不混通用未捕获刷屏）', mn.includes("es.contains('AndroidAudioError') || es.contains('MEDIA_ERROR')") && /\? '音频'\s*\n\s*: '未捕获'/.test(mn), '');
chk('C4 全局钩子仍返回已处理（App不闪退语义不变）', /\? '音频'\s*\n\s*: '未捕获',\s*\n\s*e,\s*\n\s*s\);\s*\n\s*return true;\s*\n\s*\};/.test(mn), '');
chk('C5 启动顺序未动（日志先行→崩溃哨兵→通知预热→runApp）', mn.indexOf('await LocalLog.init(dir.path);') < mn.indexOf('await VoicePack.crashGuard();') && mn.indexOf('await VoicePack.crashGuard();') < mn.indexOf('await NotifyService.init();') && mn.indexOf('await NotifyService.init();') < mn.indexOf('runApp(const MyApp());'), '');

console.log('\n===== v327 异步漏网异常治理锚点 ' + (t - f) + '/' + t + ' PASS =====');
process.exit(f ? 1 : 0);