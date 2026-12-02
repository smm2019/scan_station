// ㉖v303 整托盘点「一托一单·全标签核对」端到端验证
// 事故原型（12-02 0823 现场三截图实锤，会话0823 / NB02-D-01-2F / N26J210294+N26J210313）：
//   整托 2 标签同批发起 → v203 合并闸只查【已入库】工单，同批 reqCodes 各自建单时对方尚未入库
//   = 漏网 → 2 张工单 2 台 AGV 拉同一物理托；且扫任一标签整单即转已核对 → 另一标签没验就归位回架。
// 修复：①同批兄弟码闸门（先建单者收编 sibs，后到标签 covered 幂等归入同一单）；
//   ②整托=一次搬运、【全标签】核对：scanLog 逐码留痕各比各账面，兄弟集扫齐才 scanned；
//     未扫齐保持 atStation（return 只认 scanned/mismatch，归位闸天然锁死）；
//   ③旧单（无 sibs）首次核对时账本回退算出的兄弟集写回工单（升级窗口同样全扫闭环）。
// ★ 夹具纪律（v203 同款）：发起用托组与预置工单托组严格分离——active 在途单会拦重复发起，
//   同码混用会把 ① 直接挡死。
// ★ 为什么必须真跑：①同批合并闸是 start 内新控制流，静态看不出；②部分完成/扫齐/归位拒绝三条
//   行为互斥，只有真实 HTTP 分别命中才算证明；③逐码数量比对与重扫覆盖只在真实请求下可验。
const fs = require("fs");
const path = require("path");
const cp = require("child_process");
const crypto = require("crypto");

const TDIR = path.join(__dirname, "data_e2e_palletone_v303");
const PORT = Number(process.env.PL_PORT || 8511);
const BASE = "http://127.0.0.1:" + PORT;
if (fs.existsSync(TDIR)) fs.rmSync(TDIR, { recursive: true, force: true });
fs.mkdirSync(TDIR, { recursive: true });
fs.copyFileSync(path.join(__dirname, "data", "db.json"), path.join(TDIR, "db.json"));
const sk = path.join(__dirname, "data", "secret.key");
if (fs.existsSync(sk)) fs.copyFileSync(sk, path.join(TDIR, "secret.key"));

const db0 = JSON.parse(fs.readFileSync(path.join(TDIR, "db.json"), "utf8"));
const U = (s) => String(s == null ? "" : s).trim().toUpperCase();
const salt = crypto.randomBytes(16).toString("hex");
const hp = (p, s) => crypto.scryptSync(String(p), s, 32).toString("hex");
const PW = "E2e#P3!one";
db0.users.push({ id: "u_pl_wh", username: "pl_wh", name: "整托闭环仓管", role: "warehouse", enabled: true, createdAt: Date.now(), mustChangePw: false, salt, passHash: hp(PW, salt) });
db0.params = Object.assign(db0.params || {}, { receivingOn: 0, reqHoursOn: 0, countConc: 3, countAutoDeploy: 0 });
delete db0.rcsConfig; delete db0.wmasConfig; db0.agvDispatchMode = "dry";

const PN = "8894089977";
// 托组1（发起专用，无预置工单）：双标签混托 120/80 + 单标签托 50
const A = "N26PL303001A", B = "N26PL303001B", C1 = "N26PL303003C";
// 托组2（预置工单专用）：双标签 120/80 → pc_full 全扫场景 + pc_legacy 旧单回补场景
const S = "N26PL303002S", T = "N26PL303002T";
const now = Date.now();
db0.ledger = (db0.ledger || []).filter((x) => U(x.p) !== PN);
const L = (c, q, pid, slot) => ({ c, p: PN, n: "整托闭环件", q, l: slot, f: "1800*1200_2", b: "2026-11-01", t: Date.now() - 12 * 864e5, mv: "登记", src: "TEST", pid });
db0.ledger.push(L(A, 120, "TPV303ONE", "NB02-A-31-1F"));
db0.ledger.push(L(B, 80, "TPV303ONE", "NB02-A-31-1F"));
db0.ledger.push(L(C1, 50, "TPV303SGT", "NB02-A-32-1F"));
db0.ledger.push(L(S, 120, "TPV303TWO", "NB02-A-33-1F"));
db0.ledger.push(L(T, 80, "TPV303TWO", "NB02-A-33-1F"));
db0.ledger.push(L("N26PL303004D", 50, "TPV303SGL", "NB02-A-34-1F"));

const mkRec = (id, code, state, extra) => Object.assign({ id, code, sid: "PL303", from: "NB02-A-33-1F", part: PN, nm: "整托闭环件", f: "1800*1200_2", qty: 200, ageDays: 12, state, station: "NB02-CK-01", uid: "u_pl_wh", by: "整托闭环仓管", at: now, updAt: now, arriveAt: now, taskNo: "", taskNo2: "", outQueued: 0, backQueued: 0, diff: null }, extra || {});
db0.counts = [
  mkRec("pc_full", S, "atStation", { sibs: [S, T] }),   // 全扫闸主场景
  mkRec("pc_legacy", S, "atStation", {}),               // 旧单无 sibs → 回补 + 部分完成窗内重扫纠正
  mkRec("pc_qty", S, "atStation", { sibs: [S, T] }),    // 数量不符链：扫齐后 diff 钉在不符码上
  mkRec("pc_single", "N26PL303004D", "atStation", { sibs: ["N26PL303004D"], from: "NB02-A-34-1F", qty: 50 }), // 单标签回归（v123d B5 同款守门下走预置单）
];
fs.writeFileSync(path.join(TDIR, "db.json"), JSON.stringify(db0));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fail = 0, total = 0;
const C = (n, c, i) => { total++; if (!c) fail++; console.log(`${c ? "✅" : "❌"} ${n}${i !== undefined ? "  [" + i + "]" : ""}`); };
const post = async (p2, tk, body) => { const r = await fetch(BASE + p2, { method: "POST", headers: { "Content-Type": "application/json", ...(tk ? { Authorization: "Bearer " + tk } : {}) }, body: JSON.stringify(body || {}) }); return { status: r.status, json: await r.json().catch(() => ({})) }; };
const getj = async (p2, tk) => { const r = await fetch(BASE + p2, { headers: tk ? { Authorization: "Bearer " + tk } : {} }); return { status: r.status, json: await r.json().catch(() => ({})) }; };
const recOf = async (tk, id) => ((((await getj("/api/count/list?all=1", tk)).json || {}).list) || []).find((x) => x.id === id) || {};

(async () => {
  const srv = cp.spawn(process.execPath, [path.join(__dirname, "server.js")], { env: { SELFTEST_NO_LIVE: '1', SELFTEST_NO_SHGATE: '1', ...process.env, PORT: String(PORT), HOST: "127.0.0.1", DATA_DIR: TDIR }, stdio: ["ignore", "pipe", "pipe"] });
  let up = false; for (let i = 0; i < 40 && !up; i++) { await sleep(250); try { up = (await fetch(BASE + "/api/health")).ok; } catch (_) {} }
  if (!up) { console.log("❌ 实例未就绪"); srv.kill(); process.exit(1); }
  let out = ""; srv.stdout.on("data", (d) => { out += d; }); srv.stderr.on("data", (d) => { out += d; });
  try {
    const tk = (await post("/api/login", null, { username: "pl_wh", password: PW, dev: "PL", kind: "pda" })).json.token;
    if (!tk) throw new Error("无法登录");
    C("护栏 仓管登录 + 夹具（发起托120/80+50，工单托120/80）", !!tk);

    // ① 0823 截图复刻：同批点名 [A,B,C1] → 整托只建 1 单，B 幂等 covered，总单数=2（非 3）
    const s1 = await post("/api/count/start", tk, { codes: [A, B, C1], pickBatch: "PL303BATCH" });
    const list1 = (s1.json.list || []);
    const oB = (s1.json.out || []).find((x) => x.code === B) || {};
    const sibOrder = list1.find((r) => (r.sibs || []).includes(A) && (r.sibs || []).includes(B));
    C("★★★ 同批整托双标签只建一张单（0823复刻：总单数=2非3）", s1.json.ok === true && list1.length === 2 && !!sibOrder && list1.filter((r) => (r.sibs || []).length === 2).length === 1, `单数=${list1.length}`);
    C("★★★ 后到兄弟标签=幂等covered指向同一单", oB.ok === true && oB.src === "covered" && sibOrder && oB.id === sibOrder.id, JSON.stringify(oB).slice(0, 90));

    // ② 全扫闸：扫第一个标签=部分完成，保持 atStation
    const m1 = await post("/api/count/scan", tk, { id: "pc_full", barcode: S, mesQty: 120 });
    C("★★★ 整托扫首标签=partial部分完成（不再一扫即过）", m1.json.ok === true && m1.json.match === true && m1.json.partial === true && (m1.json.need || []).join() === T && m1.json.scannedN === 1 && m1.json.totalN === 2, `need=${JSON.stringify(m1.json.need)} scannedN=${m1.json.scannedN}`);
    C("★★ 部分完成不改状态（atStation，等扫齐）", (await recOf(tk, "pc_full")).state === "atStation", '');

    // ③ 未扫齐期间归位被闸死（扫不全发不了归位——截图隐患的正解）
    const retEarly = await post("/api/count/return", tk, { id: "pc_full" });
    C("★★★ 未核对齐工单归位被拒（全扫前框回不了架）", retEarly.json.ok === false && /不可归位/.test(String(retEarly.json.msg)), String(retEarly.json.msg).slice(0, 40));

    // ④ 扫齐第二标签 → scanned
    const m2 = await post("/api/count/scan", tk, { id: "pc_full", barcode: T, mesQty: 80 });
    C("★★★ 扫齐全部标签转scanned（整托闭环）", m2.json.ok === true && m2.json.partial !== true && (await recOf(tk, "pc_full")).state === "scanned", `state=${(await recOf(tk, "pc_full")).state}`);

    // ⑤ 单标签托回归：预置 pc_single 台单，扫一次即 scanned（无 partial，v123d 同构行为逐字保持）
    const m5 = await post("/api/count/scan", tk, { id: "pc_single", barcode: "N26PL303004D", mesQty: 50 });
    C("★★ 单标签托扫一次直接scanned（旧行为逐字回归）", m5.json.ok === true && m5.json.match === true && m5.json.partial !== true && m5.json.qtyOk === true && (await recOf(tk, "pc_single")).state === "scanned", `partial=${m5.json.partial}`);

    // ⑥ 逐码数量不符（pc_qty 单）：T 报 999（账面 80）partial 即暴露 → 扫齐后 diff 钉在 T
    const bad1 = await post("/api/count/scan", tk, { id: "pc_qty", barcode: T, mesQty: 999 });
    C("★★ 该标签MES不符即时暴露partial", bad1.json.ok === true && bad1.json.match === true && bad1.json.partial === true && bad1.json.qtyOk === false, `qtyOk=${bad1.json.qtyOk}`);
    const bad2 = await post("/api/count/scan", tk, { id: "pc_qty", barcode: S, mesQty: 120 });
    const rQty = await recOf(tk, "pc_qty");
    C("★★★ 扫齐但存在不符标签→diff指向该码账实（逐码比对非全托合计）", bad2.json.ok === true && (rQty.diff || {}).kind === "qty" && String((rQty.diff || {}).label) === T && (rQty.diff || {}).expect === 80 && (rQty.diff || {}).actual === 999, JSON.stringify(rQty.diff).slice(0, 90));

    // ⑦ 部分完成窗内重扫纠正（pc_legacy，保持 atStation 才可重扫）：T 先错后对→扫齐时 diff 清零
    const w1 = await post("/api/count/scan", tk, { id: "pc_legacy", barcode: T, mesQty: 999 });
    const w2 = await post("/api/count/scan", tk, { id: "pc_legacy", barcode: T, mesQty: 80 });
    const w3 = await post("/api/count/scan", tk, { id: "pc_legacy", barcode: S, mesQty: 120 });
    const rFix = await recOf(tk, "pc_legacy");
    C("★★★ 部分完成窗内重扫覆盖（scanLog逐码纠正）→扫齐scanned且diff清零", w1.json.partial === true && w2.json.partial === true && w3.json.ok === true && w3.json.partial !== true && rFix.state === "scanned" && (rFix.diff === null || rFix.diff === undefined), `state=${rFix.state} diff=${JSON.stringify(rFix.diff)}`);
    C("★★★ 旧单无sibs经首扫回补兄弟集[S,T]（升级窗口全扫闭环）", JSON.stringify((rFix.sibs || []).slice().sort()) === JSON.stringify([S, T].sort()), `sibs=${JSON.stringify(rFix.sibs)}`);

    C("★ 进程存活", (await fetch(BASE + "/api/health")).ok === true);
  } catch (e) {
    total++; fail++; console.log("❌ 异常：" + e.message + "\n" + String(out).split("\n").slice(-12).join("\n"));
  } finally {
    srv.kill(); await sleep(500);
    try { fs.rmSync(TDIR, { recursive: true, force: true }); } catch (_) {}
  }
  console.log("\n结果: " + (total - fail) + " 通过 / " + fail + " 失败  （隔离副本，生产库零写入）");
  process.exit(fail ? 1 : 0);
})();
