// ㊶v361 零在架零件「框→件」历史均值折算 端到端验证
// 事故原型（12-24 实锤 LL2026122415534198）：模板行 qty=1（1框），零件 6608255268 下单时账本零在架、
// 端上无 perBoxQty → 拿框数硬当件数落 1 件；服务端 v185「保留端值」防清零逻辑放行 → 真实包装 500件/框
// 的零件只挂 1 件需求，等来料按单发 1 件即"发齐"，丢 499 件真实需求。
// 修法（用户拍板）：兜底序 = FIFO实数 > 近90天出库实发均值（按条码聚框，与补料建议 obPb 同口径）>
// 保留端值 + qtyUnconv 标记（两端详情红字警示）。缺货预订语义不变：无货仍可下单，只堵假数量。
// ★ 为什么必须真跑：①折算读全库出库台账，静态只能证明代码在；②建单核准与预览必须同口径同数，
// 只有同时真实调用两端才能证明；③v185 零在架保护语义（无史不清零）与有货 FIFO 原路都必须实测不回归。
// 夹具：复制生产库后【清空目标零件全部账本行与出库史】再注入受控数据，断言环境绝对干净。
const fs = require("fs");
const path = require("path");
const cp = require("child_process");
const crypto = require("crypto");

const TDIR = path.join(__dirname, "_histconv_v361");
const PORT = Number(process.env.HC_PORT || (8400 + Math.floor(Math.random() * 500))); // 随机段防僵尸进程占口串库
const BASE = "http://127.0.0.1:" + PORT;
if (fs.existsSync(TDIR)) fs.rmSync(TDIR, { recursive: true, force: true });
fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(__dirname, "data", "db.json"), path.join(TDIR, "db.json"));
const sk = path.join(__dirname, "data", "secret.key");
if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TDIR, "secret.key"));

const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, "db.json"), "utf8"));
const U = (s) => String(s == null ? "" : s).trim().toUpperCase();
const salt = crypto.randomBytes(16).toString("hex");
const hpw = (p, s) => crypto.scryptSync(String(p), s, 32).toString("hex");
const PW = "E2e#Hc!361";
db0.users.push({ id: "u_hc_mat", username: "hc_mat", name: "折算测试物料员", role: "material", enabled: true, createdAt: Date.now(), mustChangePw: false, salt, passHash: hpw(PW, salt) });
db0.params = Object.assign(db0.params || {}, { receivingOn: 0, reqHoursOn: 0, throttleN: 0 }); // 关连开限流：本夹具连发多单属测试意图（v264 默认窗口第3张拦）
// ── 夹具三零件 ──
const PN_H = "8894086418";     // 零在架 + 有出库史：3框 500/500/400 → 均值 1400/3 ≈ 466.67
const PN_N = "8894086418Z";    // 零在架 + 无出库史 → 保留端值 + qtyUnconv（v185 ④ 同件号，生产库已核实零出库史，这里再兜底清一遍）
const PN_S = "HCS361STK";      // 有在架（2框 100+200）+ 出库史干扰项 → FIFO 优先不受历史均值影响
const ALL = [PN_H, PN_N, PN_S];
// PN_N 预置名称字典：真实零在架零件都在字典（联想可搜到）；不预置则首单后名称回填才进字典，断言时序失真
db0.itemDict = db0.itemDict || {}; db0.itemDict[PN_N] = { nm: "零在架无史件", src: "TEST", at: Date.now() };
db0.ledger = (db0.ledger || []).filter((x) => !ALL.includes(U(x.p)));
// 清空三零件全部出库史（含历史久远行），保证均值只由注入数据决定
for (const k of Object.keys(db0.outbound || {})) {
  const o = db0.outbound[k];
  o.items = (o.items || []).filter((it) => !ALL.includes(U(it.code)));
  if (!o.items.length) delete db0.outbound[k];
}
// 注入 PN_H 出库史：同一条码两行=聚框求和（500），验证"按条码聚框"而非"按行平均"
const now = Date.now();
db0.outbound = db0.outbound || {};
db0.outbound.ohc361a = { id: "ohc361a", no: "HC361A", createdAt: now - 86400e3, items: [
  { code: PN_H, barcode: "N26HC361A1", qty: 300 }, { code: PN_H, barcode: "N26HC361A1", qty: 200 }, // 同一框分两行 → 聚成 1 框 500
  { code: PN_H, barcode: "N26HC361A2", qty: 500 },
  { code: PN_H, barcode: "N26HC361A3", qty: 400 },
] };
db0.outbound.ohc361old = { id: "ohc361old", no: "HC361OLD", createdAt: now - 120 * 86400e3, items: [ // 超90天窗口 → 必须被排除
  { code: PN_H, barcode: "N26HC361OLD", qty: 9999 },
] };
db0.outbound.ohc361s = { id: "ohc361s", no: "HC361S", createdAt: now - 2 * 86400e3, items: [ // PN_S 出库史=干扰项，有货时不得抢 FIFO
  { code: PN_S, barcode: "N26HC361S1", qty: 777 },
] };
// 注入 PN_S 在架 2 框（格位/托号不重叠，boxKeyOf 各算 1 框）
db0.ledger.push({ c: "N26HC361S1X", l: "NB02-A-16-1F", f: "1800*1200_2", t: now - 7200e3, p: PN_S, n: "有货对照件", q: 100, b: "2026-12-01", mv: "登记", src: "TEST", pid: "PLHC361S1" });
db0.ledger.push({ c: "N26HC361S2X", l: "NB02-A-16-2F", f: "1800*1200_2", t: now - 3600e3, p: PN_S, n: "有货对照件", q: 200, b: "2026-12-02", mv: "登记", src: "TEST", pid: "PLHC361S2" });
fs.writeFileSync(path.join(TDIR, "db.json"), JSON.stringify(db0));

// 期望值（夹具自算，独立于被测代码）：PN_H 近90天 3 框共 1400 件 → 均值 466.6667；2框=round(933.33)=933；1框=467
const EXP_H2 = 933, EXP_H1 = 467, EXP_S_FIFO = 300;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? "✅" : "❌"} ${n}${i !== undefined ? "  [" + i + "]" : ""}`); };
const post = async (p2, tk, body) => { const r = await fetch(BASE + p2, { method: "POST", headers: { "Content-Type": "application/json", ...(tk ? { Authorization: "Bearer " + tk } : {}) }, body: JSON.stringify(body || {}) }); return { status: r.status, json: await r.json().catch(() => ({})) }; };
const getj = async (p2, tk) => { const r = await fetch(BASE + p2, { headers: tk ? { Authorization: "Bearer " + tk } : {} }); return { status: r.status, json: await r.json().catch(() => ({})) }; };

(async () => {
  const srv = cp.spawn(process.execPath, [path.join(__dirname, "server.js")], { env: { SELFTEST_NO_LIVE: '1', ...process.env, PORT: String(PORT), HOST: "127.0.0.1", DATA_DIR: TDIR }, stdio: ["ignore", "pipe", "pipe"] });
  let up = false; for (let i = 0; i < 40 && !up; i++) { await sleep(250); try { up = (await fetch(BASE + "/api/health")).ok; } catch (_) {} }
  if (!up) { console.log("❌ 实例未就绪"); srv.kill(); process.exit(1); }
  let out = ""; srv.stdout.on("data", (d) => { out += d; }); srv.stderr.on("data", (d) => { out += d; });
  try {
    const tk = (await post("/api/login", null, { username: "hc_mat", password: PW, dev: "HC", kind: "web" })).json.token;
    C("护栏 物料员登录 + 夹具注入（3框出库史/超窗干扰/有货对照）", !!tk, tk ? "" : "登录失败");
    if (!tk) throw new Error("无法登录");

    // ① 事故复刻：零在架 + 端上拿框当件（qty=2, boxes=2）→ 按近90天出库均值折算 933，留痕
    const a = await post("/api/requisitions", tk, { items: [{ partNo: PN_H, itemName: "零在架有史件", qty: 2, boxes: 2 }], remark: "v361历史折算" });
    const itA = ((a.json.req || {}).items || [])[0] || {};
    C("★★★ 零在架+有出库史：2框落成 933 件（近90天均值折算，事故值2件被纠正）", a.json.ok === true && itA.qty === EXP_H2, `status=${a.status} qty=${itA.qty}`);
    C("★★ 折算留痕 _qtyFix 注明口径可审计", typeof itA._qtyFix === "string" && /近90天出库均值/.test(itA._qtyFix) && /933/.test(itA._qtyFix), String(itA._qtyFix || "").slice(0, 60));
    C("★ 折算行不带未折算标记", itA.qtyUnconv === undefined, String(itA.qtyUnconv));

    // ② 与预览端点同口径（设计命门：两处同数）
    const pv = await getj(`/api/req/preview?items=${PN_H}:2`, tk);
    const rowPv = ((pv.json.rows || [])[0] || {});
    C("★★★ /api/req/preview 零在架 fallback estQty=933，与落库申请数一致", rowPv.mode === "fallback" && Math.round(rowPv.estQty) === EXP_H2 && Math.round(itA.qty) === Math.round(rowPv.estQty), `预览=${rowPv.estQty} 落库=${itA.qty}`);
    C("★★ 预览 note 注明历史均值口径 + perBox 下发均值供端上兜底", /近90天出库实发均值/.test(String(rowPv.note)) && Math.abs(Number(rowPv.perBox) - 466.7) < 0.05, `note=${String(rowPv.note).slice(0, 30)} perBox=${rowPv.perBox}`);

    // ③ 超90天出库史不参与：1框=467（若把 120 天前的 9999 算进来会≈2850）
    const a1 = await post("/api/requisitions", tk, { items: [{ partNo: PN_H, itemName: "窗口边界", qty: 1, boxes: 1 }], remark: "90天窗口" });
    const itA1 = ((a1.json.req || {}).items || [])[0] || {};
    C("★★ 90天窗口边界：超窗出库史被排除，1框=467", a1.json.ok === true && itA1.qty === EXP_H1, `qty=${itA1.qty}`);

    // ④ 零在架 + 无出库史：保留端值不清零（v185 ④ 语义延续）+ qtyUnconv 标记
    const b = await post("/api/requisitions", tk, { items: [{ partNo: PN_N, itemName: "零在架无史件", qty: 1, boxes: 1 }], remark: "无史标记" });
    const itB = ((b.json.req || {}).items || [])[0] || {};
    C("★★★ 零在架+无出库史：保留端值 1 不清零（缺货预订语义不变）", b.json.ok === true && itB.qty === 1 && itB._qtyFix === undefined, `qty=${itB.qty} fix=${itB._qtyFix}`);
    C("★★★ 无史行落 qtyUnconv=true（两端详情据此红字警示）", itB.qtyUnconv === true, String(itB.qtyUnconv));
    const pvN = await getj(`/api/req/preview?items=${PN_N}:1`, tk);
    const rowN = ((pvN.json.rows || [])[0] || {});
    C("★★ 预览无史行：qtyUnconv 标记 + 未折算警示文案", rowN.mode === "fallback" && rowN.qtyUnconv === true && /件数未折算·按框数计/.test(String(rowN.note)), `note=${String(rowN.note).slice(0, 34)}`);

    // ⑤ 有在架：FIFO 实数权威，历史均值不得抢路（PN_S 出库史 777 是干扰项）
    const c = await post("/api/requisitions", tk, { items: [{ partNo: PN_S, itemName: "有货对照件", qty: 2, boxes: 2 }], remark: "FIFO优先" });
    const itC = ((c.json.req || {}).items || [])[0] || {};
    C("★★★ 有在架：FIFO 实数 300 权威（出库史 777 不干扰）", c.json.ok === true && itC.qty === EXP_S_FIFO && itC.qtyUnconv === undefined, `qty=${itC.qty}`);
    C("★ FIFO 留痕仍走原文案（v185 口径不漂移）", /FIFO选筐核准/.test(String(itC._qtyFix || "")), String(itC._qtyFix || "").slice(0, 50));

    // ⑥ /api/dict 下发：零在架有史行带 histPerBox；有在架行不带（v128 D3 语义不动）
    const dc = await getj(`/api/dict?q=${PN_H}`, tk);
    const dH = ((dc.json.list || []).find((x) => x.pn === PN_H)) || {};
    C("★★ 字典零在架行下发 histPerBox≈466.7", Math.abs(Number(dH.histPerBox) - 466.7) < 0.05 && dH.boxes === undefined, `histPerBox=${dH.histPerBox} boxes=${dH.boxes}`);
    const dcS = await getj(`/api/dict?q=${PN_S}`, tk);
    const dS = ((dcS.json.list || []).find((x) => x.pn === PN_S)) || {};
    C("★★ 字典有在架行：perBoxQty 原路、不下发 histPerBox", Number(dS.perBoxQty) === 150 && dS.histPerBox === undefined, `perBoxQty=${dS.perBoxQty} hist=${dS.histPerBox}`);
    const dcN = await getj(`/api/dict?q=${PN_N}`, tk);
    const dN = ((dcN.json.list || []).find((x) => x.pn === PN_N)) || {};
    C("★ 字典零在架无史行：不下发 histPerBox（前端走未折算警示）", dN.pn === PN_N && dN.histPerBox === undefined, `hist=${dN.histPerBox}`);

    // ⑦ 网页端源码锚（真实源码在位断言：换算链/警示文案/G2 锚不破）
    const html = fs.readFileSync(path.join(__dirname, "public", "console.html"), "utf8");
    C("★ 网页 newReqGo 历史均值换算链在位", html.includes("if(!(i.perBox>0)&&i.histPer>0)i.qty=Math.round(i.boxes*i.histPer)"), "");
    C("★ v128 G2 逐字锚未破（有货均值原路）", html.includes("qty:per>0?Math.round(q*per):q"), "");
    C("★ 网页零在架提示含历史均值与未折算两分支", html.includes("按近90天出库均值≈") && html.includes("件数未折算·按框数计，请核对"), "");
    C("★ v134 C6 字典外文案锚未破", html.includes("不在字典，提交后仓管需人工核对名称"), "");
    C("★ 网页详情明细未折算红字在位", html.includes("⚠未折算"), "");

    // ⑧ PDA 源码锚：兜底链与详情警示在位
    const dart = fs.readFileSync(path.join(__dirname, "..", "lib", "requisition_page.dart"), "utf8");
    C("★ PDA 换算兜底链含出库均值档", dart.includes('(hp > 0 ? (q * hp).round() : q)'), "");
    C("★ PDA 详情 qtyUnconv 红字警示在位", dart.includes('item["qtyUnconv"] == true') && dart.includes("件数未折算"), "");

    C("★ 进程存活", (await fetch(BASE + "/api/health")).ok === true);
  } catch (e) {
    total++; fail++; console.log("❌ 异常：" + e.message + "\n" + String(out).split("\n").slice(-10).join("\n"));
  } finally {
    srv.kill(); await sleep(400);
    try { fs.rmSync(TDIR, { recursive: true, force: true }); } catch (_) {}
  }
  console.log("\n结果: " + (total - fail) + " 通过 / " + fail + " 失败  （隔离副本，生产库零写入）");
  process.exit(fail ? 1 : 0);
})();