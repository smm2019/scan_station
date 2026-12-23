// ㊵v351 归属提醒与发料闸口径对齐 · 真实 HTTP 端到端
// 12-23 生产实锤 N26L230123：采集弹「这是金先发要的料」→ 点去发料被严格FIFO拦（不在接单盖章池、晚批次）
//   = v339 claim 只看零件号+缺口，没核对这框能不能发，两套口径打架误导现场。
// 修后口径（与发料闸 v94p/v176 逐项同构）：
//   ①已跳过(skipped)/已转MES(transferred)行不算归属（v349 :10809 / v94 :10805 硬闸同语义）；
//   ②strictFifo=1 时本框码必须 ∈ 白名单（盖章池∪同托兄弟码∪本单已叫车）才提醒；白名单空不排除（发料闸同口径不拦）。
// 框架同 test_claim_v339：隔离实例 + DATA_DIR 副本 + 合成 V351 标签 + 断开 RCS/WMAS，生产库零写入。
const fs = require("fs");
const path = require("path");
const cp = require("child_process");
const crypto = require("crypto");

const SRC = path.join(__dirname, "data");
const TDIR = path.join(__dirname, "data_e2e_claim_v351");
const PORT = 8571;
const BASE = "http://127.0.0.1:" + PORT;
if (!fs.existsSync(TDIR)) fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(SRC, "db.json"), path.join(TDIR, "db.json"));
fs.copyFileSync(path.join(SRC, "secret.key"), path.join(TDIR, "secret.key"));

const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, "db.json"), "utf8"));
const salt = crypto.randomBytes(16).toString("hex");
const hashPw = (pw, s) => crypto.scryptSync(String(pw), s, 32).toString("hex");
const now = Date.now();
db0.users.push({ id: "u_v351_w", username: "v351_wh", name: "V351仓管", role: "warehouse", enabled: true, createdAt: now, mustChangePw: false, salt, passHash: hashPw("E2e#V351!w", salt) });
db0.params = Object.assign(db0.params || {}, { receivingOn: 0, strictFifo: 1 }); // 事故现场口径：严格FIFO开
db0.rcsConfig = null; db0.wmasConfig = null; db0.rcsStations = {}; db0.agvQueue = [];

// 合成零件（真实字典无此号，杜绝与生产单/预约撞号）；行/框全挂一楼 NB04 格位 710+ 远离生产占用。
// 库存全在 NB04 时 pickSuggest 走 v118 兜底放回来料框——与事故现场一致（新采集框未入二楼位）。
const P1 = "66V351PA01"; // 事故主案：盖章旧批框 + 新批框 → 新批框不提醒、盖章框提醒
const P2 = "66V351PB01"; // 已转MES行 → 不提醒
const P3 = "66V351PC01"; // 已跳过行 → 不提醒
const P4 = "66V351PD01"; // 本单已叫车框 → 提醒（agvCalled 并入白名单）
const P5 = "66V351PE01"; // 同零件多行：行0已转MES + 行1开放 → 取未终态行仍提醒
const P6 = "66V351PF01"; // 无盖章无叫车、库存全 NB04 → 白名单空不排除，仍提醒
const C = {
  A1: "V351BOX00A1", A2: "V351BOX00A2", B: "V351BOX000B", C: "V351BOX000C",
  D: "V351BOX000D", E1: "V351BOX00E1", E2: "V351BOX00E2", F: "V351BOX000F",
};
db0.ledger = db0.ledger || [];
const mkRow = (c, pn, slot, b) => ({ c, l: "NB04-A-01-" + slot, q: 150, t: now - 600000, p: pn, n: "V351测试框", b: b || "2026-12-20", f: "托盘", mv: "人工", src: "V351", by: "V351仓管" });
db0.ledger.push(
  mkRow(C.A1, P1, "711", "2026-12-20"), mkRow(C.A2, P1, "712", "2026-12-23"), // 旧批盖章 / 新批未盖章
  mkRow(C.B, P2, "713"), mkRow(C.C, P3, "714"), mkRow(C.D, P4, "715"),
  mkRow(C.E1, P5, "716"), mkRow(C.E2, P5, "717"), mkRow(C.F, P6, "718"));
db0.requisitions = db0.requisitions || [];
const mkReq = (id, no, items, rush) => ({ id, no, by: "u_v351_w", byName: "V351物料员", items, status: "accepted", rush: !!rush, rushBy: rush ? "V351物料员" : "", createdAt: new Date(now - 3600000).toISOString(), history: [] });
db0.requisitions.push(
  // A 事故复现：qty450 未发，接单盖章=[旧批框]，新批框既未盖章也未叫车
  mkReq("rq_v351_a", "LLV351A", [{ partNo: P1, itemName: "V351件", qty: 450, issued: [], sugCodes: [C.A1] }]),
  // B 已转MES：issued 满 450 + transferred
  mkReq("rq_v351_b", "LLV351B", [{ partNo: P2, itemName: "V351件", qty: 450, issued: [{ c: "V351GONE00B", q: 450 }], transferred: true }]),
  // C 已跳过（v349 语义）
  mkReq("rq_v351_c", "LLV351C", [{ partNo: P3, itemName: "V351件", qty: 450, issued: [], skipped: true, skipReason: "无货跳过" }]),
  // D 已叫车未扫（agvCalled）
  mkReq("rq_v351_d", "LLV351D", [{ partNo: P4, itemName: "V351件", qty: 150, issued: [], agvCalled: [{ c: C.D, t: now - 60000, s: "NB02-CK-99", task: "AGV-V351-1" }] }]),
  // E 同零件两行：行0已转MES、行1开放有缺口（v313 rowOf 未终态回退语义）
  mkReq("rq_v351_e", "LLV351E", [
    { partNo: P5, itemName: "V351件", qty: 150, issued: [{ c: "V351GONE0E1", q: 150 }], transferred: true },
    { partNo: P5, itemName: "V351件", qty: 300, issued: [] }]),
  // F 无盖章无叫车：pickSuggest NB04 兜底 → 白名单含本框
  mkReq("rq_v351_f", "LLV351F", [{ partNo: P6, itemName: "V351件", qty: 150, issued: [] }]));
fs.writeFileSync(path.join(TDIR, "db.json"), JSON.stringify(db0));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fail = 0, total = 0;
const chkT = (n, c, info) => { total++; if (!c) fail++; console.log(`${c ? "PASS" : "FAIL!"} [${n}]${info !== undefined ? " " + JSON.stringify(info) : ""}`); };
async function post(p2, tk, body) { const r = await fetch(BASE + p2, { method: "POST", headers: { "Content-Type": "application/json", ...(tk ? { Authorization: "Bearer " + tk } : {}) }, body: JSON.stringify(body) }); return { status: r.status, json: await r.json().catch(() => ({})) }; }
async function get(p2, tk) { const r = await fetch(BASE + p2, { headers: tk ? { Authorization: "Bearer " + tk } : {} }); return { status: r.status, json: await r.json().catch(() => ({})) }; }
const prodLive0 = Object.values((JSON.parse(fs.readFileSync(path.join(SRC, "db.json"), "utf8")).scanlog) || {}).filter((x) => !x.cx).length;

// 启动前端口预清理（v332/v339 同族坑：残留隔离实例占端口 → 探活命中旧夹具假失败）
if (process.platform === "win32") {
  try {
    const ns = cp.spawnSync("netstat", ["-ano"], { encoding: "utf8", timeout: 8000 }).stdout || "";
    const pids = new Set();
    ns.split("\n").forEach((l) => { if (l.includes(":" + PORT + " ") && /LISTENING/.test(l)) { const p = l.trim().split(/\s+/).pop(); if (/^\d+$/.test(p) && p !== "0") pids.add(p); } });
    pids.forEach((p) => { try { cp.spawnSync("taskkill", ["/PID", p, "/T", "/F"], { timeout: 8000 }); } catch (_) {} });
  } catch (_) {}
}

(async () => {
  const srv = cp.spawn(process.execPath, [path.join(__dirname, "server.js")], { env: { SELFTEST_NO_LIVE: '1', ...process.env, PORT: String(PORT), HOST: "127.0.0.1", DATA_DIR: TDIR }, stdio: ["ignore", "pipe", "pipe"] });
  let up = false; for (let i = 0; i < 40 && !up; i++) { await sleep(250); try { const r = await fetch(BASE + "/api/health"); up = r.ok; } catch (_) {} }
  if (!up) { console.log("FAIL! 隔离实例未就绪"); srv.kill(); process.exit(1); }
  console.log("隔离实例就绪 (PORT " + PORT + ") —— v351 归属提醒口径对齐端到端");
  try {
    const wh = (await post("/api/login", null, { username: "v351_wh", password: "E2e#V351!w" })).json.token;
    const claimOf = async (c) => (await get("/api/label/check?c=" + c, wh)).json.claim;
    const nil = (x) => x === null || x === undefined;

    // ===== A 事故主案：N26L230123 同构 =====
    const a2 = await claimOf(C.A2);
    chkT("A1 新批未盖章未叫车框不提醒（修前此处误报→去发料被拦）", nil(a2), { claim: a2 });
    const a1 = await claimOf(C.A1);
    chkT("A2 盖章池内旧批框仍提醒", !!a1 && a1.no === "LLV351A" && a1.need === 450, { claim: a1 });
    chkT("A3 直达单id/零件/件数随行", !!a1 && a1.rid === "rq_v351_a" && a1.pn === P1 && a1.q === 150);

    // ===== B 已转MES行 =====
    const b = await claimOf(C.B);
    chkT("B1 已转MES行不提醒（发料闸本就拒收）", nil(b), { claim: b });

    // ===== C 已跳过行 =====
    const c = await claimOf(C.C);
    chkT("C1 已跳过行不提醒（v349 硬闸同口径）", nil(c), { claim: c });

    // ===== D 已叫车框（agvCalled 白名单成员）=====
    const d = await claimOf(C.D);
    chkT("D1 本单已叫车框仍提醒（到站可扫）", !!d && d.no === "LLV351D", { claim: d });

    // ===== E 同零件多行：未终态行回退 =====
    const e1 = await claimOf(C.E1);
    chkT("E1 行0已转MES但行1开放 → 仍提醒且缺口取行1(300)", !!e1 && e1.need === 300 && e1.rid === "rq_v351_e", { claim: e1 });
    const e2 = await claimOf(C.E2);
    chkT("E2 同零件另一在架框同判", !!e2 && e2.need === 300);

    // ===== F 无盖章无叫车：白名单兜底不排除 =====
    const f = await claimOf(C.F);
    chkT("F1 无盖章单 NB04 兜底白名单含本框 → 仍提醒", !!f && f.no === "LLV351F", { claim: f });

    // ===== G 源码口径锚（与发料闸同构逐字保留）=====
    const src = fs.readFileSync(path.join(__dirname, "server.js"), "utf8");
    chkT("G1 claim 行过滤含 skipped/transferred", /String\(i\.partNo \|\| ''\)\.toUpperCase\(\) === cpn && !i\.skipped && !i\.transferred/.test(src));
    chkT("G2 claim 白名单核对仅在 strictFifo=1 且名单非空时排除", /if \(P\(\)\.strictFifo === 1\) \{[\s\S]{0,1600}?if \(_allow\.size && !_allow\.has\(cs\)\) continue;/.test(src));
    chkT("G3 发料闸硬锚未动：跳过行拒扫", src.includes("if (target.skipped) return send(res, 400"));
    chkT("G4 发料闸硬锚未动：已转MES拒扫", src.includes("if (target.transferred) return send(res, 400"));
    chkT("G5 发料闸硬锚未动：白名单拦截", src.includes("if (!_overPass && _allow.size && !_allow.has(code.toUpperCase()))"));

    // ===== H 生产库零污染 =====
    const prodTxt = fs.readFileSync(path.join(SRC, "db.json"), "utf8");
    chkT("H1 生产库无 V351 合成标签", !prodTxt.includes("V351BOX") && !prodTxt.includes("V351GONE"));
    chkT("H2 生产库无 V351 合成单", !prodTxt.includes("rq_v351_"));
    chkT("H3 生产库有效流水条数未变", Object.values(JSON.parse(prodTxt).scanlog || {}).filter((x) => !x.cx).length === prodLive0);
  } catch (e) {
    total++; fail++; console.log("FAIL! 异常：" + e.message + "\n" + (e.stack || "").split("\n").slice(0, 4).join("\n"));
  } finally {
    srv.kill();
    if (process.platform === "win32") {
      try { cp.spawnSync("taskkill", ["/PID", String(srv.pid), "/T", "/F"], { timeout: 8000 }); } catch (_) {}
    }
    await sleep(500);
    try { fs.rmSync(TDIR, { recursive: true, force: true }); } catch (_) {}
  }
  console.log("\n结果: " + (total - fail) + " PASS / " + fail + " FAIL  （隔离副本，生产库零写入）");
  process.exit(fail ? 1 : 0);
})();