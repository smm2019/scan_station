# PLAN v327 异步漏网异常治理（用户截图两条「未捕获」：解决异常+不能捕获问题）

## 现场实锤与根因
1. 12-15 09:10 PDA-17977（v240 宋明明）：未捕获 PlatformException(AndroidAudioError, MEDIA_ERROR_UNKNOWN what:-38)。
   根因两层：①播放器命令重入竞态——stop/setReleaseMode/play 原生侧不许交错，两路播报叠发即非法态 -38；
   ②setReleaseMode 两处裸奔（拼播 L355 旧/离线 L619 旧）无 catchError；且错误从 audioplayers 5.2.1
   插件内部事件流抛出时调用点 catch 接不住 → 逃逸到 platformDispatcher.onError 记「未捕获」。
   v312 只守卫了 stop/play 的 Future，没消重入竞态、没守卫 setReleaseMode → 12-15 仍复现。
2. 12-14 17:20/17:32 PDA-75948（v239 金先发）：Null check … State.setState ← _showShortShareSheet
   匿名闭包（requisition_page.dart:2419/2401 旧行号）。根因：面板关闭销毁后快照异步核算才回来，
   rebuild 钩子仍持已销毁 State 的 setState（_element! 空断言）→ 空崩溃。

## 改动（三个 lib 文件 + 新测试）
- lib/notify_service.dart（part of main.dart）：
  * 顶部新增 _audioChain/_audioSerial<T>（链只排队不传错）+ _audioErr（LocalLog.err('音频',…)留痕）。
  * 拼播：stop/setReleaseMode/play 三步入 _audioSerial；setReleaseMode 挂 catchError；play 守卫改留痕。
  * 离线 speak：三步整体入 _audioSerial；保留「先挂守卫再 await pf.timeout(3s)」v312 语义。
  * VoicePack.stop：入队列 + catchError 留痕（停止不与在途 play 交错）。
- lib/requisition_page.dart（_showShortShareSheet）：
  * var sheetAlive = true；rebuild 钩子改 if (sheetAlive && c2.mounted) setS。
  * loadTask 整体 try/catch：抛错=gapFail 降级裸模板（noData），不卡"正在核算"、不逃逸；
    就绪刷面板带 if (sheetAlive)；loadTask.catchError 兜底接收者。
  * refreshPreview 的 buildFeed.then 加 sheetAlive 检查 + catchError 留痕('缺料分享预览')。
  * showModalBottomSheet(...).whenComplete：sheetAlive=false; rebuild=null（含下滑dismiss/返回键）。
- lib/main.dart：
  * main 改 runZonedGuarded 包 _boot()（原 main 体改名 _boot，启动顺序未动）；zone 回调
    LocalLog.err('未捕获zone') 后 platformDispatcher.onError?.call(e,s) 空安全转交（不吞异常）。
  * 全局 onError 钩子：AndroidAudioError/MEDIA_ERROR 归类 '音频' 留痕，其余仍 '未捕获'；return true 不变。
- server/test_asyncguard_v327.js：20 锚点（A1-A7 语音串行/守卫/无裸setReleaseMode；B1-B7 面板存活；
  C1-C5 zone/分流/return true/启动顺序）。首跑 C4 窗口120太窄误报→改锚音频分流段全绿。

## 验证
- 本地 dart analyze（/d/flutter/bin/cache/dart-sdk.old1/bin/dart.exe，--no-fatal-warnings）：
  三文件 79 error 全为 Isar 生成码缺失环境噪声（uri_has_not_been_generated/undefined_*），
  过滤后真错误 0；曾报 unchecked_use_of_nullable_value（onError 直调）→ 改 ?.call 清零。
  warning/info 均既有无关行。CI 闸 flutter analyze --no-fatal-infos --no-fatal-warnings 只 error 致红。
- 门禁：test_asyncguard_v327 PASS；test_wmas_auth_v160/test_pickpicker_v188 PASS；
  19 个引用 requisition_page/main.dart 的套件串行复跑（后台 proc_1090，结果待收）。

## 回归挂死根因（19 套件批复跑两次均挂，已 kill 批进程并清孤儿）
- 主因A【裸 kill 同族缺陷】：8 个老套件收尾 srv.kill() 只杀 agent_host 外壳→孤儿占固定端口+持管道
  → runner 等 close 永不来→180s TIMEOUT；下一套件撞同端口→"服务未就绪"路径又裸 kill→连环挂。
  待修清单（kill 点行号=改前）：
  * test_req_boxes_v128.js L46(!up) L76(正常收尾)；PORT 8372
  * test_req_suggest_v137.js L62(!up) L99(srv2) L113(srv)；PORT 8402/8403
  * test_recon_log_v127.js L42(!up) L88；PORT 8371
  * test_conc_scan_v168.js L59(!up) L198(finally)；PORT 8372
  * test_ghost_v276.js L26(!up) L58(finally)；PORT 8473；★体内 sleep(375000)=6.25min 必超180s，
    跑它须 SELFTEST_TIMEOUT_MS=480000（runner 读此 env，PER_TIMEOUT_MS 只是外壳变量名误记）
  * test_recvhold_v269.js L38(!up) L63(finally)；PORT 8461
  * test_recv_offgate_v120b.js L27(!up) L90(finally)；PORT 8351
  * test_cx_sync_v122.js L43(!up) L117(finally)；PORT 8355
  修法=统一整树终止（win32 taskkill /PID /T /F + once('exit') + 15s unref 兜底；非win32 SIGKILL），
  同 test_netenv_v325/v326 三套件已修模式；!up 路径改 kill 后 await 再 exit。
  公共夹具 test_conc_kit_v172 已有 killTree（L25-30）可直接 require 复用（module.exports 含 killTree）。
- 主因B【长睡套件】ghost_v276 体内睡 375s > 单套 180s 上限 → 即使收尾修好也 TIMEOUT，须提高 env 上限单跑。
- 其余 11 套件（palletcount_v301/req_chips_v296/req_filter_v129/req_layout_v146/stocklazy_v149/
  race_v154/dup_source_v167/locmap_v135/reqhours_v108/recon_v105/ppstate_v107）无 spawn 或纯静态，预期快绿。
- 清场记录：已 taskkill 孤儿 PID 21576/1860/33672/30968（v326 轮）与 27848/9536/22404/25768/21292/
  32656/34712/21296（本轮，均经 CommandLine 核实=本仓库 server.js 测试实例）；生产 8099=PID17072
  （Services 会话 node，勿动）、遗留 PID4556 勿动。批进程 proc_1090/proc_1095 已 kill。

## 验证状态（12-15 收尾修复后实测）
- test_asyncguard_v327 PASS（20锚点）；test_wmas_auth_v160 / test_pickpicker_v188 PASS。
- 8 套件 killAndWait 改造完成（16 处替换），node --check 全过，无残留裸 kill。
- 19 套件回归：18 套批 34s 跑完（此前两次挂死）→ PASS 14 / 豁免 4；
  ghost_v276 单独 SELFTEST_TIMEOUT_MS=480000 → **PASS（380s，首次全绿，此前一直 TIMEOUT 豁免）**。
- 4 红项单跑复核+定性（均在既有豁免清单，非本次回归）：
  * cx_sync_v122：A5 pushed≠5（11-12 起豁免；夹具无自愈窗等待，503 家族债）；diff 仅收尾。
  * ppstate_v107：9 处=生产账本态漂移（N26J270036 在账本 18 处）+C1 锚点在 HEAD 就已缺失
    （git show HEAD 计数=0，本次 diff 未触碰 _kIssuedPending/ppState/inStock 任何行）。
  * req_chips_v296：A12 断言 pubspec 含 '+230'，现版本 240 → 过期版本锚点（12-14 已豁免）。
  * req_filter_v129：R2 依赖现网 ready 单全部超 30 分，生产数据态漂移（12-14 已豁免负载抖动）。
- ghost_v276 豁免条目已过时（现 PASS），留待下次基线人工评审收紧，本次不动 baseline。

## 剩余步骤
①修 8 套件收尾（优先复用 kit.killTree）；②清场核端口；③分批串行复跑 19 套件（ghost 用
  SELFTEST_TIMEOUT_MS=480000 单跑）；④独立 commit（三 lib+新测试+8测试收尾修复+本PLAN，中文信息）；
⑤**不推送**（用户最近指令"不要推送了"；出包需推送+版本递增，另行请示）；⑥汇报根因与修法。
生效说明：修复在 App 端，需出新包（版本>240）推送触发 CI 才到设备；服务器侧无改动。

## 约束
回复中文；工具前一句说明；不弹窗；server.js 未动；生产 node 勿动；凭据不入回复。
HEAD=b0c8082（v326 已提交未推送）。