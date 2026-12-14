# PLAN 网络环境页签 v325（控制台新页签，用户已拍板）

## ★ 追加任务：台账实测更新（2026-12-14 深夜，用户已确认执行）
用户原话确认：「把 NVR 实际地址 10.96.9.10 和未登记设备 10.96.0.240 更新进网络环境台账（netenv_profile.json），页签里就能显示正确信息并纳入实时探测。」
**已完成 5 处 Edit（netenv_profile.json）**：
1. NVR 条目：ip 10.96.0.3→10.96.9.10，spec=海康(ISAPI实锤)/80/554/8000/旧地址失效/密码未登记，加 probe{ip:10.96.9.10,ports:[80,554,8000]}；
2. 新增设备条目「未登记设备(.240)」ip 10.96.0.240，probe ports[22,23,80,443]；
3. VLAN10 note 改为 NVR 旧登记失效+实际在 10.96.9.10+发现 .240；
4. P1 风险「NVR 混挂」改为「NVR 混挂管理网段+台账地址失效」含实测证据与索取密码建议；
5. docdiff 追加 2 条（NVR 地址失效、.240 漏登）；meta.sources 补「全网段端口扫描与 NVR 协议识别」。
**剩余步骤**：①node -e JSON.parse 校验+敏感词扫描（禁 Qwer/password/pwd/passHash/secret.key 出现在 json）；②门禁 --only=test_netenv_v325.js（C1 敏感扫描/C2 devices≥10 现16台/docdiff≥3 现9条/D1 白名单自动含新 probe，应全绿）；③独立 commit 单文件 netenv_profile.json（中文信息，**不推送**）；④汇报。
**背景事实**：HEAD=3dba3a5（v325 七文件已提交未推送）；NVR 登录两组凭据均 401（统一弱口令+123Hst 版），设备未锁剩余重试 5 次，**不再盲试**；扫描发现 10.96.2.200=理光打印机、10.96.23.1=AGV网未知网页设备（未入台账，仅 NVR/.240 获用户确认）；生产 PID21308:8099 勿动；版本 240 不动。
门禁命令：cwd=D:/work_app/scan_station/server，export PATH="$PATH:/c/Users/周小亚/AppData/Local/Qianwen/User Data/qwen-agent/resources/runtimes/python/3.14.6" && node selftest_ci_runner.js --only=test_netenv_v325.js

## ★ 实施进度快照（2026-12-14，压缩前固化）
**代码改动已全部完成**：
1. server/netenv_profile.json 已建（15设备/12VLAN/4服务/10风险/7差异/13词条；敏感扫描无 Qwer/password/pwd）。
2. server.js 已改：_PAGE_KEYS 加 'net'（inv 后 admin 前）；_PAGE_CN net:'网络环境'；_pageDefaults `(k==='ana'||k==='net')` 仅 warehouse/admin；FEAT_KEYS 上方加 v325 注释；「存储」段前插入 netenv 助手块（NETENV_FILE/netenvProfile/netenvTargets/netenvTcp/netenvProbe，30s 缓存 NETENV_TTL_MS、_netenvBusy 并发去重、白名单=台账 probe+本机回环 8099）；analytics 路由前插入 GET /api/netenv（canFeature page.net 403 文案「网络环境仅管理员/仓管员可见」，refresh=1 强制重测）。
3. console.html 已改：TABS 加 ['net','🌐 网络环境']（fool 后 admin 前）；go 分发 map 加 net:pgNet；FEAT_CN 加 'page.net':'页面·网络环境'；pgAdmin 前插入 pgNet/netRender/netRefresh/srNet 全套（8区块：KPI卡/体检结论/SVG拓扑/业务链路含总部定性/VLAN卡墙/无线/设备台账/风险清单/差异对照/词典）；pgNet 尾部 60s 静默刷新定时器 window._netT。
4. test_perm_v321.js 已改：PAGE_NEW=['page.net']，KEYS49=OLD14+OP16+PAGE19+PAGE_NEW（50键），A1 标题改 50 键；其余断言未动。
5. server/test_netenv_v325.js 已建（PORT 18231，UA netenvtest-v325，合成账号 u_net325_*，waitDb 轮询补键落盘；A键登记/B闸门401+403×2+200×2/C脱敏+五表+总部hq/D白名单+回环必通+缓存+refresh/E在线改即时生效/F语法闸+7锚点+F8F9服务端锚/Z收尾）。
**验证结果**：node --check OK；内联语法闸 blocks=1 bad=0（含定时器改后复验）；默认180s门禁 test_netenv_v325+test_perm_v321 双 PASS（8s）；test_params_v322 PASS。
**未决问题**：①首轮门禁两套曾 TIMEOUT(180s)，复跑即 8s 全绿——偶发，非代码问题；②test_agvnav_v113 TIMEOUT=基线已记录豁免（非新增）；③**test_rpt_merge_v125 TIMEOUT 已定性并修复（2026-12-14）**：
- 排查链：清僵尸端口后仍超时→curl 计时二分：GET health 0.18s 正常、POST login 空body/不存在账号全挂、POST logout（不读body）401 秒回、POST watchdog（readBody+logErr）挂→生产 8099 POST 秒回 401。
- **根因=测试自身启动缺陷（非 v325 代码回归）**：该测试 spawn 服务 stdio=['ignore','pipe','pipe'] 但从不读 srv.stdout；Windows/libuv 子进程管道写是同步的，24MB 大账本启动 [migrate]/[netmap] 日志灌满 64KB 管道缓冲 → 服务内任何 console.log（含 login 成功日志/logErr）同步阻塞整个事件循环 → 凡触发日志的请求全挂死；GET health 不打日志故正常。账本小时日志量不足灌满管道所以老门禁能过——与 v318「CI 读生产账本随体积劣化」同族。
- **修复**：test_rpt_merge_v125.js:37 stdio stdout 'pipe'→'ignore'（stderr 保留 pipe，errLines 断言不受影响），附根因注释。test_netenv_v325 本就用 stdio:'ignore' 无此坑。
- 复跑结果与最终根因（2026-12-14 晚收口，门禁 PASS 3s）：
  * 六层修复叠加：①stdout pipe→ignore（管道灌满卡事件循环）；②探活改 /health 轻量端点+2s超时+30s窗；③登录 fetch 加 AbortSignal.timeout(30000)+失败可见输出；④PORT 固定8363→随机段 **18400+random*400**（env RPT_PORT 可覆盖；避开 retry_v319 固定口 18319-18321；僵尸占口曾致串库假象）；⑤收尾 rmSync(TDIR) 加 try-catch（与服务在途异步落盘竞态抛 ENOTEMPTY）；⑥killAndWait 整树终止+等 'exit'（15s上限 unref），三个出口统一走它。
  * **最终实锤（超时瞬间现场取证）**：本机 process.execPath=agent_host.exe 包装进程（--require node_cli_compat_preload.cjs 再派生真实 node）。srv.kill('SIGKILL') 只杀外壳，真实服务 node 变孤儿继续 LISTENING+持有继承的 stderr 管道 → runner 的 child 'close' 永远不来 → 断言 20/20 全 PASS 仍 TIMEOUT。此前「process.exit 卡住」是误判——测试进程其实秒退（EXIT code=0），卡的是管道关闭。修法：killAndWait 在 Windows 改用 taskkill /PID <srv.pid> /T /F 整树终止（与 runner.killTree 同款），非 Windows 保留 srv.kill。
  * 临时 dbg 标记/句柄转储/自杀兜底已全部删除，测试文件恢复整洁（保留六项修复注释）。
  * **门禁复跑：node selftest_ci_runner.js --only=test_rpt_merge_v125.js → ✅ PASS（3s，20/20 断言）**。
  * **同族扩散修复**：test_netenv_v325/test_perm_v321 收尾原为 child.kill('SIGKILL')+sleep(300)——包装进程下只杀外壳，孤儿占固定口 18231/18221（现场取证 LISTENING 实锤），下轮探活打僵尸→双 TIMEOUT。已给两测试 finally 加同款整树终止+等 'exit'（15s 上限）。清场后三套件串行复跑 **✅ 3 PASS（16s）**。
  * 环境注意：失败轮会遗留隔离服务进程占随机段端口；重跑前清场：`for P in $(netstat -ano | grep -E ':(8363|18[3-7][0-9][0-9])\s.*LISTENING' | awk '{print $NF}' | sort -u); do taskkill.exe //PID $P //F; done`。生产 PID21308:8099 勿动。
**剩余步骤**：git add 七文件独立 commit（中文 v325 信息，**不推送**）→TodoList #29 completed→汇报（页签用法+重启 HSWmasServer 需用户明说；生产 PID21308:8099 勿动；版本 240 不动）。

## 用户定案（2026-12-14 最新原话）
「网页设置在控制后台页面加一个网络环境标签。172.25.是总部的服务器。」
→ 不做单文件 HTML，改为 console.html 新顶级页签「网络环境」；172.25.1.141(MES)/172.25.1.155(WMAS) 标注为**总部服务器**（经核心转发跨厂区链路，37ms 实测）。
设计方案全文：D:/work_app/宁波网络环境分析-设计方案.md（8 区块内容照此实现，形态改页签）。
网络资料解压于 D:/work_app/宁波网络/宁波/（10 台 H3C 配置+3 张 Excel 台账，源 D:/宁波(1).rar）。

## 已收口
- v324b CI **#540 id=49290316100 completed/success**；TodoList #28 completed。HEAD=9cbda73（v324b 已推送）。
- 本任务版本号不动（240）；纯网页+服务端改动，无 App 改动。
- **提交但不推送**（用户未说推送；上一任务"不要推送了"纪律延续，等用户指令）。

## 实测事实（写进页面数据）
- 本机=WMS 服务器：Wi-Fi WLAN2 10.96.7.200/24（VLAN17 办公无线，DHCP），网关 10.96.7.254；有线网卡断开。服务端口 8099。
- RCS 10.96.23.8:9091（VLAN33 AGV 网）ping 2ms TTL127；MES 172.25.1.141 ping 37ms TTL125；WMAS 172.25.1.155:8080 ping 37ms TTL61。
- tracert 到总部：10.96.7.254 → 2 跳不回 ICMP 中间设备 → 172.25.1.x（共 4 跳）。
- 设备管理 IP：防火墙 10.96.0.1（公网 183.249.84.125 移动，网关 183.249.84.1，管理口 10.251.251.251，版本 8.0.95）；核心 10.96.0.254（48 千兆全 VLAN12+4 万兆，台账 10.98 口径冲突，无配置备份）；AGG 10.96.0.250（16 万兆 trunk all，STP 根，To_AC=1/0/15，To_Core=1/0/16）；AC 台账 10.96.0.249（实测通）但实配 Vlan10=10.95.0.249、Vlan19=10.95.9.1；POE1-4=.248/.247/.246/.245（24 千兆 PoE trunk pvid19+4 万兆上联）；CJACC1-4=.244/.243/.242/.241（1-8 办公[CJACC1 为 1-3 办公+4-8 财务 VLAN16]、9-16 产线 VLAN31、17-19 IoT VLAN32、20-24 温控 VLAN34，**千兆上联×4**）；用户接入 1/2=.253/.252（无备份）；NVR 10.96.0.3 挂 VLAN10。
- Wi-Fi：37 台 WA7220，SSID HST-BG→VLAN12（规划应 17）/HST-MES→VLAN31/HST-AGV→VLAN33；WPA2-CCMP+PMF mandatory；auto-ap；AC NTP stratum6。
- VLAN 表：10 管理 10.96.0.0/24；12/15 办公 10.96.2-5.x；16 财务 6.x；17 无线 7-8.x；19 AP 管理（表 10.96.9.x vs AC 实配 10.95.9.x）；20 服务器 10.96.10.x（.10 文件/.11 数据库/.12 OA 预留，表注暂无服务器）；30 门禁 20.x；31 工控 21.x（PLC .10/MES .20 规划）；32 IoT 22.x；33 AGV 23.x；34 温控 24.x。整体 10.96.0.0/16。
- 风险清单 P0：全网统一弱口令+Telnet 明文+密码策略 4 位；WMS 跑办公 Wi-Fi DHCP 地址（应迁 VLAN20 静态）；总部链路无台账无监控。P1：trunk permit all 无 ACL 隔离；车间接入千兆上联瓶颈；NVR 混管理网；HST-BG 落 VLAN12 规划 17 空转。P2：台账表名常州/表头荆门、10.98 旧口径、VLAN15/16 网关同写 10.98.5.254 冲突、Sheet2 空、核心/防火墙/接入 1/2 无备份。
- **密码永不进网页**（台账明文 Qwer@123456 等只显示"统一弱口令⚠"标签）。

## 代码锚点（本轮已读实锤）
### server.js
- S:59 `_PAGE_KEYS`（19 键数组）；S:60 `_PAGE_CN`；S:63 `_pageDefaults`（admin 页仅 admin、inv 藏物料员、ana 仅 warehouse/admin，其余全 true）→ **加 'net' 键：_PAGE_KEYS 追加、_PAGE_CN 加 net:'网络环境'、_pageDefaults 加 net 规则（拟同 ana：warehouse||admin）**。
- S:83 FEATURE_NAMES 由 _PAGE_KEYS reduce 自动生成 'page.net'='页面·网络环境'；S:85 FEAT_KEYS 自动含新键；S:374 启动补键循环自动存续。
- S:76 canFeature 三段式；S:78 effFeatures；S:5508 pageAuthOk（db.pageAuth 默认关）。
- GET /api/config S:11091 下发 featureNames（前端权限矩阵自动出现新键）。
- 路由风格：auth() S:5291 取 u；send(res,200,{ok:true,...})；行中注释只用 /* */。
- **新路由 GET /api/netenv**：登录+canFeature(u,'page.net')（缺键回落 role admin/warehouse，仿 pgAna 口径）；返回 {ok,profile(静态台账 JSON),live(本机 os.networkInterfaces+TCP 探测结果),serverTime}。探测用 net.connect 超时 1200ms 并发（不 spawn ping，目标=profile 里的服务/设备管理 IP+端口 22/23/80/443/8099/9091/8080 选登）。静态数据放 **server/netenv_profile.json**（新文件，启动读一次，读不到降级空）。
### console.html
- S:154 pageOk(k)：'page.'+k 缺失=放行（旧服务兼容）。
- S:404 go(t) 路由分发（长行未读全）；S:408 页面守卫 toast+回 dash。
- S:2935 `const allow = TABS.filter(([k]) => pageOk(k))`；S:2946 renderNav 用 this.tabs()。**TABS 定义位置未读**（在 UiTune 对象附近，需 Read S:2900-2950 与 go 分发 S:404-482 找 TAB→pg 函数映射）。
- FEAT_CN 定义位置未读（S:1009/2224 引用）；需 grep `FEAT_CN=`。
- pgAna S:2023 / pgAdmin S:2118 是页面守卫+渲染范本。
- **改 console.html 任何 JS 后必过全量内联 new Function 语法闸**（记忆铁律；找现成闸脚本，grep selftest 里 console 语法测试）。
### 测试风险
- console S:154 注释提"49 键齐全"——**加 page.net 变 50 键**；先 grep server/test_*.js 里 49/键数断言（test_perm_v321 等），有则按"打断锚点优先调整改法保锚；确属测试缺陷才豁免写理由"处理（键数断言属合理演进，更新断言并写明理由）。
- 新测试 server/test_netenv_v325.js：隔离框架仿 test_wmasproxy_v290（TDIR+cp db.json/secret.key+users 过滤+spawn SELFTEST_NO_LIVE=1）；断言：未登录 401、物料员 403（默认）、仓管/管理员 200、profile 结构、live 探测字段、密码字段不出现在响应（JSON.stringify 不含 Qwer）。

## 执行步骤
1. Read console.html S:395-482、S:2900-2960；grep FEAT_CN= 与 TABS=；grep 测试键数断言与语法闸脚本。
2. Write server/netenv_profile.json（设备/VLAN/服务/风险/台账差异五张表，数据=上文实测事实）。
3. Edit server.js（_PAGE_KEYS/_PAGE_CN/_pageDefaults/新路由+探测助手）。node --check。
4. Edit console.html（TABS+FEAT_CN+go 分发+pgNet 渲染：体检卡/SVG 拓扑/VLAN 卡墙/业务链路/设备台账/风险清单/台账对照/词典，手机自适应，刷新按钮调 /api/netenv）。
5. 语法闸+新测试+相关门禁（test_perm_v321、键数相关、selftest_ci_runner --only 串行；PATH 加 "/c/Users/周小亚/AppData/Local/Qianwen/User Data/qwen-agent/resources/runtimes/python/3.14.6"）。
6. 独立 commit v325（中文信息），**不推送**；汇报+提醒重启 HSWmasServer 需用户明说（生产 PID6912:8099 勿动）。

## 环境纪律
- 本地分析 dart=/d/flutter/bin/cache/dart-sdk.old1/bin/dart.exe（本任务无 Dart 改动）；CI 查询 WebFetch+cache-buster；等待后台 sleep+defer_review；git 不 amend/force；Edit 前先 Read。