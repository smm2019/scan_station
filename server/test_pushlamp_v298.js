// ㉖v298 推送中心状态灯取证：vm 抽取 server.js 的 _pushHb/pushHubProbe/pushHubForward 段，
// 注入假 http 断言探活与转发成败回流；再加 sysstatus push 字段与 console.html 灯的源码锚点。
// 纯内存断言，零网络零写 db.json。
const fs = require('fs');
const vm = require('vm');
const path = require('path');
const SRC = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8');
const HTML = fs.readFileSync(path.join(__dirname, 'public', 'console.html'), 'utf8');
let pass = 0, fail = 0;
function C(name, cond, extra) { if (cond) { pass++; console.log('PASS ' + name); } else { fail++; console.log('FAIL ' + name + (extra !== undefined ? ' | ' + extra : '')); } }

// ── 抽取源码段：let _pushFailLogAt = 0; 起，到「推送配置下发体」注释前止 ──
const S_MARK = 'let _pushFailLogAt = 0;';
const E_MARK = '// ㉖v291 推送配置下发体';
const si = SRC.indexOf(S_MARK);
const ei = SRC.indexOf(E_MARK, si);
if (si < 0 || ei < 0) throw new Error('v298 抽取锚点未找到 si=' + si + ' ei=' + ei);
const SEG = SRC.slice(si, ei);
if (!SEG.includes('function pushHubProbe') || !SEG.includes('function pushHubForward')) throw new Error('抽取段不含目标函数');

// ── 假 http：record 每次 request，返回可手动驱动的 req/res ──
const calls = [];
function makeHttp(behavior) {
  return {
    request(u, optOrCb, maybeCb) {
      const opts = typeof optOrCb === 'function' ? {} : optOrCb;
      const cb = typeof optOrCb === 'function' ? optOrCb : maybeCb;
      const rec = { url: u, opts, body: '', endCalled: false, handlers: {} };
      const req = {
        on(ev, h) { rec.handlers[ev] = h; return req; },
        end(b) { rec.endCalled = true; rec.body = b || ''; calls.push(rec); behavior(rec, cb); },
        destroy() { rec.destroyed = true; }
      };
      return req;
    }
  };
}
function makeRes(code, payload) {
  const h = {};
  return {
    statusCode: code,
    resume() {},
    on(ev, fn) { h[ev] = fn; },
    fire() { if (h.data && payload !== undefined) h.data(payload); if (h.end) h.end(); }
  };
}

function buildCtx(pushOn, pushUrl, pushKey, http) {
  const ctx = {
    P: () => ({ pushOn, pushUrl, pushKey }),
    process: { env: {} }, /* ㉞v329b 沙箱注入空env：转发段新增测试保险丝读 process.env，缺注入会 ReferenceError 打断 T3/T6 */
    http,
    logErr: () => {},
    Buffer, console, Date, JSON, String, Number, Promise, encodeURIComponent, setTimeout, clearTimeout
  };
  vm.createContext(ctx);
  vm.runInContext(SEG + '\n;globalThis.__probe = pushHubProbe; globalThis.__fwd = pushHubForward; globalThis.__hbRef = () => _pushHb; globalThis.__hbSet = (o) => { _pushHb = o; };', ctx);
  return ctx;
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  // T1 开关关：probe 直接 false，不发请求
  calls.length = 0;
  let ctx = buildCtx(0, 'http://10.96.7.200:8100', 'k', makeHttp(() => {}));
  C('T1 关开关 probe=false 且零请求', (await ctx.__probe()) === false && calls.length === 0);

  // T2 开但未配地址：false 且零请求
  calls.length = 0;
  ctx = buildCtx(1, '', 'k', makeHttp(() => {}));
  C('T2 未配地址 probe=false 且零请求', (await ctx.__probe()) === false && calls.length === 0);

  // T3 /health 200：_pushHb.ok=true、clients 解析出
  calls.length = 0;
  ctx = buildCtx(1, 'http://h:8100/', 'p@ss', makeHttp((rec, cb) => { const res = makeRes(200, JSON.stringify({ ok: true, clients: 5 })); cb(res); res.fire(); }));
  await ctx.__probe();
  C('T3 探活200→ok=true clients=5', ctx.__hbRef().ok === true && ctx.__hbRef().clients === 5, JSON.stringify(ctx.__hbRef()));
  C('T3b 地址尾部斜杠已清洗+key带出', calls.length === 1 && calls[0].url === 'http://h:8100/health?key=' + encodeURIComponent('p@ss'), calls[0] && calls[0].url);

  // T4 /health 非200：ok=false err=HTTP 码
  ctx = buildCtx(1, 'http://h:8100', '', makeHttp((rec, cb) => { const res = makeRes(503, ''); cb(res); res.fire(); }));
  await ctx.__probe();
  C('T4 探活503→ok=false err含HTTP', ctx.__hbRef().ok === false && /HTTP 503/.test(ctx.__hbRef().err), JSON.stringify(ctx.__hbRef()));

  // T5 连接错误：ok=false err 回写、clients=-1
  ctx = buildCtx(1, 'http://h:8100', '', makeHttp((rec) => { rec.handlers.error && rec.handlers.error(new Error('connect ECONNREFUSED')); }));
  await ctx.__probe();
  C('T5 探活连接错误→ok=false clients=-1', ctx.__hbRef().ok === false && ctx.__hbRef().clients === -1 && /ECONNREFUSED/.test(ctx.__hbRef().err), JSON.stringify(ctx.__hbRef()));

  // T6 转发成功回流：ok=true 且 clients 保留旧值
  calls.length = 0;
  ctx = buildCtx(1, 'http://h:8100', 'k', makeHttp((rec, cb) => { const res = makeRes(202, ''); cb(res); res.resume = () => {}; }));
  ctx.__hbSet({ at: 1, ok: false, err: 'old', clients: 9 });
  ctx.__fwd({ type: 'req_new', text: 'x' });
  await sleep(10);
  C('T6 转发2xx→ok=true clients保留', ctx.__hbRef().ok === true && ctx.__hbRef().clients === 9 && ctx.__hbRef().err === '', JSON.stringify(ctx.__hbRef()));
  C('T6b 转发打到/ingest', calls.length === 1 && /\/ingest\?key=/.test(calls[0].url), calls[0] && calls[0].url);

  // T7 转发失败回流：ok=false err 回写、clients 保留
  calls.length = 0;
  ctx = buildCtx(1, 'http://h:8100', '', makeHttp((rec) => { rec.handlers.error && rec.handlers.error(new Error('socket hang up')); }));
  ctx.__hbSet({ at: 1, ok: true, err: '', clients: 3 });
  ctx.__fwd({ type: 'req_new', text: 'x' });
  await sleep(10);
  C('T7 转发失败→ok=false err回写 clients保留', ctx.__hbRef().ok === false && /hang up/.test(ctx.__hbRef().err) && ctx.__hbRef().clients === 3, JSON.stringify(ctx.__hbRef()));

  // T8 关开关：forward 零请求
  calls.length = 0;
  ctx = buildCtx(0, 'http://h:8100', '', makeHttp(() => {}));
  ctx.__fwd({ type: 'x' });
  C('T8 关开关 forward 零请求', calls.length === 0);

  // T9 ㉞v329b 测试保险丝：SELFTEST_NO_LIVE=1 时即便开关开+地址在，forward 也零请求（假通知不得进共享推送中心）
  calls.length = 0;
  ctx = buildCtx(1, 'http://h:8100', '', makeHttp(() => {}));
  ctx.process.env.SELFTEST_NO_LIVE = '1';
  ctx.__fwd({ type: 'req_new', text: 'LL208TEST0001 测试物料员' });
  await sleep(10);
  C('T9 测试保险丝 forward 零请求', calls.length === 0);

  // ── 源码锚点（防回退，不执行）──
  C('A1 sysstatus 组装 pushSt 默认体', SRC.includes('let pushSt = { cfg: false, on: false, ok: false, url: \'\', err: \'\', lastSec: -1, clients: -1 };'));
  C('A2 sysstatus 响应带 push 字段', SRC.includes('push: pushSt }'));
  C('A3 sysstatus 响应行零密钥取值（注释提到pushKey不算泄露）', (() => { const i = SRC.indexOf('push: pushSt }'); const line = SRC.slice(SRC.lastIndexOf('\n', i) + 1, SRC.indexOf('\n', i)); return !line.includes('P().pushKey') && !/pushKey\s*:/.test(line) && !line.includes('pushKey='); })());
  C('A4 快照>30秒才补探测', SRC.includes('if (pBase && Date.now() - _pushHb.at > 30000) await pushHubProbe();'));
  C('A5 网页灯渲染点', HTML.includes("${dot('推送',pushSt,pushTip)}"));
  C('A6 网页灯数据源 SYSST.push', HTML.includes('const _ps=SYSST&&SYSST.push;'));
  C('A7 转发成功回流源码', SRC.includes("if (res.statusCode >= 200 && res.statusCode < 300) { _pushHb = { at: Date.now(), ok: true, err: '', clients: _pushHb.clients }; }"));

  // ── 网页全量语法闸（12-01 事故补网：v298 加灯漏一个括号致整块脚本崩、登录按钮全死，
  //    而既有语法闸只覆盖其他页面文件——console.html 从此纳入本测试语法闸）──
  {
    let bad = '';
    [...HTML.matchAll(/<script(?![^>]*src=)[^>]*>([\s\S]*?)<\/script>/gi)].forEach((x, i) => {
      try { new Function(x[1]); } catch (e) { bad += 'script' + i + ':' + e.message + ' '; }
    });
    C('A8 console.html 内联脚本全量语法闸', !bad, bad);
  }

  // ── v329 网页消息显示治理锚点（12-14 截图实锤：绿色急料弹窗截断28字+孤儿测试单反复弹）──
  C('M1 推送弹窗全文不截断', !HTML.includes("String(m.text).slice(0,28)") && !HTML.includes("(d.text||'').slice(0,28)"));
  C('M2 补漏旧消息不弹窗（新鲜度闸在位）', HTML.includes('_pushConnAt-3000') && HTML.includes('m.text&&_fresh)T('));
  C('M3 onopen记录连接时刻', HTML.includes('_pushES.onopen=()=>{_pushConnAt=Date.now();'));
  C('M4 toast换行样式+点击回调', HTML.includes('white-space:pre-wrap;word-break:break-word;text-align:left;line-height:1.55') && HTML.includes("T=(m,g,fn)=>"));
  C('M5 全文弹窗函数在位', HTML.includes('function msgDetailText(n)'));
  C('M6 孤儿单据明确提示不开空抽屉', HTML.includes('关联单据已不存在（可能已取消/删除/清理），消息仅作历史留痕'));
  C('M7 服务端通知存活标记双接口', SRC.includes('reqAlive: _rids.has(n.reqId)') && SRC.includes('reqAlive: _rids2.has(n.reqId)'));
  C('M8 失效消息置灰删除线+详情禁跳转', HTML.includes("n.reqAlive===false?'opacity:.5'") && HTML.includes('notifRoute(n,true)&&n.reqAlive!==false') && HTML.includes('⚠️单据已失效'));
  C('M9 测试保险丝源码锚（v329b）', SRC.includes("if (process.env.SELFTEST_NO_LIVE === '1') return; /* ㉞v329b"));

  console.log(`\n[v298 pushlamp] ${pass} PASS / ${fail} FAIL`);
  process.exit(fail ? 1 : 0);
})().catch((e) => { console.log('FATAL ' + (e && e.stack || e)); process.exit(1); });
