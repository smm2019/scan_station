// ㉖v301 盘点整托计框修复 · 源码锚点证明
// 用户实锤（两张截图）：货架树"NB02-D-01 共5框"实为3框、AGV弹窗"2个框"实为1托1单、
// 结束盘点把整托兄弟标签判"未盘到"=虚报盘亏。根因=盘点页按 shelfPlacements 行数=标签码数计框。
// 修复=框数统一按物理框键去重（托号→同位同件→单码，与服务端 boxKeyOf server.js:4061 同源）。
const fs = require('fs');
const path = require('path');
const dart = fs.readFileSync(path.join(__dirname, '..', 'lib', 'inventory_page.dart'), 'utf8').replace(/\r\n/g, '\n');
const main = fs.readFileSync(path.join(__dirname, '..', 'lib', 'main.dart'), 'utf8').replace(/\r\n/g, '\n');
let t = 0, f = 0;
const chk = (n, c, x) => { t++; if (!c) { f++; console.log('FAIL! [' + n + '] ' + (x || '')); } else console.log('PASS [' + n + ']'); };

// A. 物理框键工具与服务端同源
chk('A1 invBoxKeyOf 在位', dart.includes('String invBoxKeyOf(String code, String loc, Map<String, LabelInfo> info, Map<String, RecordExtra> extra)'), '');
const a1 = dart.indexOf('String invBoxKeyOf');
const seg1 = dart.slice(a1, dart.indexOf('invLocInScope', a1));
chk('A2 框键三级=托号→同位同件→单码（与 boxKeyOf 同源）', seg1.includes("return 'P|$pid';") && seg1.includes("return 'L|$lu|$pn';") && seg1.includes("return 'C|$cu';"), '');
chk('A3 托号两级回退（采集扩展→账本缓存）', seg1.includes('ex.palletId.isNotEmpty') && seg1.includes('info[cu]?.palletId'), '');
chk('A4 invPhysBoxCount 按框键去重计数', dart.includes('int invPhysBoxCount(List<String> codes, Map<String, String> locOf, Map<String, LabelInfo> info, Map<String, RecordExtra> extra)'), '');

// B. 货架树"N 框在架"按物理框去重（截图1：5框实为3框）
chk('B1 树框数改 boxSeen 去重集合', dart.includes('(boxSeen[l] ??= <String>{}).add(invBoxKeyOf(p.goodsCode, l, sn.data!.$3, sn.data!.$4));'), '');
chk('B2 boxCnt 由去重集长度生成', dart.includes('final boxCnt = <String, int>{for (final e in boxSeen.entries) e.key: e.value.length};'), '');
chk('B3 旧逐行累加计数已清除', !dart.includes('(boxCnt[l] ?? 0) + 1'), '');

// C. 建单：buildPickPlan 落物理框数，BatchInfo 持久化
chk('C1 buildPickPlan 返回 boxes/shelfBoxes', dart.includes("return {'codes': codes.toList()..sort(), 'warn': warn, 'shelf': shelfCodes, 'boxes': nPhys, 'shelfBoxes': nShelfPhys};"), '');
chk('C2 BatchInfo 新字段 invPickBoxes', main.includes('int invPickBoxes = 0;'), '');
chk('C3 BatchInfo 新字段 invPickShelfBoxes', main.includes('int invPickShelfBoxes = 0;'), '');
chk('C4 建任务读 r 落库（两分支共用赋值）', (dart.match(/pickBoxes = \(r\['boxes'\] as num\?\)\?\.toInt\(\) \?\? 0;/g) || []).length === 2, '');

// D. 结束盘点不再虚判兄弟标签"未盘到"（最严重症状）
const a4 = dart.indexOf('if ((st == "done" || st == "returning") && df == null) {');
chk('D1 相符分支锚点在位', a4 > 0, '');
const seg4 = dart.slice(a4, dart.indexOf('continue;', a4) + 9);
chk('D2 相符=直接算盘到（无条件）', seg4.includes('agvOkN++;') && seg4.includes('continue;'), '');
chk('D3 兄弟标签不再计入未盘到', !seg4.includes('missN') && !seg4.includes('rows.add'), '');

// E. AGV 工作台/弹窗/未发起统计改物理框口径（截图2：2标签=1框1单）
chk('E1 弹窗措辞=按框建单（整托同托一张单）', dart.includes('将按框建搬运工单（整托多标签同托一张单）'), '');
chk('E2 旧"逐框建单"措辞已清除', !dart.includes('将逐框建搬运工单'), '');
chk('E3 工作台总数优先物理框数', dart.includes('final physTotal = widget.task.invPickShelfBoxes > 0 ? widget.task.invPickShelfBoxes : shelf.length;'), '');
chk('E4 已发起数=工单数（整托一单一框）', dart.includes('final startedPhys = widget.task.invPickShelfBoxes > 0 ? _agvQ.length : covered.length;'), '');
chk('E5 未发起统计改工单对物理框', dart.includes(': task.invPickShelfBoxes > 0 ? (_undep > 0 ? _undep : 0)'), '');

// F. 显示位统一"应扫 N 框"物理口径 + 旧标签口径清零
chk('F1 helper invPhysPickBoxCount（旧任务回退标签数）', dart.includes('int invPhysPickBoxCount(BatchInfo t) => t.invPickBoxes > 0 ? t.invPickBoxes : t.invPickCodes.length;'), '');
chk('F2 CSV 头行改物理口径', dart.includes('s += "点名盘,应扫${invPhysPickBoxCount(task)}框";'), '');
chk('F3 无残留 应扫${widget.task.invPickCodes.length}', !dart.includes('应扫 ${widget.task.invPickCodes.length}'), '');
chk('F4 无残留 应扫${task.invPickCodes.length}', !dart.includes('应扫${task.invPickCodes.length}'), '');
chk('F5 无残留 清单弹窗旧口径', !dart.includes('应扫清单（${widget.task.invPickCodes.length} 框）'), '');

// G. ㊱v341 零件档案页框数接物理框口径（12-21 现场 8889082901 同托两标签=2框实锤；
//    v301 当年只修盘点页，档案页 chip/统计从未接入——本次延伸，件数仍逐标签累加）
const stock = fs.readFileSync(path.join(__dirname, '..', 'lib', 'inventory_stock_page.dart'), 'utf8').replace(/\r\n/g, '\n');
chk('G1 _PPBox 物理框键字段', stock.includes('String physKey = ""; // ㊱v341'), '');
chk('G2 框键三级同源（托号→同位同件→单码）', stock.includes("? 'P|$pid'") && stock.includes("? 'L|$lu|$key' : 'C|${b.barcode.toUpperCase()}'"), '');
chk('G3 去重集合与 newPhys 在位', stock.includes('final physSeen = <String>{};') && stock.includes('bool newPhys(_PPBox b) => physSeen.add(physKeyOf(b));'), '');
chk('G4 四态+作废框数全按物理键', stock.includes('if (newPhys(b)) d.outBoxes++;') && stock.includes('if (newPhys(b)) d.inBoxes++;') && stock.includes('if (newPhys(b)) d.pendingBoxes++;') && stock.includes('if (newPhys(b)) d.ghostBoxes++;') && stock.includes('if (newPhys(b)) d.cancelBoxes++;'), '');
chk('G5 页签 chip 改物理框计数', stock.includes('Text("${shown.map((b) => b.physKey).toSet().length} 框",'), '');
chk('G6 旧标签行计数 chip 已清除', !stock.includes('Text("${shown.length} 框",'), '');
chk('G7 件数仍逐标签累加（兄弟标签各自件数不丢）', stock.includes('d.stockQty += b.qty;') && stock.includes('d.outQty += b.qty;'), '');

console.log('\n===== v301 整托计框修复实例证明 ' + (t - f) + '/' + t + ' PASS =====');
process.exit(f ? 1 : 0);
