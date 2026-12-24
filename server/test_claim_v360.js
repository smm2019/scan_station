// ㊵v360 在途归属提醒补盲 · 真实 HTTP 端到端
// 12-24 生产实锤 N26L240120：蒋波单 LL2026122415533097 在等此框（FIFO建议+已叫车），AGV 送达站台后
//   账本行已摘、只剩有效采集流水（st=NB02-CK-02）→ 旧版 claim 只读 inLedger[0].p 取到空串短路，
//   仓管在站台连扫 5 次（recvEv 实锤）一次都没弹「这是蒋波领的料」。
// 修后口径：
//   ①零件号取源序：账本行 → 最新有效采集流水（pn 字段）；件数同源（cq）；
//   ②触发面 = NB04在架 ∪ 来料登记模式 ∪ 「账本无行但有效流水挂站台(-CK-)」在途态；
//   ③在途提醒带 stn=站台位，PDA 弹窗直说「料已在站台 XX，可直接去发料」；
//   ④v351 白名单/终态行过滤语义原样保留（不在名单不弹、跳过/已转MES行不弹）。
// 框架同 test_claim_v351：隔离实例 + DATA_DIR 副本 + 合成 V360 标签 + 断开 RCS/WMAS，生产库零写入。
const fs = require("fs");
const path = require("path");
const cp = require("child_process");
const crypto = require("crypto");

const SRC = path.join(__dirname, "data");
const TDIR = path.join(__dirname, "data_e2e_claim_v360");
const PORT = 8575;
const BASE = "http://127.0.0.1:" + PORT;
if (!fs.existsSync(TDIR)) fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(SRC, "db.json"), path.join(TDIR, "db.json"));
fs.copyFileSync(path.join(SRC, "secret.key"), path.join(TDIR, "secret.key"));

const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, "db.json"), "utf8"));
const salt = crypto.randomBytes(16).toString("hex");
const hashPw = (pw, s) => crypto.scryptSync(String(pw), s, 32).toString("hex");
const now = Date.now();
db0.users.push({ id: "u_v360_w", username: "v360_wh", name: "V360仓管", role: "warehouse", enabled: true, createdAt: now, mustChangePw: false, salt, passHash: hashPw("E2e#V360!w", salt) });
db0.params = Object.assign(db0.params || {}, { receivingOn: 0, strictFifo: 1 });
db0.rcsConfig = null; db0.wmasConfig = null; db0.rcsStations = {}; db0.agvQueue = [];

// 合成零件（真实字典无此号）；账本行挂 NB04 720+ 远离生产占用与 V351 的 710+。
const P1 = "66V360PA01"; // 事故主案：在途站台态（无账本行、流水挂CK）→ 修前不提醒、修后提醒
const P2 = "66V360PB01"; // 在途但不在白名单（未盖章未叫车、库存在二楼）→ 仍不提醒（v351 语义保留）
const P3 = "66V360PC01"; // 在途但单已跳过行 → 不提醒
const P4 = "66V360PD01"; // NB04 在架老路径 → 提醒不回退
const P5 = "66V360PE01"; // 无任何流水无账本行的干净码 → 不提醒
const C = { A: "V360BOX000A", B: "V360BOX000B", C: "V360BOX000C", D: "V360BOX000D", E: "V360BOX000E", G2: "V360GONE00B" };
db0.ledger = db0.ledger || [];
const mkRow = (c, pn, slot) => ({ c, l: "NB04-A-01-" + slot, q: 300, t: now - 600000, p: pn, n: "V360测试框", b: "2026-12-24", f: "托盘", mv: "人工", src: "V360", by: "V360仓管" });
// P2 的库存放二楼货架（非 NB04）→ pickSuggest 建议它而非在途新框，白名单不含在途码
db0.ledger.push(
  mkRow(C.D, P4, "721"),
  { c: C.G2, l: "NB02-C-04-7F", q: 300, t: now - 900000, p: P2, n: "V360在架框", b: "2026-12-20", f: "托盘", mv: "人工", src: "V360", by: "V360仓管" });
// 有效采集流水：A/B/C 账本无行、st 挂站台 = AGV 送达在途态（生产 N26L240120 同构：
// 18:28 二楼采集流水落账后 AGV 叉走送 CK，账本行摘除，只剩这条有效流水；19:44 起连扫 5 次全被防重拦）。
db0.scanlog = db0.scanlog || {};
const mkSl = (c, pn, st, t) => ({ k: c + "|B2026-12-24-TEST|" + t, code: c, wt: 0, st, gl: "", ct: "", rm: "", batch: "B2026-12-24-TEST", cx: false, t, pn, q: 300, mk: "2026-12-24T15:28:51", op: "V360仓管", nm: "V360测试件", lot: "2026-12-24", mc: "", pid: "", cxAt: 0 });
db0.scanlog[C.A + "|B2026-12-24-TEST|" + (now - 300000)] = mkSl(C.A, P1, "NB02-CK-02", now - 300000);
db0.scanlog[C.B + "|B2026-12-24-TEST|" + (now - 300000)] = mkSl(C.B, P2, "NB02-CK-02", now - 300000);
db0.scanlog[C.C + "|B2026-12-24-TEST|" + (now - 300000)] = mkSl(C.C, P3, "NB02-CK-02", now - 300000);
db0.requisitions = db0.requisitions || [];
const mkReq = (id, no, items, rush) => ({ id, no, by: "u_v360_w", byName: "V360物料员", items, status: "accepted", rush: !!rush, rushBy: rush ? "V360物料员" : "", createdAt: new Date(now - 3600000).toISOString(), history: [] });
db0.requisitions.push(
  // A 事故复现：qty300 未发、盖章+叫车都是本框（生产 issued 前状态）
  mkReq("rq_v360_a", "LLV360A", [{ partNo: P1, itemName: "V360件", qty: 300, issued: [], sugCodes: [C.A], agvCalled: [{ c: C.A, t: now - 200000, s: "NB02-CK-02", task: "AGV-V360-1" }] }], true),
  // B 白名单外：盖章=[在架框]，在途新框未盖章未叫车
  mkReq("rq_v360_b", "LLV360B", [{ partNo: P2, itemName: "V360件", qty: 300, issued: [], sugCodes: [C.G2] }]),
  // C 已跳过行
  mkReq("rq_v360_c", "LLV360C", [{ partNo: P3, itemName: "V360件", qty: 300, issued: [], skipped: true, skipReason: "无货跳过" }]),
  // D NB04 在架老路径
  mkReq("rq_v360_d", "LLV360D", [{ partNo: P4, itemName: "V360件", qty: 300, issued: [], sugCodes: [C.D] }]));
fs.writeFileSync(path.join(TDIR, "db.json"), JSON.stringify(db0));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fail = 0, total = 0;
const chkT = (n, c, info) => { total++; if (!c) fail++; console.log(`${c ? "PASS" : "FAIL!"} [${n}]${info !== undefined ? " " + JSON.stringify(info) : ""}`); };
async function post(p2, tk, body) { const r = await fetch(BASE + p2, { method: "POST", headers: { "Content-Type": "application/json", ...(tk ? { Authorization: "Bearer " + tk } : {}) }, body: JSON.stringify(body) }); return { status: r.status, json: await r.json().catch(() => ({})) }; }
async function get(p2, tk) { const r = await fetch(BASE + p2, { headers: tk ? { Authorization: "Bearer " + tk } : {} }); return { status: r.status, json: await r.json().catch(() => ({})) }; }
const prodLive0 = Object.values((JSON.parse(fs.readFileSync(path.join(SRC, "db.json"), "utf8")).scanlog) || {}).filter((x) => !x.cx).length;

// 启动前端口预清理（v332/v339/v351 同族坑）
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
  let up = false; for (let i = 0; i < 240 && !up; i++) { await sleep(500); try { const r = await fetch(BASE + "/api/health"); const j = await r.json(); up = r.ok && j.boot && j.boot.ready === true; } catch (_) {} } // 等 boot.ready：账本增大后自检可超10s，health ok≠可登录（503自愈中）
  if (!up) { console.log("FAIL! 隔离实例未就绪"); srv.kill(); process.exit(1); }
  console.log("隔离实例就绪 (PORT " + PORT + ") —— v360 在途归属提醒补盲端到端");
  try {
    const wh = (await post("/api/login", null, { username: "v360_wh", password: "E2e#V360!w" })).json.token;
    const checkOf = async (c) => (await get("/api/label/check?c=" + c, wh)).json;
    const nil = (x) => x === null || x === undefined;

    // ===== A 事故主案：N26L240120 同构（账本无行、流水挂站台、盖章+叫车=本框）=====
    const ra = await checkOf(C.A);
    // v360 定案：防重语义不改（在途态有有效流水照拦，不开重复录入口子）；修的是 PDA——claim 存在即先弹归属窗
    chkT("A1 在途态防重拦截语义不变但归属仍下发（PDA先弹归属窗再走拦截链）", ra.blockIn === true && /已有采集记录/.test(String(ra.reason || "")) && !!ra.claim, { blockIn: ra.blockIn, reason: ra.reason, claim: !!ra.claim });
    chkT("A2 在途框提醒归属（修前此处静默）", !!ra.claim && ra.claim.no === "LLV360A" && ra.claim.by === "V360物料员", { claim: ra.claim });
    chkT("A3 零件号/件数取自流水（账本无行不再短路）", !!ra.claim && ra.claim.pn === P1 && ra.claim.q === 300 && ra.claim.need === 300, { claim: ra.claim });
    chkT("A4 带站台位 stn（PDA 实况行「料已在站台」）", !!ra.claim && ra.claim.stn === "NB02-CK-02", { stn: ra.claim && ra.claim.stn });
    chkT("A5 急料标记随行", !!ra.claim && ra.claim.rush === true);
    chkT("A6 直达单id随行", !!ra.claim && ra.claim.rid === "rq_v360_a");

    // ===== B 白名单外仍不提醒（v351 宁少弹勿误导语义保留）=====
    const rb = await checkOf(C.B);
    chkT("B1 在途但未盖章未叫车且库存在二楼 → 不提醒", nil(rb.claim), { claim: rb.claim });

    // ===== C 已跳过行不提醒 =====
    const rc = await checkOf(C.C);
    chkT("C1 在途但单行已跳过 → 不提醒", nil(rc.claim), { claim: rc.claim });

    // ===== D NB04 在架老路径不回退 =====
    const rd = await checkOf(C.D);
    chkT("D1 NB04 在架框仍提醒（v339/v351 老路径）", !!rd.claim && rd.claim.no === "LLV360D" && rd.claim.q === 300, { claim: rd.claim });
    chkT("D2 在架态 stn 为空（实况行只在在途态出现）", !!rd.claim && !rd.claim.stn, { stn: rd.claim && rd.claim.stn });

    // ===== E 干净码不提醒 =====
    const re = await checkOf(C.E);
    chkT("E1 无流水无账本行的干净码不提醒", nil(re.claim), { claim: re.claim });

    // ===== F 源码口径锚 =====
    const src = fs.readFileSync(path.join(__dirname, "server.js"), "utf8");
    chkT("F1 零件号取源序：账本行→最新有效流水", src.includes("const cpn = String((st.inLedger[0] || {}).p || (_slNew || {}).pn || '').toUpperCase();"));
    chkT("F2 在途触发面：账本无行∧流水挂站台", src.includes("const stnFlow = !st.inLedger.length && !!(_slNew && /-CK-/i.test(String(_slNew.st || '')));"));
    chkT("F3 触发三条件并集", src.includes("if (cpn && (recvLoc || recvMode || stnFlow))"));
    chkT("F4 v351 行过滤锚未动", /String\(i\.partNo \|\| ''\)\.toUpperCase\(\) === cpn && !i\.skipped && !i\.transferred/.test(src));
    chkT("F5 v351 白名单排除锚未动", /if \(_allow\.size && !_allow\.has\(cs\)\) continue;/.test(src));
    const dart = fs.readFileSync(path.join(__dirname, "..", "lib", "main.dart"), "utf8");
    chkT("F6 PDA 弹窗实况行（料已在站台）", dart.includes('料已在站台 ${cl["stn"]}，可直接去发料'));
    chkT("F7 归属窗先于防重链（v360：删blockIn门槛，claim在即弹）", dart.includes("final go = await _showClaimDialog(") && /r\["claim"\] is Map\) \{ \/\/ ㊵v360/.test(dart) && !/r\["blockIn"\] != true &&\s*\n\s*r\["claim"\] is Map/.test(dart));
    // ㊵v360b 预检网络异常静默旁路根治（12-24 首扫没弹的另一半根因：预检超时→离线降级→提醒丢失零提示）
    chkT("F8 预检net异常先补试一次（6s，只读幂等）", /if \(r\["net"\] == true\) \{\s*\n\s*\/\/ ㊵v360b/.test(dart) && dart.includes("recv: recv, ret: ret, reShelf: reShelf, timeoutSec: 6"));
    chkT("F9 离线放行不再静默（明示未核验+本机留痕）", dart.includes('LocalLog.op("预检离线降级"') && dart.includes("归属提醒本次未核验"));
    const auth = fs.readFileSync(path.join(__dirname, "..", "lib", "app_auth.dart"), "utf8");
    chkT("F10 labelCheck 封装支持补试超时参数", /int timeoutSec = 10\}\) async =>/.test(auth) && /token: await AuthStore\.token\(\),\s*\n\s*timeoutSec: timeoutSec\);/.test(auth));

    // ===== H 生产库零污染 =====
    const prodTxt = fs.readFileSync(path.join(SRC, "db.json"), "utf8");
    chkT("H1 生产库无 V360 合成标签", !prodTxt.includes("V360BOX") && !prodTxt.includes("V360GONE"));
    chkT("H2 生产库无 V360 合成单", !prodTxt.includes("rq_v360_"));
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