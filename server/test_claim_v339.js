// ㊳v339 入库归属提醒收窄 · 真实 HTTP 端到端（用户实锤：不在领料单上的料也被提醒）
// 修前：watchlist 仅预约（无任何开放领料单）也返回 claim → PDA 弹「谁预约的料」=误报。
// 修后：只有开放单（pending/accepted/ready）对该零件确有未发缺口（qty-issued>0）才返回 claim；
//       预约名单只作附注；多单急料优先（行级急同口径）；claim 附 rid/need/q/pn/rush 供 PDA 弹窗直达发料。
// 框架同 test_dup_e2e_v167：隔离实例 + DATA_DIR 副本 + 合成 V339 标签 + 断开 RCS/WMAS，生产库零写入。
const fs = require("fs");
const path = require("path");
const cp = require("child_process");
const crypto = require("crypto");

const SRC = path.join(__dirname, "data");
const TDIR = path.join(__dirname, "data_e2e_claim_v339");
const PORT = 8379;
const BASE = "http://127.0.0.1:" + PORT;
if (!fs.existsSync(TDIR)) fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(SRC, "db.json"), path.join(TDIR, "db.json"));
fs.copyFileSync(path.join(SRC, "secret.key"), path.join(TDIR, "secret.key"));

const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, "db.json"), "utf8"));
const salt = crypto.randomBytes(16).toString("hex");
const hashPw = (pw, s) => crypto.scryptSync(String(pw), s, 32).toString("hex");
const now = Date.now();
db0.users.push({ id: "u_v339_w", username: "v339_wh", name: "V339仓管", role: "warehouse", enabled: true, createdAt: now, mustChangePw: false, salt, passHash: hashPw("E2e#V339!w", salt) });
db0.params = Object.assign(db0.params || {}, { receivingOn: 0 }); // 来料区按生产现值关闭，首扫不被登记闸干扰
db0.rcsConfig = null; db0.wmasConfig = null; db0.rcsStations = {}; db0.agvQueue = [];

// 合成零件五枚（真实字典无此号，杜绝与生产单/预约撞号）
const PA = "66V339PA01"; // 仅预约、无单 → 修后不得提醒（误报主案）
const PB = "66V339PB01"; // 开放单有缺口 + 预约 → 提醒，watch 只作附注
const PC = "66V339PC01"; // 普通单在前 + 急单在后 → 急单优先直达
const PD = "66V339PD01"; // 单已发齐 → 不得提醒
const PE = "66V339PE01"; // 无任何单/预约 → 不得提醒
const CODES = { A: "V339BOX000A", B: "V339BOX000B", C: "V339BOX000C", D: "V339BOX000D", E: "V339BOX000E" };
// 合成账本行：全挂一楼来料区 NB04（recvLoc 成立=二楼采集归属场景），格位 700+ 远离生产占用
db0.ledger = db0.ledger || [];
const mkRow = (c, pn, slot) => ({ c, l: "NB04-A-01-" + slot, q: 30, t: now - 600000, p: pn, n: "V339测试框", b: "2026-12-20", f: "托盘", mv: "人工", src: "V339", by: "V339仓管" });
db0.ledger.push(mkRow(CODES.A, PA, "701"), mkRow(CODES.B, PB, "702"), mkRow(CODES.C, PC, "703"), mkRow(CODES.D, PD, "704"), mkRow(CODES.E, PE, "705"));
// 合成预约：A 仅预约（误报案）；B 预约+开放单（附注案）
db0.watchlist = db0.watchlist || [];
db0.watchlist.push({ id: "w_v339_a", userId: "u_v339_w", partNo: PA, want: 2, filledReq: "", createdAt: now });
db0.watchlist.push({ id: "w_v339_b", userId: "u_v339_w", partNo: PB, want: 1, filledReq: "", createdAt: now });
// 合成领料单：B 普通单缺口 50；C 普通单在前+行级急单在后；D 已发齐
db0.requisitions = db0.requisitions || [];
const mkReq = (id, no, pn, qty, issued, rush, itemRush) => ({ id, no, by: "u_v339_w", byName: "V339物料员", items: [{ partNo: pn, itemName: "V339件", qty, issued: issued || [], rush: !!itemRush }], status: "accepted", rush: !!rush, rushBy: rush ? "V339物料员" : "", createdAt: new Date(now - 3600000).toISOString(), history: [] });
db0.requisitions.push(mkReq("rq_v339_b", "LLV339B", PB, 80, [{ q: 30 }], false, false)); // 缺口50
db0.requisitions.push(mkReq("rq_v339_c1", "LLV339C1", PC, 40, [], false, false)); // 普通在前
db0.requisitions.push(mkReq("rq_v339_c2", "LLV339C2", PC, 20, [], false, true)); // 行级急在后 → 应直达它
db0.requisitions.push(mkReq("rq_v339_d", "LLV339D", PD, 30, [{ q: 30 }], false, false)); // 发齐
fs.writeFileSync(path.join(TDIR, "db.json"), JSON.stringify(db0));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fail = 0, total = 0;
const chkT = (n, c, info) => { total++; if (!c) fail++; console.log(`${c ? "PASS" : "FAIL!"} [${n}]${info !== undefined ? " " + JSON.stringify(info) : ""}`); };
async function post(p2, tk, body) { const r = await fetch(BASE + p2, { method: "POST", headers: { "Content-Type": "application/json", ...(tk ? { Authorization: "Bearer " + tk } : {}) }, body: JSON.stringify(body) }); return { status: r.status, json: await r.json().catch(() => ({})) }; }
async function get(p2, tk) { const r = await fetch(BASE + p2, { headers: tk ? { Authorization: "Bearer " + tk } : {} }); return { status: r.status, json: await r.json().catch(() => ({})) }; }
const prodLive0 = Object.values((JSON.parse(fs.readFileSync(path.join(SRC, "db.json"), "utf8")).scanlog) || {}).filter((x) => !x.cx).length;

// ㊳v339 启动前端口预清理：历史残留的隔离实例（代理壳孙进程杀不净，v332 同族坑）若仍监听本端口，
// 探活会命中旧实例（旧夹具无本轮合成单）→ 登录挂起/断言假失败。只清占用本测试专用端口的进程。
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
  console.log("隔离实例就绪 (PORT " + PORT + ") —— v339 归属提醒收窄端到端");
  try {
    const wh = (await post("/api/login", null, { username: "v339_wh", password: "E2e#V339!w" })).json.token;
    const claimOf = async (c) => (await get("/api/label/check?c=" + c, wh)).json.claim;

    // ===== A 误报主案：仅预约、无任何领料单 → 不得提醒 =====
    const ca = await claimOf(CODES.A);
    chkT("A1 仅预约无单不提醒（修前此处误报）", ca === null || ca === undefined, { claim: ca });

    // ===== B 有单有预约：提醒，预约只作附注，账目字段齐 =====
    const cb = await claimOf(CODES.B);
    chkT("B1 开放单有缺口 → 提醒", !!cb && cb.by === "V339物料员", { claim: cb });
    chkT("B2 单号正确", !!cb && cb.no === "LLV339B");
    chkT("B3 预约人作附注", !!cb && cb.watch === "V339仓管");
    chkT("B4 缺口=需求80-已发30=50", !!cb && cb.need === 50);
    chkT("B5 本框件数/零件号随行", !!cb && cb.q === 30 && cb.pn === PB);
    chkT("B6 直达单id", !!cb && cb.rid === "rq_v339_b");

    // ===== C 多单急料优先（行级急同口径）=====
    const cc = await claimOf(CODES.C);
    chkT("C1 行级急单直达（普通单在前也不抢；no为合集、急单居首）", !!cc && cc.rid === "rq_v339_c2" && String(cc.no).split("、")[0] === "LLV339C2", { claim: cc });
    chkT("C2 急标透出", !!cc && cc.rush === true);
    chkT("C3 缺口取直达单（20）", !!cc && cc.need === 20);
    chkT("C4 下单人合集含两单同人去重", !!cc && cc.by === "V339物料员");

    // ===== D 已发齐的单不算缺口 → 不提醒 =====
    const cd = await claimOf(CODES.D);
    chkT("D1 发齐单不提醒", cd === null || cd === undefined, { claim: cd });

    // ===== E 无单无预约 → 不提醒 =====
    const ce = await claimOf(CODES.E);
    chkT("E1 干净零件不提醒", ce === null || ce === undefined, { claim: ce });

    // ===== F 预约已兑现（filledReq）不再作附注 =====
    // 直接改副本重启太重，改用服务端语义核验：B 的预约标记兑现后 watch 应为空。
    // 通过再推一条 watchlist 兑现态到副本不可行（实例内存态），改为静态断言源码口径：
    const src = fs.readFileSync(path.join(__dirname, "server.js"), "utf8");
    chkT("F1 源码：预约名单仅在 hits.length 时收集", /if \(hits\.length\) \{ \/\/ 预约名单只作附注/.test(src));
    chkT("F2 源码：filledReq 过滤仍在", /w\.filledReq\) continue/.test(src));
    chkT("F3 源码：claim 仅在 bys/nos 非空时构造", /if \(bys\.length \|\| nos\.length\) claim =/.test(src));

    // ===== G PDA 弹窗锚（main.dart 静态；㊳v339b 弹窗前置到扫码瞬间、去发料中止采集）=====
    const dart = fs.readFileSync(path.join(__dirname, "..", "lib", "main.dart"), "utf8");
    chkT("G1 弹窗方法存在且返回分流布尔", dart.includes("Future<bool> _showClaimDialog(Map<String, dynamic> cl)"));
    chkT("G2 双键：继续采集/去发料", dart.includes('Text("继续采集")') && dart.includes('Text("去发料")'));
    chkT("G3 去发料写跳号直达单id", /kReqJump\.value = "\$rid@/.test(dart));
    // G4 v339b：弹窗在查重放行后、保存前 await（不再入账后 unawaited 补弹）
    chkT("G4 扫码即弹（查重内 await，保存前）", dart.includes("final go = await _showClaimDialog(") && !dart.includes("unawaited(_showClaimDialog(cl))"));
    chkT("G5 旧文案已移除（预约-only横条+入账后提示）", !dart.includes("预约的料，转入二楼后即可发料") && !dart.includes("本框已采集入账"));
    // G6 v339b：去发料中止本次采集（return true 不落账）+清输入防残留码+回焦
    chkT("G6 去发料中止采集并清输入回焦", /if \(go\) \{[\s\S]{0,400}?_goodsInputCtrl\.clear\(\);[\s\S]{0,120}?return true;/.test(dart));
    // G7 v339b：入账后消费块已删（不重复提示）；㊵v360 起 blockIn 不再挡归属窗（在途态必命中防重，
    // 旧门槛吞掉提醒）——claim 在即先弹，继续采集再走原拦截/强过链
    chkT("G7 入账后不再弹+归属窗先于防重链（v360）", dart.includes("归属提醒已前置到扫码查重时") && /r\["claim"\] is Map\) \{ \/\/ ㊵v360/.test(dart) && !/r\["blockIn"\] != true &&\s*\n\s*r\["claim"\] is Map/.test(dart));
    // G8 新文案：不必入二楼位直接发 + 点空白=继续（barrierDismissible）
    chkT("G8 新文案与点空白继续", dart.includes("这框不必入二楼货位/货架") && dart.includes("barrierDismissible: true, // 点空白=继续采集"));

    // ===== H 生产库零污染 =====
    const prodTxt = fs.readFileSync(path.join(SRC, "db.json"), "utf8");
    chkT("H1 生产库无 V339 合成标签", !prodTxt.includes("V339BOX"));
    chkT("H2 生产库无 V339 合成单", !prodTxt.includes("rq_v339_"));
    chkT("H3 生产库有效流水条数未变", Object.values(JSON.parse(prodTxt).scanlog || {}).filter((x) => !x.cx).length === prodLive0);
  } catch (e) {
    total++; fail++; console.log("FAIL! 异常：" + e.message + "\n" + (e.stack || "").split("\n").slice(0, 4).join("\n"));
  } finally {
    // ㊳v339 Windows 收尾强杀进程树：srv.kill 只发 SIGTERM，server 优雅退出（存曲线等）可能慢于
    // 本进程 exit → 孤儿 server 残留占端口，下一轮探活命中旧实例=假超时（v332 同族坑）。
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