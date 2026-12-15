# v328 概览基线页守卫修正：「无权查看怎么还能看到」实锤修复

日期：2026-12-15
现场：金先发（物料员）网页控制台登录即弹「⛔ 无权访问该页面，请联系管理员开通」，
但概览内容照常显示；导航首位出现「undefined」紫色胶囊（截图实锤）。

## 根因（两层）
1. **兜底页自拦（真 bug，当前代码）**：线上权限矩阵物料员 `page.dash=false`
   （db.features.material 实查），而概览又是所有角色的兜底页——v321 页面守卫
   `go()` 对兜底页自身弹「无权」，随后仍渲染概览。用户看到的就是「说无权却还能看」。
   概览 KPI 本就来自公开只读 GET（scanlog/outbound/ledger 拍板公开）， seeing 不是越权，
   错的是守卫把基线页当可关页。
2. **undefined 胶囊（旧缓存）**：当前源码导航名称取自 TABS 且有过滤，不可能产出
   undefined；该胶囊出自浏览器缓存的旧版 console.html（旧导航无缺名兜底）。
   未知页签键在旧 pageOk「缺键放行」口径下也被放行，加剧怪键渲染。

## 改动（最小）
- server.js `effFeatures`：合并末尾 `o['page.dash']=true`——登录/心跳下发概览恒真，
  矩阵/用户例外都关不掉（基线页兼兜底页）。
- server.js `_pageDefaults`：`dash` 分支恒真（新角色默认面同口径）。
- console.html `pageOk`：`dash/me` 恒真；**未知页签（不在 TABS）一律 false**
  （旧缓存怪键不再「缺键放行」）。
- console.html `go()`：未知页签**静默归位概览**（不弹无权、不渲染 undefined）；
  已知页签无权拦截文案逐字保留（H5 锚不动）。
- console.html `renderNav`：`${n || k}` 缺名兜底显示键名。
- test_perm_v321.js：H3 锚同步新 pageOk；新增 V1-V6（线上 false 矩阵 me 仍真、
  deny 压不掉概览、未知页签归位锚、缺名兜底锚、服务端兜底锚）。

## 不改动
- 矩阵存储值不漂移（A2/A3 保效断言口径不变）；`page.dash=false` 仍留在 db，
  但下发与前端均视概览为基线页。管理员矩阵里该开关对概览不再生效（设计如此）。
- 403 分流、公开只读 GET、其余 page.* 默认面、操作键全部不动。

## 验证
- node --check server.js / test_perm_v321.js 通过。
- 门禁串行：test_perm_v321 / test_netenv_v325 / test_count_deploy_v141 /
  test_reqhours_v108 / test_auth_yield_v161（结果见提交信息）。
- 现场生效条件：服务端重启加载新 server.js（另行请示）；用户浏览器强刷一次
  清旧缓存（undefined 胶囊即消失）。

## 门禁复核进展（2026-12-15 本轮）
- 首批5套：auth_yield_v161/reqhours_v108 PASS；count_deploy_v141 TIMEOUT；
  netenv_v325 FAIL(F1语法闸)；perm_v321 FAIL(A4+H1)。
- H1/F1 同根因：renderNav 行尾 // 注释吞掉同线 navBadge 调用（v155家族复发）→
  已改 /* */ 行中注释修复。
- A4 根因：v322b 合法键 params_edit_safe/core 线上四角色已写入，测试键集滞后→
  KEYS49 扩 PARAM2（52键），A1/G2 文案同步。
- v141 TIMEOUT 根因：8414-8416 被 agent_host 包装孤儿占用（CommandLine 核实=
  server.js 测试实例，PID 23432/7732/26696 已 taskkill /T /F 清场）；套件 stop/未就绪
  分支改 killAndWait 整树终止（同 v327）。
- 复跑（修复后，串行）：perm_v321 / netenv_v325 / count_deploy_v141 /
  reqhours_v108 / auth_yield_v161 五套全 PASS；node --check server.js 与两测试文件通过；
  测试端口 8414-8416 / 18221 复跑后全部释放。

## 提交
- 独立 commit，不推送（用户未要求）。