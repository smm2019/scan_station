// ㊱v336 发布台 APK 包内版本核验 · 端到端实例验证
// 缺陷（12-19 现场实锤）：发布台 app-release-1.0.0-251.apk 申报 build=251，包内 versionCode 实为 239——
// 同一个旧本地构建包被反复错标上传（生产 ops：12-15"240"/12-18"250"/12-19"251"三条 det 同为 70.2MB）。
// 手机已装真 250 → 装"251"触发 Android 降级拦截（INSTALL_FAILED_VERSION_DOWNGRADE，vivo 提示
// "已在此手机上安装更高版本的应用"）。根因：/api/apk/upload 只信 URL 申报参数，从不验包内版本。
// 修法：落盘前解析 APK 内 AndroidManifest（AXML）的 versionCode/versionName，与申报不一致 400 拒收；
// CI 侧 build_apk.yml 另有 aapt2 出包核验（B4）。
// ★ 核心断言：错标旧包（包内 vc≠申报 build）必被拒收且不落盘、线上 version.json 不被污染。
// ★ 数据安全：隔离 DATA_DIR 副本（合成精简库，不拷生产账本）；夹具 APK 为合成 zip（STORE/DEFLATE 两形态），
//   不依赖真实 APK；真实生产库只读不写；收尾删除隔离目录。
const fs = require('fs');
const path = require('path');
const http = require('http');
const zlib = require('zlib');
const vm = require('vm');
const { spawn } = require('child_process');
const SRV = path.join(__dirname, 'server.js');
const TMP = path.join(__dirname, 'proof_apkver_v336');
const PORT = 18191;
const TOK_ADMIN = 'TOK_ADM_V336', TOK_MAT = 'TOK_MAT_V336';
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + '  got=' + JSON.stringify(cond) + (note ? '  [' + note + ']' : '')); } };
const sleep = ms => new Promise(r => setTimeout(r, ms));

// ===== 合成 AXML（按真包实测布局：UTF-16 字符串池 + 资源映射 + manifest START_ELEMENT）=====
function synthAxml(vc, vn) {
  const strs = ['manifest', 'versionCode', 'versionName', 'android', 'http://schemas.android.com/apk/res/android', String(vn)];
  const poolData = Buffer.concat(strs.map(s => { const b = Buffer.from(s, 'utf16le'); const h = Buffer.alloc(2); h.writeUInt16LE(s.length, 0); return Buffer.concat([h, b, Buffer.from([0, 0])]); }));
  const offs = []; let o = 0; strs.forEach(s => { offs.push(o); o += 2 + s.length * 2 + 2; });
  const offBuf = Buffer.alloc(strs.length * 4); offs.forEach((v, i) => offBuf.writeUInt32LE(v, i * 4));
  const poolSize = 28 + offBuf.length + poolData.length;
  const pool = Buffer.alloc(poolSize);
  pool.writeUInt16LE(0x0001, 0); pool.writeUInt16LE(28, 2); pool.writeUInt32LE(poolSize, 4);
  pool.writeUInt32LE(strs.length, 8); pool.writeUInt32LE(0, 12); pool.writeUInt32LE(0, 16); // styleCount=0 flags=0（实测真包 flags 位不可靠，解析按 UTF-16）
  pool.writeUInt32LE(28 + offBuf.length, 20); pool.writeUInt32LE(0, 24);
  offBuf.copy(pool, 28); poolData.copy(pool, 28 + offBuf.length);
  const rm = Buffer.alloc(8 + strs.length * 4);
  rm.writeUInt16LE(0x0180, 0); rm.writeUInt16LE(8, 2); rm.writeUInt32LE(rm.length, 4);
  [0x01010000, 0x0101021b, 0x0101021c, 0x01010001, 0x01010002, 0x01010003].forEach((v, i) => rm.writeUInt32LE(v, 8 + i * 4));
  // Res_value 字节序（与真包实测一致）：size u16@0 / res0 u8@2 / dataType u8@3 / data u32@4
  const attr = (nameIdx, type, data) => { const b = Buffer.alloc(20); b.writeUInt32LE(4, 0); b.writeUInt32LE(nameIdx, 4); b.writeUInt32LE(0xFFFFFFFF, 8); b.writeUInt16LE(8, 12); b.writeUInt8(0, 14); b.writeUInt8(type, 15); b.writeUInt32LE(data, 16); return b; };
  const el = Buffer.alloc(36 + 40);
  el.writeUInt16LE(0x0102, 0); el.writeUInt16LE(16, 2); el.writeUInt32LE(76, 4);
  el.writeUInt32LE(1, 8); el.writeUInt32LE(0xFFFFFFFF, 12);
  el.writeUInt32LE(0xFFFFFFFF, 16); el.writeUInt32LE(0, 20); // attrExt：ns=无, name='manifest'（真包 manifest 元素 ns=0xFFFFFFFF）
  el.writeUInt16LE(20, 24); el.writeUInt16LE(20, 26); el.writeUInt16LE(2, 28); el.writeUInt16LE(0, 30); // attrStart/attrSize/attrCount/classIndex（attrExt 起点=16）
  attr(1, 0x10, vc).copy(el, 36); attr(2, 0x03, 5).copy(el, 56);
  const body = Buffer.concat([pool, rm, el]);
  const head = Buffer.alloc(8); head.writeUInt16LE(0x0003, 0); head.writeUInt16LE(8, 2); head.writeUInt32LE(8 + body.length, 4);
  return Buffer.concat([head, body]);
}
// ===== 最小 zip 写入器（EOCD+中央目录+本地头，STORE/DEFLATE）=====
function crc32(buf) { let c, t = []; for (let n = 0; n < 256; n++) { c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } let crc = 0xFFFFFFFF; for (let i = 0; i < buf.length; i++) crc = t[(crc ^ buf[i]) & 0xFF] ^ (crc >>> 8); return (crc ^ 0xFFFFFFFF) >>> 0; }
function synthApk(entries, method) {
  const locals = [], centrals = []; let off = 0;
  for (const [name, data] of entries) {
    const nm = Buffer.from(name, 'utf8');
    const comp = method === 8 ? zlib.deflateRawSync(data) : data;
    const crc = crc32(data);
    const lh = Buffer.alloc(30); lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt16LE(method, 8);
    lh.writeUInt32LE(crc, 14); lh.writeUInt32LE(comp.length, 18); lh.writeUInt32LE(data.length, 22); lh.writeUInt16LE(nm.length, 26);
    locals.push(Buffer.concat([lh, nm, comp]));
    const ch = Buffer.alloc(46); ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(20, 4); ch.writeUInt16LE(20, 6); ch.writeUInt16LE(method, 10);
    ch.writeUInt32LE(crc, 16); ch.writeUInt32LE(comp.length, 20); ch.writeUInt32LE(data.length, 24); ch.writeUInt16LE(nm.length, 28); ch.writeUInt32LE(off, 42);
    centrals.push(Buffer.concat([ch, nm]));
    off += 30 + nm.length + comp.length;
  }
  const cd = Buffer.concat(centrals);
  const eo = Buffer.alloc(22); eo.writeUInt32LE(0x06054b50, 0); eo.writeUInt16LE(entries.length, 8); eo.writeUInt16LE(entries.length, 10);
  eo.writeUInt32LE(cd.length, 12); eo.writeUInt32LE(off, 16);
  return Buffer.concat([...locals, cd, eo]);
}
const crypto = require('crypto');
// 填充用随机字节（不可压缩）：DEFLATE 形态下整包仍 >1000B，避免被服务端"空文件"闸误拦
const mkApk = (vc, vn, method) => synthApk([['AndroidManifest.xml', synthAxml(vc, vn)], ['classes.dex', crypto.randomBytes(8192)], ['resources.arsc', crypto.randomBytes(4096)]], method);

// ===== HTTP 工具 =====
const reqRaw = (method, p, tok, rawBuf) => new Promise((resolve, reject) => {
  const r0 = http.request({ host: '127.0.0.1', port: PORT, path: p, method, timeout: 20000, headers: Object.assign({}, tok ? { Authorization: 'Bearer ' + tok } : {}, rawBuf ? { 'Content-Type': 'application/octet-stream', 'Content-Length': rawBuf.length } : {}) }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; resolve(o); }); });
  r0.on('error', reject); if (rawBuf) r0.write(rawBuf); r0.end();
});
const getJson = (p) => new Promise((resolve, reject) => {
  http.get({ host: '127.0.0.1', port: PORT, path: p, timeout: 8000 }, res => { let s = ''; res.on('data', d => s += d); res.on('end', () => { let o; try { o = JSON.parse(s); } catch (_) { o = { raw: s.slice(0, 120) }; } o._status = res.statusCode; resolve(o); }); }).on('error', reject);
});
const upload = (v, b, buf, tok) => reqRaw('POST', '/api/apk/upload?version=' + encodeURIComponent(v) + '&build=' + b, tok === undefined ? TOK_ADMIN : tok, buf);

let child = null;
(async () => {
  try {
    // ===== A 单元：vm 抽取解析函数（按标记对逐字定位，标记被改/函数被删则此处红）=====
    const srvSrc = fs.readFileSync(SRV, 'utf8');
    const mB = srvSrc.indexOf('// ㊱v336-AXML-BEGIN'), mE = srvSrc.indexOf('// ㊱v336-AXML-END');
    T('A0 源码标记对在位（解析函数未被移除/改名）', mB > 0 && mE > mB);
    const block = srvSrc.slice(mB, mE);
    const ctx = { fs, require, Buffer, console };
    vm.runInNewContext(block + '\nthis.__axml = axmlVersionCode; this.__apk = apkInnerVer;', ctx, { filename: 'v336_block.js' });
    const axmlFn = ctx.__axml, apkFn = ctx.__apk;
    const a1 = axmlFn(synthAxml(239, '1.0.0'));
    T('A1 AXML 解析：合成 vc=239 读出一致', a1 && a1.versionCode === 239 && a1.versionName === '1.0.0', JSON.stringify(a1));
    const fStore = path.join(TMP, 'fx_store.apk'), fDefl = path.join(TMP, 'fx_defl.apk');
    fs.mkdirSync(TMP, { recursive: true });
    fs.writeFileSync(fStore, mkApk(239, '1.0.0', 0)); fs.writeFileSync(fDefl, mkApk(252, '1.0.0', 8));
    const s1 = apkFn(fStore), d1 = apkFn(fDefl);
    T('A2 zip STORE 形态解析 vc=239', s1 && s1.versionCode === 239, JSON.stringify(s1));
    T('A3 zip DEFLATE 形态解析 vc=252（真包即此形态）', d1 && d1.versionCode === 252, JSON.stringify(d1));
    const junk = path.join(TMP, 'fx_junk.apk'); fs.writeFileSync(junk, Buffer.alloc(4096, 1));
    T('A4 非 zip 文件安全返回 null（不抛异常）', apkFn(junk) === null);
    const real = path.join(__dirname, 'data', 'app', 'app-release-1.0.0-251.apk');
    if (fs.existsSync(real)) { const r1 = apkFn(real); T('A5 实锤复核：发布台"251"包内 vc=239（12-19 事故文件，只读）', r1 && r1.versionCode === 239, JSON.stringify(r1)); }
    else console.log('SKIP A5（事故文件已不在发布台，属正常——真包上架后会被替换）');

    // ===== B 端到端：隔离实例（合成精简库，不拷生产账本）=====
    fs.mkdirSync(path.join(TMP, 'logs'), { recursive: true });
    const db0 = {
      users: [{ id: 'u_adm', username: 'v336adm', name: '测试管理员', role: 'admin', enabled: true, pwHash: 'x' }, { id: 'u_mat', username: 'v336mat', name: '测试物料', role: 'material', enabled: true, pwHash: 'x' }],
      sessions: { [TOK_ADMIN]: { userId: 'u_adm', dev: 'T-V336A', lastSeen: Date.now() }, [TOK_MAT]: { userId: 'u_mat', dev: 'T-V336M', lastSeen: Date.now() } },
      features: {}, ledger: [], scanlog: [], outbound: [], agvQueue: [], notifications: [], ops: [], params: {},
      wmasConfig: { host: '' }, rcsConfig: { host: '' }, agvDispatchMode: 'dry'
    };
    fs.writeFileSync(path.join(TMP, 'db.json'), JSON.stringify(db0));
    const sk = path.join(__dirname, 'data', 'secret.key'); if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TMP, 'secret.key'));
    child = spawn(process.execPath, [SRV], { env: Object.assign({}, process.env, { DATA_DIR: TMP, PORT: String(PORT) }), stdio: 'ignore' });
    let up = false;
    for (let i = 0; i < 50; i++) { await sleep(400); try { const h = await getJson('/api/health'); if (h && h.ok !== undefined) { up = true; break; } } catch (_) { } }
    T('B0 隔离实例就绪', up);
    if (!up) throw new Error('实例未起');

    // B1 核心：错标旧包（包内239 申报251）必拒收
    const before = fs.existsSync(path.join(TMP, 'app', 'version.json'));
    const r1 = await upload('1.0.0', 251, mkApk(239, '1.0.0', 8));
    T('B1 错标旧包拒收：包内239≠申报251 → 400 且 msg 点明包内实为239', r1._status === 400 && r1.ok === false && String(r1.msg || '').includes('239'), 'status=' + r1._status + ' msg=' + String(r1.msg || '').slice(0, 60));
    T('B2 拒收后不落盘：version.json 未产生、app 目录无 apk、无 upload.tmp 残留', !fs.existsSync(path.join(TMP, 'app', 'version.json')) && !(fs.existsSync(path.join(TMP, 'app')) && fs.readdirSync(path.join(TMP, 'app')).some(f => f.endsWith('.apk') || f === 'upload.tmp')), 'before=' + before);
    // B3 真包放行：包内252 申报252
    const r2 = await upload('1.0.0', 252, mkApk(252, '1.0.0', 8));
    T('B3 版本一致真包放行：200 且提示核验一致', r2._status === 200 && r2.ok === true && String(r2.msg || '').includes('核验一致'), 'status=' + r2._status);
    const vj = JSON.parse(fs.readFileSync(path.join(TMP, 'app', 'version.json'), 'utf8'));
    T('B4 version.json 落盘正确且带 innerVc=252（只增字段）', vj.build === 252 && vj.version === '1.0.0' && vj.innerVc === 252 && fs.existsSync(path.join(TMP, 'app', vj.file)), JSON.stringify(vj).slice(0, 120));
    const av = await reqRaw('GET', '/api/app/version', TOK_ADMIN, null); // App update_page 实测带 Bearer 令牌，升级检查需登录（既有设计）
    T('B5 升级检查口径一致：has=true build=252（PDA 据此判更新，无需重启即生效）', av.has === true && av.build === 252 && av.size === fs.statSync(path.join(TMP, 'app', vj.file)).size, JSON.stringify(av).slice(0, 200));
    // B6 垃圾文件拒收
    const r3 = await upload('1.0.0', 253, Buffer.alloc(4096, 9));
    T('B6 非 APK 垃圾文件拒收 400（无法解析清单）', r3._status === 400 && String(r3.msg || '').includes('核验失败'), 'status=' + r3._status);
    // B7 versionName 不符也拒
    const r4 = await upload('2.0.0', 252, mkApk(252, '1.0.0', 8));
    T('B7 versionName 不符拒收：申报2.0.0 包内1.0.0 → 400', r4._status === 400 && String(r4.msg || '').includes('不一致'), 'status=' + r4._status);
    // B8 拒收不污染线上：B6/B7 之后 version.json 仍是 252
    const vj2 = JSON.parse(fs.readFileSync(path.join(TMP, 'app', 'version.json'), 'utf8'));
    T('B8 连续拒收后线上版本不被污染（仍 build=252）', vj2.build === 252 && vj2.innerVc === 252);
    // B9 权限：物料员不可发布（既有闸不被本次改动放松）
    const r5 = await upload('1.0.0', 252, mkApk(252, '1.0.0', 8), TOK_MAT);
    T('B9 物料员上传仍 403（权限闸未放松）', r5._status === 403, 'status=' + r5._status);
    // B10 拒收留痕：活动流权威持久层是按天 JSONL（db.ops 仅内存滚窗，不落 db.json）
    const opsAll = [];
    try { for (const f of fs.readdirSync(path.join(TMP, 'ops'))) { if (/^ops-.*\.jsonl$/.test(f)) for (const ln of fs.readFileSync(path.join(TMP, 'ops', f), 'utf8').split('\n')) { if (ln.trim()) try { opsAll.push(JSON.parse(ln)); } catch (_) {} } } } catch (_) {}
    const rej = opsAll.filter(o => o.act === '发布APK拒收');
    T('B10 拒收进活动流留痕（含包内真实版本）', rej.length >= 1 && String(rej[0].det || '').includes('239'), 'n=' + rej.length);

    // ===== C 静态锚：CI 闸与上传口形态 =====
    const yml = fs.readFileSync(path.join(__dirname, '..', '.github', 'workflows', 'build_apk.yml'), 'utf8');
    T('C1 CI 出包核验闸在位（aapt2 badging + versionCode 对比 pubspec）', yml.includes('Verify APK versionCode matches pubspec (v336)') && yml.includes('aapt') && yml.includes("dump badging") && yml.includes('pubspec.yaml'));
    T('C2 CI 闸位于构建之后、上传产物之前（错包不出厂）', yml.indexOf('Build Release APK') < yml.indexOf('Verify APK versionCode matches pubspec') && yml.indexOf('Verify APK versionCode matches pubspec') < yml.indexOf('Upload Artifact APK'));
    T('C3 上传口先验后落盘（核验在 rename 之前，拒收分支删临时文件）', srvSrc.indexOf('const inner = apkInnerVer(tmp);') > 0 && srvSrc.indexOf('const inner = apkInnerVer(tmp);') < srvSrc.indexOf('fs.renameSync(tmp, fin);'));
    T('C4 v94g 版本化落盘与尽力删旧版语义保留（防回退）', srvSrc.includes('app-release-') && srvSrc.includes('尽力删上一版，正被下载则静默跳过不影响发布'));
    T('C5 下载/升级检查仍按 version.json 现读（换包即时生效，无需重启）', srvSrc.includes("if (v.file) apk = path.join(APP_DIR, v.file);") && srvSrc.includes('const v = JSON.parse(fs.readFileSync(APP_VER'));

    console.log('\n===== v336 发布台包内版本核验 实例证明 ' + pass + '/' + (pass + fail) + ' 通过 =====');
  } catch (e) {
    fail++; console.log('FAIL 异常中断  ' + (e && e.stack || e));
  } finally {
    try { if (child) child.kill(); } catch (_) { }
    await sleep(600);
    try { fs.rmSync(TMP, { recursive: true, force: true }); } catch (_) { }
    process.exit(fail ? 1 : 0);
  }
})();