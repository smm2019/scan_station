// ㊵v354 页内多页签契约（纯前端，不起服务）
// 背景：用户要「同一个网页里几个功能页并开、切回不丢状态」（豆包路线①：多容器+显示隐藏）。
// 实现：#main 变容器套，每页一个 .pview；$('#main') 经 Proxy 透明重定向到当前页容器（全站渲染点零改动）；
//   已开页签切回只换 display 不重渲染（筛选/输入/滚动现场保留）；概览钉住不可关；上限8自动淘汰；
//   sessionStorage 记页签清单（刷新恢复）；ptGo 前重过 pageOk（权限收紧即时生效）。
// ★ 断言：H 结构锚（骨架/CSS/代理/切回短路/权限复核/淘汰/记忆）+ V 沙箱行为（代理读写落对容器、
//   切换不重渲染、关闭落点、概览不可关、清其他、上限淘汰）+ F 全量内联语法闸。
// ★ 沙箱只抽 PT 段（let PT= 到 // ===== ㉖v52 静默刷新调度器 之前），mock 最小 DOM，不执行全站脚本。
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const HTML = path.join(__dirname, 'public', 'console.html');
let pass = 0, fail = 0;
const T = (id, cond, note) => { if (cond) { pass++; console.log('PASS ' + id + (note ? '  ' + note : '')); } else { fail++; console.log('FAIL ' + id + (note ? '  [' + note + ']' : '')); } };

const src = fs.readFileSync(HTML, 'utf8');

// ===== H 结构锚 =====
T('H1 骨架含页签栏容器', src.includes('<nav id="nav"></nav><div id="ptabs"></div><main id="main"></main>'), '');
T('H2 页签栏样式存在', src.includes('#ptabs{display:none') && src.includes('#ptabs.on{display:flex}'), '');
T('H3 go() 已开页签切回短路（先切显再改hash，不重渲染）', src.includes("if(_mainReal&&PT.views[TAB]&&PT.cur!==TAB){ptShow(TAB);ptHash(agvCurHash());UiTune.renderNav();UiTune.enter(TAB);navBadge(window._lastRed||0);ptSave();return}"), ''); // ㊵v354b 旧序hash在显示前触发→二次go覆盖现场/首击被吞，已修
T('H4 go() 首次进入建容器（先建显再改hash）', src.includes('if(_mainReal){ptEnsure(TAB);ptShow(TAB);ptHash(agvCurHash());UiTune.renderNav();UiTune.enter(TAB);navBadge(window._lastRed||0);ptSave();_ptRun=TAB}'), ''); // ㊵v359c 行尾追加执行窗标记，前缀语义不变
T('H4b ptHash 回声计数助手存在（晚到旧目标回放核销）', src.includes('function ptHash(h){if((location.hash||\'\').slice(1)!=h){_ptHashN++;location.hash=\'#\'+h}}'), '');
T('H4c ptGo 点当前页签=无操作（不重渲染不清输入）', src.includes('function ptGo(k){if(k===PT.cur)return;'), '');
T('H5 showApp 启用代理并恢复页签清单', src.includes("if(!_mainReal){_mainReal=document.getElementById('main');ptLoad();ptProxy()}ptRender();"), '');
T('H6 ptGo 前重过页面权限（收紧即时生效）', src.includes("if(k!=='me'&&!pageOk(k)){ptClose(k);T('⛔ 无权访问该页面，请联系管理员开通');return}"), '');
T('H7 概览钉住不可关', src.includes("function ptClose(k){if(k==='dash')return"), '');
T('H8 页签清单落 sessionStorage（每标签独立）', src.includes("sessionStorage.setItem('ck_ptabs',JSON.stringify(PT.list))"), '');
T('H9 $ 代理只劫持 #main，其余选择器原样', src.includes("window.$=(s)=>{if(s!=='#main')return document.querySelector(s);const pr=new Proxy(m,{get,set});pr._ptV=PT.views[_ptRun||PT.cur]||null;return pr}"), ''); // ㊵v359c 绑定优先执行窗标记（v359b调用时绑定语义保留，语义不变：只劫持#main）
T('H10 静默刷新滚动枚举直连当前页容器（不走代理）', src.includes("if(typeof PT!=='undefined'&&PT&&PT.views&&PT.cur)r=PT.views[PT.cur]||null"), '');
T('H11 renderNav 联动页签栏重绘', src.includes("if (typeof ptRender === 'function') ptRender()"), '');
// v353 会话锚不被破坏
T('H12 v353 每标签会话锚仍在', src.includes("let TK=sessionStorage.getItem('ck_tab_tok')||localStorage.getItem('ck_tok')") && src.includes('function logout(){out()}'), '');
// perm_v321 H5 守卫锚不被破坏
T('H13 v321 go() 页面守卫锚仍在', src.includes("if(TAB!=='me'&&!pageOk(TAB)){T('⛔ 无权访问该页面，请联系管理员开通');"), '');
// ===== ㊵v359b 异步渲染串页修复锚（pgParts先await再写#main，切页后晚到写入曾落进别页签）=====
T('H14 v359b 代理调用时绑定容器（getter/setter 认 t._ptV）', src.includes('const v=t._ptV||PT.views[PT.cur]') && src.includes('pr._ptV=PT.views[_ptRun||PT.cur]||null;return pr'), ''); // ㊵v359c 绑定式升级执行窗，getter锚不变
T('H15 v359b ptShow 只挂当前页、隐藏页摘出文档', src.includes("if(x===k){v.style.display='';if(!v.parentNode&&_mainReal)_mainReal.appendChild(v)}else{v.style.display='none';if(v.parentNode)v.remove()}"), '');
T('H16 v359b ptEnsure 新建容器只登记不挂载', src.includes("d.style.display='none';PT.views[k]=d;") && !src.includes("d.style.display='none';_mainReal.appendChild(d);PT.views[k]=d;"), '');
// ===== ㊵v359c 串页第二通道根治锚（await后重新调$()写整页：执行窗标记+晚到路由+切走清空+空容器补渲）=====
T('H17 v359c 执行窗/最近渲染页标记与 setter 晚到路由', src.includes('let _ptRun=null,_ptLastK=null;') && src.includes('if(!v)v=PT.views[_ptRun||_ptLastK||PT.cur]') && src.includes('_ptLastK=v.dataset.pt'), '');
T('H18 v359c ptStale 命中清空容器（切走不留灰骨架）', src.includes("function ptStale(k){if(!(_mainReal&&PT.cur!==k&&PT.views[k]))return false;PT.views[k].innerHTML='';return true}"), '');
T('H19 v359c ptGo 空容器自动补渲 + ptRefill 执行窗', src.includes('if(!PT.views[k].innerHTML)ptRefill(k)') && src.includes('_ptRun=k;try{const p=f();if(p&&p.catch)p.catch(()=>{})}finally{Promise.resolve().then(()=>{if(_ptRun===k)_ptRun=null})}'), '');
T('H20 v359c go() 进入置执行窗、微任务按发起页清、失败提示页绑', src.includes('ptSave();_ptRun=TAB}') && src.includes('const _pk=TAB;') && src.includes('Promise.resolve().then(()=>{if(_ptRun===_pk)_ptRun=null})') && src.includes('if(_mainReal&&PT.cur!==_pk)return;'), '');
T('H21 v359c ptDrop 清路由标记（晚到写入不落已关页）', src.includes('if(_ptLastK===k)_ptLastK=null;if(_ptRun===k)_ptRun=null'), '');
T('H22 v359c 整页晚到写入点守卫齐全', ['dash', 'parts', 'inv', 'net', 'insp', 'short', 'reqs', 'flow', 'ledger', 'queue', 'ctn', 'dict', 'proj', 'ana', 'agv', 'admin'].every(k => src.includes("ptStale('" + k + "')")), '');

// ===== V 沙箱行为：抽 PT 段真实代码执行 =====
const i0 = src.indexOf('let PT={');
const i1 = src.indexOf('// ===== ㉖v52 静默刷新调度器');
if (i0 < 0 || i1 < 0 || i1 <= i0) { T('V0 PT 段抽取', false, 'i0=' + i0 + ' i1=' + i1); }
else {
  const seg = src.slice(i0, i1);
  // 最小 DOM mock：元素=普通对象+children；document.querySelector 按 id 找
  const mkEl = (id) => ({ id, innerHTML: '', className: '', style: {}, dataset: {}, children: [], _removed: false, parentNode: null, // ㊵v359b 新 ptShow/ptEnsure 判 parentNode，mock 须自带（旧 appendChild 会补上，未挂载时须为 null）
    appendChild(c) { this.children.push(c); c.parentNode = this; return c; },
    remove() { this._removed = true; if (this.parentNode) this.parentNode.children = this.parentNode.children.filter(x => x !== this); this.parentNode = null; }, // 真实DOM remove()会清parentNode，mock同语义
    querySelector() { return null; }, querySelectorAll() { return []; },
    classList: { _s: new Set(), contains(c) { return this._s.has(c); }, add(c) { this._s.add(c); }, remove(c) { this._s.delete(c); } } });
  const els = { main: mkEl('main'), ptabs: mkEl('ptabs'), app: mkEl('app') };
  const store = {};
  const ctx = {
    console,
    TABS: [['dash', '📊 概览'], ['reqs', '📋 领料单'], ['ledger', '📦 货位账本'], ['flow', '🌊 流水在线'], ['queue', '🚦 备料看板'], ['ctn', '🗃 容器管理'], ['parts', '🧩 零件档案'], ['proj', '📦 项目'], ['short', '🧯 缺料反馈']],
    TAB: 'dash', U: { name: 'x', features: {} },
    document: { getElementById: (id) => els[id] || null, querySelector: (s) => els[String(s).replace('#', '')] || null, createElement: () => mkEl('') },
    sessionStorage: { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); }, removeItem: (k) => { delete store[k]; } },
    location: { hash: '' },
    window: {},
    pageOk: () => true,
    agvCurHash: () => ctx.TAB,
    UiTune: { renderNav() {}, enter() {} },
    T: () => {},
    go: (k) => { ctx.__goCalled = k; }, // 记录回落 go 调用（沙箱不执行真 go）
    setTimeout, clearTimeout,
  };
  // ㊵v359c ptRefill 按名取页函数：沙箱注入记录桩（真实页函数不在 PT 段内）
  for (const n of ['pgDash', 'pgMe', 'pgReqs', 'pgShort', 'pgQueue', 'pgLedger', 'pgCtn', 'pgParts', 'pgProj', 'pgFlow', 'pgInv', 'pgFix', 'pgInsp', 'pgAgv', 'pgRpt', 'pgAna', 'pgExp', 'pgDict', 'pgTrace', 'pgFool', 'pgNet', 'pgAdmin']) ctx[n] = () => { ctx.__refill = (ctx.__refill || []).concat(n); };
  ctx.window = ctx; // window.$ 赋值落到 ctx
  vm.createContext(ctx);
  (async () => { try { // ㊵v359c 补渲执行窗靠微任务清，断言需 await 让出事件循环
    vm.runInContext(seg + '\n;globalThis.__x={get PT(){return PT},PT_MAX,ptEnsure,ptShow,ptDrop,ptGo,ptClose,ptCloseOthers,ptRender,ptLoad,ptSave,ptProxy,ptView,ptHash,getHashN:()=>_ptHashN,setHashN:(n)=>{_ptHashN=n},setMainReal:(m)=>{_mainReal=m},getMainReal:()=>_mainReal,ptStale,ptRefill,setRun:(v)=>{_ptRun=v},getRun:()=>_ptRun,setLastK:(v)=>{_ptLastK=v},getLastK:()=>_ptLastK};', ctx, { timeout: 5000 });
    const X = ctx.__x;
    X.setMainReal(els.main);
    T('V0 PT 段沙箱执行成功', !!X, '');

    // 代理：写入落当前页容器，不碰真身
    X.ptEnsure('dash'); X.ptShow('dash'); X.ptProxy();
    ctx.$('#main').innerHTML = '<b>dash-content</b>';
    T('V1 $ 代理写入落当前页容器', X.ptView('dash').innerHTML === '<b>dash-content</b>' && els.main.innerHTML === '', 'main.innerHTML=' + els.main.innerHTML);
    T('V2 非 #main 选择器不受代理影响', ctx.$('#ptabs') === els.ptabs, '');

    // 开第二页：渲染互不串
    X.ptEnsure('reqs'); X.ptShow('reqs'); ctx.TAB = 'reqs';
    ctx.$('#main').innerHTML = '<b>reqs-filter-kept</b>';
    T('V3 第二页渲染落自己容器', X.ptView('reqs').innerHTML === '<b>reqs-filter-kept</b>', '');
    T('V4 第一页现场未被覆盖', X.ptView('dash').innerHTML === '<b>dash-content</b>', '');
    T('V5 隐藏页 display=none 当前页显示', X.ptView('dash').style.display === 'none' && X.ptView('reqs').style.display === '', '');

    // 切回：ptGo 不重渲染（容器内容原样）、TAB 同步、清单入 sessionStorage
    X.ptGo('dash');
    T('V6 ★切回已开页签内容原样（不重渲染）', X.ptView('dash').innerHTML === '<b>dash-content</b>' && X.ptView('dash').style.display === '', '');
    T('V7 切回同步 TAB 与当前页', ctx.TAB === 'dash' && X.PT.cur === 'dash', '');
    T('V8 页签清单已记忆', JSON.parse(store.ck_ptabs || '[]').includes('reqs'), 'ck_ptabs=' + store.ck_ptabs);

    // 概览不可关 + 关当前页落点
    X.ptClose('dash');
    T('V9 概览钉住不可关', X.PT.list.includes('dash') && !!X.ptView('dash'), '');
    X.ptGo('reqs'); X.ptClose('reqs');
    T('V10 关当前页→落回剩余页且容器已丢弃', X.PT.cur === 'dash' && !X.ptView('reqs') && !X.PT.list.includes('reqs'), 'cur=' + X.PT.cur);

    // 上限淘汰：连开超过 PT_MAX，概览始终保留
    for (const k of ['ledger', 'flow', 'queue', 'ctn', 'parts', 'proj', 'short']) { X.ptEnsure(k); X.ptShow(k); }
    T('V11 超上限自动淘汰（≤8）且概览保留', X.PT.list.length <= X.PT_MAX && X.PT.list.includes('dash'), 'list=' + X.PT.list.join(','));
    T('V12 淘汰页容器同步移除（无僵尸DOM）', Object.keys(X.PT.views).length === X.PT.list.length, 'views=' + Object.keys(X.PT.views).length + ' list=' + X.PT.list.length);

    // 清其他：只留概览+当前
    X.ptCloseOthers();
    T('V13 清其他只留概览与当前页', X.PT.list.length === 2 && X.PT.list.includes('dash') && X.PT.list.includes(X.PT.cur), 'list=' + X.PT.list.join(','));

    // 权限收紧：ptGo 复核失败→关页签+提示
    ctx.pageOk = () => false;
    X.ptEnsure('flow'); X.ptShow('flow'); ctx.TAB = 'flow';
    let toasted = 0; ctx.T = () => { toasted++; };
    X.ptGo('flow'); // ㊵v354b 点当前页签=无操作（不再回落go重渲染）
    X.ptEnsure('ledger'); // 开新页后从别处切回 flow 应被拦
    X.ptShow('ledger'); ctx.TAB = 'ledger';
    X.ptGo('flow');
    T('V14 ★权限收紧后切回被拦且页签关闭', !X.PT.list.includes('flow') && toasted >= 1, 'toasted=' + toasted);
    ctx.pageOk = () => true;

    // ptLoad：恢复记忆清单（过滤未知键、概览必在）
    store.ck_ptabs = JSON.stringify(['reqs', 'ghostkey', 'ledger']);
    X.PT.list = ['dash'];
    X.ptLoad();
    T('V15 刷新恢复清单：滤未知键+概览必在', X.PT.list[0] === 'dash' && X.PT.list.includes('reqs') && !X.PT.list.includes('ghostkey'), 'list=' + X.PT.list.join(','));

    // ptRender：单页签不显示栏，多页签显示
    X.PT.list = ['dash']; X.PT.cur = 'dash'; X.ptRender();
    const hideCls = els.ptabs.className;
    X.PT.list = ['dash', 'reqs']; X.ptRender();
    T('V16 页签栏单页隐藏多页显示', hideCls === '' && els.ptabs.className === 'on', '');
    T('V17 页签栏含关闭钮与清其他', els.ptabs.innerHTML.includes('ptClose') && els.ptabs.innerHTML.includes('ptCloseOthers'), '');

    // ===== ㊵v354b 单击即切/不清现场/回声核销 =====
    X.ptEnsure('dash'); X.ptShow('dash'); ctx.TAB = 'dash';
    X.ptView('dash').innerHTML = '<b>typed-input-kept</b>';
    ctx.__goCalled = null; const hn0 = X.getHashN();
    X.ptGo('dash');
    T('V18 ★点当前页签=无操作：不回落go、不重渲染、输入原样', ctx.__goCalled === null && X.ptView('dash').innerHTML === '<b>typed-input-kept</b>' && X.getHashN() === hn0, 'goCalled=' + ctx.__goCalled);
    X.ptHash('reqs');
    T('V19 ptHash 改地址并计回声数（供监听核销晚到回放）', ctx.location.hash === '#reqs' && X.getHashN() === hn0 + 1, 'hash=' + ctx.location.hash + ' n=' + X.getHashN());
    X.ptHash('reqs');
    T('V20 同值改地址不重复计数', X.getHashN() === hn0 + 1, 'n=' + X.getHashN());

    // ===== ㊵v359b 异步渲染串页修复：代理调用时绑定容器 + 隐藏页摘出文档 =====
    X.ptEnsure('parts'); X.ptShow('parts'); ctx.TAB = 'parts';
    const late = ctx.$('#main'); // pgParts 式：先拿代理再 await，取数期间用户切走
    X.ptGo('dash');
    late.innerHTML = '<b>parts-late-render</b>';
    T('V21 ★晚到渲染写回发起页容器（不串进当前页）', X.ptView('parts').innerHTML === '<b>parts-late-render</b>' && X.ptView('dash').innerHTML !== '<b>parts-late-render</b>', 'parts=' + X.ptView('parts').innerHTML.slice(0, 30) + ' dash=' + X.ptView('dash').innerHTML.slice(0, 30));
    X.ptGo('parts'); // 此刻 parts 为当前页，取代理后切走——模拟 ppSearch 式晚到读取
    const lateGet = ctx.$('#main');
    X.ptGo('dash');
    T('V22 ★晚到读取也绑定发起页（innerHTML/getter 同源）', lateGet.innerHTML === '<b>parts-late-render</b>', 'got=' + String(lateGet.innerHTML).slice(0, 30));
    T('V23 ★隐藏页已摘出文档树（全局id查找不会串页）', !X.ptView('parts').parentNode && !!X.ptView('dash').parentNode, '');
    X.ptGo('parts');
    T('V24 切回挂回文档且现场原样', !!X.ptView('parts').parentNode && X.ptView('parts').innerHTML === '<b>parts-late-render</b>' && !X.ptView('dash').parentNode, '');

    // ===== ㊵v359c 第二通道：await后重新调$()写整页——执行窗标记+晚到路由+切走清空+空容器补渲 =====
    X.setRun('parts'); // 模拟 go() 进入分支置执行窗
    const pRun = ctx.$('#main');
    X.setRun(null); // 微任务清窗后再取代理也应钉在发起页（同步段语义）
    X.ptGo('dash');
    pRun.innerHTML = '<b>run-window-write</b>';
    T('V25 ★执行窗内取的代理钉在发起页（清窗+切走后写入不串）', X.ptView('parts').innerHTML === '<b>run-window-write</b>' && X.ptView('dash').innerHTML !== '<b>run-window-write</b>', '');
    // pgDash 式：await 完成后才重新调 $()——此刻 PT.cur 已是别页，必须靠 ptStale 守卫拦下（v359c 第二通道根治）
    X.ptGo('parts');
    ctx.$('#main').innerHTML = '<b>parts-sync-skeleton</b>'; // parts 同步骨架
    X.ptGo('dash');
    const dashBefore = X.ptView('dash').innerHTML;
    if (!X.ptStale('parts')) ctx.$('#main').innerHTML = '<b>parts-async-late</b>'; // 页面函数守卫式晚到写入
    T('V26 ★await后重取$()的晚到整页写入被守卫拦下（不覆盖当前页）', X.ptView('dash').innerHTML === dashBefore && X.ptView('parts').innerHTML === '', 'dash=' + String(X.ptView('dash').innerHTML).slice(0, 30));
    // ptStale：命中清空容器（灰骨架不留），未切走不动内容
    T('V27 ★ptStale 切走命中→清空该页容器', X.ptStale('parts') === true && X.ptView('parts').innerHTML === '', '');
    X.ptGo('parts');
    ctx.$('#main').innerHTML = '<b>parts-live</b>';
    T('V28 ptStale 当前页不命中不清内容', X.ptStale('parts') === false && X.ptView('parts').innerHTML === '<b>parts-live</b>', '');
    // 空容器补渲：开页时取数未完成即切走（容器空），切回自动调页函数
    X.ptEnsure('flow'); X.ptShow('flow'); ctx.TAB = 'flow'; // flow 容器空（模拟 pgFlow await 中被切走）
    X.ptGo('dash');
    ctx.__refill = [];
    X.ptGo('flow');
    T('V29 ★切回空容器自动补渲（调用对应页函数）', (ctx.__refill || []).includes('pgFlow'), 'refill=' + JSON.stringify(ctx.__refill));
    await Promise.resolve(); // 让补渲的微任务清窗先跑
    T('V30 补渲执行窗微任务即清（不影响后续操作）', X.getRun() === null, 'run=' + X.getRun());
    X.ptGo('dash');
    ctx.__refill = [];
    X.ptGo('parts'); // parts 有内容：保现场，不补渲
    T('V31 ★有内容切回不重渲染不补渲', (ctx.__refill || []).length === 0 && X.ptView('parts').innerHTML === '<b>parts-live</b>', '');
    // ptDrop 清标记：晚到写入不落已关页
    X.setLastK('ctn'); X.setRun('ctn');
    X.ptDrop('ctn');
    T('V32 ptDrop 清执行窗与最近页标记', X.getLastK() !== 'ctn' && X.getRun() !== 'ctn', 'lastK=' + X.getLastK() + ' run=' + X.getRun());
  } catch (e) {
    T('V0 PT 段沙箱执行成功', false, e && e.message);
  } })().then(() => { console.log('\n结果: ' + pass + ' 过 / ' + fail + ' 挂'); process.exit(fail ? 1 : 0); }); // ㊵v359c 汇总等沙箱异步断言跑完
}

// ===== F 全量内联语法闸（console.html 改动铁律） =====
{ const blocks = [...src.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);
  let okAll = true, err = '';
  for (const b of blocks) { try { new Function(b); } catch (e) { okAll = false; err = e.message; break; } }
  T('F1 全量内联 JS 语法闸（' + blocks.length + ' 块）', okAll, err); }

if (i0 < 0 || i1 < 0 || i1 <= i0) { console.log('\n结果: ' + pass + ' 过 / ' + fail + ' 挂'); process.exit(fail ? 1 : 0); } // ㊵v359c 沙箱未跑才在此收口；正常路径由异步断言完成后收口