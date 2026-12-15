# PLAN v326 派车节奏总闸 dispatchGapSec（用户需求：调度器派车快慢可调，参数设置里可设）

## 需求与方案（已实施）
新参数 dispatchGapSec「派车最小间隔」：调度节奏组，0~600秒，默认0=现状（站台一空就发）。
相邻两单真实下发的最小间隔；只拦排队调度器与移库补发；人工一键叫车/接单即派/检验盘点发车不受限。
与 pollSec（多久看一次）、batch（一轮最多发几单）配合。保存即时生效（P()现读+startRcsTimer已有）。
前端参数页动态渲染 PARAMS，无需改 console.html。内存态冷却（_lastLiveDispatch），重启清零不落盘。

## server.js 已完成改动（node --check 通过）
1. PARAMS 表 batch 行后新增 dispatchGapSec 定义（grp调度节奏/min0/max600/d0，tip含㉜v326）。
2. tryDispatchTransfer 定义前新增助手：
   let _lastLiveDispatch = 0;
   function dispatchCoolLeft(nowMs) { const g = Number(P().dispatchGapSec) || 0; if (g <= 0 || !_lastLiveDispatch) return 0; return Math.max(0, _lastLiveDispatch + g * 1000 - nowMs); }
   function dispatchCoolMark() { _lastLiveDispatch = Date.now(); }
3. agvDispatch 排队循环：`if (live && dispatchCoolLeft(nowMs) > 0) return;`（assigned 声明前）；
   循环内 dispatchOne 后：`if (live && dispatchCoolLeft(Date.now()) > 0) break;`
4. 移库补发：`if (tq.length && dispatchCoolLeft(nowMs) <= 0) {`；
   循环内：`if (dispatchCoolLeft(Date.now()) > 0) break;`
5. dispatchOne 成功记账：`if (r && r.ok) { dispatchCoolMark(); stnBook[stn] = ...`
6. tryDispatchTransfer 成功记账：`if (r.ok) { if (typeof dispatchCoolMark === 'function') dispatchCoolMark(); flow.n++; ...`
   （typeof 守卫=vm 抽函数测试 test_transfer_v196/test_autostn_v198e 的 ctx 无此助手时跳过）
注意：tryDispatchTransfer 函数体内【没有】冷却闸（人工即时提交也走它，不能误限）；闸在 agvDispatch 补发循环层。

## 新测试（已全绿）
server/test_dispatchgap_v326.js：PORT=8526（env DISPATCHGAP_V326_PORT），tag dg326，
账号 dg326_adm/safe/core，密码 Dg326#Pass1。A组 vm 真跑冷却助手9断言；B组隔离实例参数接口12断言
（元数据/保存45/越界601与-1拒/日常档403点名/复位/导出90/导入120/历史留痕）；C组静态锚点8条。
门禁单跑 PASS 21s。

## 门禁现状（cwd=server，PATH加python运行时，PER_TIMEOUT_MS=180000）——全绿
✅ test_dispatchgap_v326 / test_params_v322 / test_transfer_v196 / test_transfer_v297
✅ test_auth_yield_v161 / test_autostn_v198e（修复收尾后复跑 PASS 10s）
✅ test_sched_l0_v142（修复收尾后与 v326/params 三套串行 PASS 47s）

## 超时根因与修复（已收口，既有测试债非 v326 引入）
- 根因：agent_host.exe 包装进程下裸 kill 只杀外壳 → 真实 node 孤儿占固定端口+持继承管道
  → runner 等 close 永不来 → 180s TIMEOUT。baseline 无豁免（grep 无匹配）=非既有豁免债。
- 孤儿实锤与清场：18171/PID21576（auth_yield 固定口）、8372/PID30968（sched_l0 固定口）、
  8736/PID33672（autostn 随机口）、PID1860（无监听残留实例）——均经 CommandLine 核实为本仓库
  server.js 测试实例后 taskkill /T /F 整树清除；生产 node 与遗留 PID4556 未触碰。
- 修复：三套件收尾统一改 killAndWait 模式（win32 taskkill /PID /T /F + once('exit') + 15s unref 兜底，
  非 win32 保留 SIGKILL），与 test_netenv_v325 同款：
  test_auth_yield_v161.js L173 段、test_autostn_v198e.js L137 段、test_sched_l0_v142.js L170 finally。

## 剩余步骤
⑥独立 commit（server.js+test_dispatchgap_v326.js+三测试收尾修复+本PLAN，中文信息，**不推送**）；
⑦汇报（生效需重启 HSWmasServer 由用户决定）。

## 长期约束
回复中文；工具前先一句说明；不弹窗直接执行；不推送；版本240不动；server.js 行中注释只用 /* */；
Edit前先Read；门禁--only完整文件名串行；密码严禁入网页/台账/回复。
HEAD=2e7308b（v325b台账已提交未推送）；上一提交3dba3a5（v325七文件）。
门禁命令：export PATH="$PATH:/c/Users/周小亚/AppData/Local/Qianwen/User Data/qwen-agent/resources/runtimes/python/3.14.6" && PER_TIMEOUT_MS=180000 node selftest_ci_runner.js --only=<文件名>