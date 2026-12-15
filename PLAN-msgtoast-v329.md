# v329 网页消息显示治理：「显示不全+信息有问题」实锤修复

日期：2026-12-15
现场：12-14 15:08 截图——领料页底部绿色弹窗「🔥 急料单 LL208TEST0001（测试物料员），」
文案被拦腰截断；且 LL208TEST0001 是并发测试夹具单号，生产账本中该单与通知均已不存在。

## 根因（三层）
1. **显示不全**：两条实时通知通道（主 SSE esSSE / 推送中心 pushHubStart）弹窗前
   `slice(0,28)` 硬截 28 字符；toast 样式单行 nowrap 无换行。全文其实都在
   db.notifications 与消息中心抽屉里，只有弹窗层被裁。
2. **旧消息反复弹（信息有问题·其一）**：推送中心 push_server.js 重连按 since 补漏
   （ring 500 条），网页 _pushSeq 不持久化→每次刷新/重连 since=0 全量补发；
   网页把补漏旧消息逐条当新消息弹窗。推送中心进程长期不重启时，ring 里可残留
   数月前测试期通知（LL208TEST0001 即此类孤儿），于是「早已不存在的测试单」反复弹。
3. **孤儿通知无标识（信息有问题·其二）**：单据取消/删除/清理后通知仍原样展示，
   点「前往处理」打开空抽屉（openReqById 不校验存在性），用户看到的就是「信息有问题」。

## 改动（最小）
- console.html `.toast`：max-width:min(92vw,600px)+pre-wrap+break-word，长消息换行全文。
- console.html `T(m,g,fn)`：第三参=点击回调（看全文），无回调行为与旧版逐字一致；
  有回调时停留 6.5s。
- console.html 新增 `msgDetailText(n)`：弹窗点击→全文详情（与消息中心行点击同口径），
  路由按钮经 window._toastN 临时数组传对象，杜绝属性转义隐患。
- console.html pushHubStart：`_pushConnAt` 记录连接时刻；补漏消息（time 早于连接时刻-3s）
  只刷角标/抽屉**不弹窗**；实时新消息全文弹窗+点击看全文。esSSE 通道同步去截断+点击全文。
- console.html `openReqById`：拉单后校验存在性，不存在→明确 toast「关联单据已不存在…仅
  作历史留痕」，不开空抽屉。
- console.html `msgDetail`/列表行：服务端 reqAlive=false 时详情隐藏「前往处理」+加留痕
  说明；列表行置灰+删除线+「⚠️单据已失效」标签（历史仍可查看）。
- server.js `/api/notifications/history` 与 `/unread`：响应附加 reqAlive（reqId 是否仍在
  requisitions），只增字段不改存储、不改已读语义、不改 to 过滤口径。
- test_pushlamp_v298.js：新增 M1-M8 防回退锚点（去截断/新鲜度闸/onopen 时刻/toast 换行与
  回调/全文函数/孤儿提示/服务端双接口标记/置灰禁跳转）。
- test_shortage_loop_v178.js / test_urgent_v199e.js：收尾改 killAndWait 整树终止
  （v327/v328 同族：裸 kill 杀不掉 agent_host 包装壳→孤儿占口→下轮「端口已被占用」假失败）。

## 不改动
- 推送中心 push_server.js 的补漏语义（晚开不丢消息是设计目标），治理落在网页弹窗层。
- 通知存储、已读语义、NGRP 分组、notifRoute 路由表、PDA 同源转发全部不动。

## 验证
- node --check server.js / 两测试文件通过。
- 门禁串行四套全 PASS：pushlamp_v298（含 A8 全量内联语法闸+M1-M8）、readone_v232、
  shortage_loop_v178、urgent_v199e。
- 首批 shortage_loop/urgent  TIMEOUT 定性：8462/8831 被上批裸 kill 遗留孤儿占用
  （CommandLine 核实=server.js 测试实例，PID 31484/13252 已 taskkill /T /F 清场）；
  单跑复现「端口已被占用：本实例为多余副本」实锤，非代码回归。

## 生效条件
- 服务端重启 HSWmasServer 加载新 server.js+console.html（另行请示）；浏览器强刷清缓存。
- 推送中心 ring 残留旧通知无需处理：网页新鲜度闸已保证补漏不弹窗。

## 提交
- 独立 commit，不推送（用户未要求）。v329 已提交=141e74d（其下 014faf6=v328）。

## v329b 追加：测试通知外溢源头保险丝（用户拍板「加上」）
- 根因补全：测试实例虽 DATA_DIR 隔离，但 notify→pushHubForward 读真实参数 pushUrl，
  假通知（LL208TEST0001/测试物料员=test_concurrency_v208.js L42 虚构夹具）进了共享
  推送中心 ring，重连补漏反复弹。线上账号表实查无「测试物料员」账号/单据/通知（均0）。
- 已落：server.js pushHubForward 函数体首行加
  `if (process.env.SELFTEST_NO_LIVE === '1') return; /* ㉞v329b ... */`
  （在 `if (!P().pushOn) return;` 之前；同 L12546 禁建WMAS任务保险丝族）。
- 待办：
  1. test_pushlamp_v298.js buildCtx 的 ctx 注入 `process: { env: {} }`
     （锚行 `P: () => ({ pushOn, pushUrl, pushKey }),` 之后）——沙箱无 process 会
     ReferenceError 打断 T3/T6 既有断言。
  2. T8 断言行后加 T9：buildCtx 后 `ctx.process.env.SELFTEST_NO_LIVE='1'` →
     __fwd 零请求。
  3. M8 断言行后加 M9：SRC.includes("if (process.env.SELFTEST_NO_LIVE === '1') return; /* ㉞v329b")。
  4. node --check server.js/test_pushlamp_v298.js → 串行门禁四套：
     pushlamp_v298 / params_v322 / shortage_loop_v178 / urgent_v199e 全绿。
  5. 独立 commit（server.js+test_pushlamp_v298.js+本PLAN），不推送。
- 红线不变：8099=PID23576 勿动；不重启 HSWmasServer 除非用户明说；用户已说「不要推送了」。
- 门禁命令：cwd=D:/work_app/scan_station/server，
  export PATH="$PATH:/c/Users/周小亚/AppData/Local/Qianwen/User Data/qwen-agent/resources/runtimes/python/3.14.6"，
  node selftest_ci_runner.js --only=完整文件名（串行）。
- 逐字锚（test_pushlamp_v298.js，改前先 Read 对应行段）：
  - buildCtx 注入锚行：`    P: () => ({ pushOn, pushUrl, pushKey }),`
    其后插一行：`    process: { env: {} }, /* ㉞v329b 沙箱注入空env：保险丝读process.env，缺注入ReferenceError打断T3/T6 */`
  - T8 锚行：`  C('T8 关开关 forward 零请求', calls.length === 0);`
    其后插 T9：calls.length=0; ctx=buildCtx(1,'http://h:8100','',makeHttp(()=>{}));
    ctx.process.env.SELFTEST_NO_LIVE='1'; ctx.__fwd({type:'x',text:'y'});
    C('T9 测试保险丝 forward 零请求', calls.length===0);
  - M8 锚行：`  C('M8 失效消息置灰删除线+详情禁跳转', HTML.includes("n.reqAlive===false?'opacity:.5'") && HTML.includes('notifRoute(n,true)&&n.reqAlive!==false') && HTML.includes('⚠️单据已失效'));`
    其后插 M9：C('M9 测试保险丝源码锚（v329b）', SRC.includes("if (process.env.SELFTEST_NO_LIVE === '1') return; /* ㉞v329b"));
- server.js 已落保险丝逐字：
  `    if (process.env.SELFTEST_NO_LIVE === '1') return; /* ㉞v329b 测试保险丝（同12546禁建WMAS任务族）：隔离测试的假通知（LL208TEST0001/测试物料员）不得进共享推送中心——ring残留后被网页重连补漏反复弹实锤 */`
  位置：pushHubForward 函数体首行（`if (!P().pushOn) return;` 之前）。
- v329 已交付内容回顾（141e74d）：toast 全文换行+T(m,g,fn)点击回调+msgDetailText；
  _pushConnAt 新鲜度闸补漏不弹窗；esSSE 去截断；openReqById 存在性校验；
  reqAlive 双接口+置灰删除线+详情禁跳转；v178/v199e killAndWait 收尾。
- 用户最新指令：「加上」（保险丝）；此前「不要推送了」→只本地 commit。