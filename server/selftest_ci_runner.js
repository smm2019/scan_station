#!/usr/bin/env node
// ===================== ㉖v171 第0层②：一键测试门禁 =====================
// 动因（用户质问"难道只能问你吗"的技术答案）：
//   仓库里有 106 个 test_*.js，但 CI（.github/workflows/build_apk.yml）只做
//   build_runner → flutter analyze → build apk，【一个测试都不跑】。这些测试只有人
//   手工 node 执行时才有效力 → 质量保障是单点人力依赖，助手不在场就归零。
//
// 必须解决的四个真问题（否则门禁第一天就被禁用）：
//  ① 94/106 读 server/data/db.json，而 server/data/ 在 .gitignore 里 —— CI 全新 checkout
//     拿不到它。若按"跑不了=失败"CI 必然全红。故依赖生产库且库不存在时判 SKIP 并明确
//     计数，绝不判 FAIL（SKIP 数醒目打印，不藏）。
//  ② 存在既有测试债（例 test_fifo_lock_v114 沙箱缺 P 注入报 ReferenceError，已用 HEAD
//     对照确认非本次引入）。若算失败，门禁第一次跑就红 → 必然被关掉。故用 baseline 只卡
//     【新增】失败，并把豁免数量醒目打出来（可被审查、不会静默当成绿）。
//  ③ 只看退出码会漏判：有测试打印 FAIL 却仍 exit 0。故双判定（退出码 + 输出内容），
//     并识别崩溃特征（ReferenceError/TypeError/ENOENT），它比 FAIL 更该拦。
//  ④ ★执行器不能用 spawnSync：套件自己 cp.spawn 起的 server 若因失败路径没被 kill，
//     孙进程会持续持有 stdout/stderr 管道 → spawnSync 的 timeout 只杀直接子进程、
//     管道不关就一直等 → 整套门禁永久卡死（11-12 实测：基线跑到第 5 个套件即无输出，
//     587s 无汇总、无 EXIT 行）。故改异步 spawn + 超时杀【整个进程树】。
//     跨平台：Linux 用 detached 进程组 kill(-pid)；Windows 用 taskkill /T /F。
//
// 串行执行：多个套件共用固定名临时目录（实测 v152 并发会 ENOTEMPTY 抢目录），并行会带来
// 假失败，宁可慢。
//
// 用法：
//   node selftest_ci_runner.js                    # 门禁：新增失败→exit 1
//   node selftest_ci_runner.js --update-baseline  # 重生成豁免清单（人工评审后提交）
//   node selftest_ci_runner.js --only a,b         # 只跑指定套件
//   node selftest_ci_runner.js --list             # 只列分类不执行
'use strict';
const fs = require('fs');
const path = require('path');
const cp = require('child_process');

const HERE = __dirname;
const BASELINE = path.join(HERE, 'selftest-baseline.json');
const DB_FILE = path.join(HERE, 'data', 'db.json');
const PER_TIMEOUT_MS = Number(process.env.SELFTEST_TIMEOUT_MS || 180000);

// ㉖v292 自愈闸豁免统一注入：CI/自测全环境带 SELFTEST_NO_SHGATE=1（跳过 v283 自愈 503 闸）。
// 根因：v225 发版门禁红 20 套件——套件探活 /api/health（闸白名单放行）→探到即登录发业务，撞 sweep 窗被 503 挡死。
// 只注入闸豁免，不动 SELFTEST_NO_LIVE（原义"禁建真实WMAS任务"，由各套件/kit 自管，统一注入会翻转未设套件语义）。
// 生产进程不经 runner 启动，不受影响；test_selfheal_v283 显式置 0 取消豁免真测闸门。
if (process.env.SELFTEST_NO_SHGATE !== '1') process.env.SELFTEST_NO_SHGATE = '1';

const args = process.argv.slice(2);
const MODE_BASELINE = args.includes('--update-baseline');
const MODE_LIST = args.includes('--list');
const onlyArg = (args.find((a) => a.startsWith('--only=')) || '').slice(7);
const onlySet = onlyArg ? new Set(onlyArg.split(',').map((s) => s.trim()).filter(Boolean)) : null;

const CRASH_RE = /ReferenceError|TypeError: |SyntaxError|Cannot find module|ENOENT: no such|EACCES|throw er|FATAL ERROR|RangeError/;
const PASS_MARK_RE = /(通过|PASS|全绿|✅)/;

// 杀整棵进程树（关键：孙进程 server 实例必须一起带走，否则管道不关、端口被占）
function killTree(pid) {
  if (!pid) return;
  try {
    if (process.platform === 'win32') {
      // ㉖v332 双保险：taskkill /T 对经代理壳（agent_host 转launch）的孙进程可能杀不净（12-17 实测
      // 门禁超时后 server 仍监听端口）。补一遍按 ParentProcessId 链自行遍历、逐 PID 强杀。
      cp.spawnSync('taskkill', ['/PID', String(pid), '/T', '/F'], { timeout: 8000 });
      try {
        const r = cp.spawnSync('powershell.exe', ['-NoProfile', '-Command', 'Get-CimInstance Win32_Process | Select-Object ProcessId,ParentProcessId | ConvertTo-Json -Compress'], { timeout: 15000, encoding: 'utf8', maxBuffer: 32e6 });
        const arr = JSON.parse(r.stdout || '[]'); const list = Array.isArray(arr) ? arr : [arr];
        const kids = {}; list.forEach((p) => { (kids[p.ParentProcessId] = kids[p.ParentProcessId] || []).push(p.ProcessId); });
        const doomed = []; const walk = (x) => { (kids[x] || []).forEach((c) => { doomed.push(c); walk(c); }); }; walk(Number(pid));
        doomed.reverse().forEach((c) => { try { cp.spawnSync('taskkill', ['/PID', String(c), '/F'], { timeout: 5000 }); } catch (_) {} });
      } catch (_) {}
    } else process.kill(-pid, 'SIGKILL'); // detached 进程组
  } catch (_) { try { process.kill(pid, 'SIGKILL'); } catch (__) {} }
}

function classify(code, out, timedOut, needDb) {
  if (needDb && !fs.existsSync(DB_FILE)) return { s: 'SKIP', why: '依赖 data/db.json（CI 无此文件，.gitignore 排除）' };
  if (timedOut) return { s: 'TIMEOUT', why: '超 ' + Math.round(PER_TIMEOUT_MS / 1000) + 's 未退出（已强制终止进程树）' };
  if (code !== 0 && CRASH_RE.test(out)) return { s: 'CRASH', why: '进程异常退出 code=' + code };
  const failLines = out.split('\n').filter((l) => /^\s*(FAIL!|FAIL\s|❌)/.test(l) || /\bFAIL\b.*(实际=|期望=)/.test(l));
  const sumFail = (out.match(/(\d+)\s*(?:\/\s*\d+\s*)?失败/g) || []).filter((m) => !/^\s*0\s*(?:\/\s*\d+)?\s*失败/.test(m));
  if (failLines.length || sumFail.length) return { s: 'FAIL', why: '断言失败 ' + (failLines.length || sumFail.length) + ' 处' + (code !== 0 ? ' (code=' + code + ')' : '') };
  if (code !== 0) return { s: 'FAIL', why: '退出码 ' + code + ' 但无失败明细（按失败处理）' };
  if (!PASS_MARK_RE.test(out)) return { s: 'NOTAG', why: 'exit=0 但输出无通过标记（可能中途静默退出）' };
  return { s: 'PASS' };
}

function runOne(file) {
  return new Promise((resolve) => {
    let out = '', timedOut = false, done = false;
    const child = cp.spawn(process.execPath, [path.join(HERE, file)], {
      cwd: HERE, env: process.env,
      stdio: ['ignore', 'pipe', 'pipe'],
      detached: process.platform !== 'win32', // Linux 独立进程组，便于整组回收
    });
    const finish = (code) => { if (done) return; done = true; clearTimeout(timer); resolve({ code, out, timedOut }); };
    const timer = setTimeout(() => { timedOut = true; killTree(child.pid); setTimeout(() => finish(-1), 3000); }, PER_TIMEOUT_MS);
    child.stdout.on('data', (d) => { out += d; if (out.length > 8e6) out = out.slice(-4e6); });
    child.stderr.on('data', (d) => { out += d; if (out.length > 8e6) out = out.slice(-4e6); });
    child.on('error', (e) => { out += '\nSPAWN_ERROR ' + e.message; finish(-1); });
    // ㉖v332 以 exit 为准而非 close：Windows 下 taskkill 杀不净经代理壳启动的孙进程 server，
    // 残留孙进程持有 stdout 管道 → close 永不触发 → 断言全绿的套件被误判 TIMEOUT（12-17 实测
    // ntpl 直跑 24/24 PASS 而门禁 180s/420s 双超时）。exit 后宽限 2s 收管道尾输出，再主动销毁
    // 管道并回收已退出的子进程句柄，残留 server 由超时兜底/人工清场，不再拖死判定。
    child.on('exit', (c) => {
      setTimeout(() => {
        killTree(child.pid); // ㉖v332 正常退出也扫尾：套件 srv.kill 在 Windows 只杀壳，孙进程 server 由这里带走
        try { child.stdout.destroy(); } catch (_) {}
        try { child.stderr.destroy(); } catch (_) {}
        finish(c === null ? -1 : c);
      }, 2000);
    });
    child.on('close', (c) => finish(c === null ? -1 : c));
  });
}

async function main() {
  let files = fs.readdirSync(HERE).filter((f) => /^test_.*\.js$/.test(f)).sort();
  if (onlySet) files = files.filter((f) => onlySet.has(f) || onlySet.has(f.replace(/\.js$/, '')));
  const readSrc = (f) => { try { return fs.readFileSync(path.join(HERE, f), 'utf8'); } catch (_) { return ''; } };
  const needDbOf = (f) => /data['"]?\s*[,+]\s*['"]?db\.json|data\/db\.json|readFileSync\(.*db\.json/.test(readSrc(f));

  // ★静态可移植性门禁（先于执行，任何机器都跑）：套件里写死盘符绝对路径（如 'D:/work_app/...'）
  //   是"本机绿、真机崩"的元凶——本地副本测不出来（D 盘就在），只有换机器才暴露。
  //   11-13 真 CI 首跑：test_race_v154 因写死 D:/... 在 Linux 上 readFileSync 抛错退出码 1，
  //   本地等价副本因 D 盘仍在而判 PASS。静态扫不依赖执行，故能补上"同机测不出换机崩"这个盲区。
  const ABS_WIN_RE = /["'`][A-Za-z]:[\\/]{1,2}/;
  const absOffenders = files
    .map((f) => {
      const s = readSrc(f);
      if (!ABS_WIN_RE.test(s)) return null;
      const ln = s.split(/\r\n|\n/).findIndex((l) => ABS_WIN_RE.test(l));
      return { f, ln: ln + 1, code: (ln >= 0 ? s.split(/\r\n|\n/)[ln] : '').trim().slice(0, 78) };
    })
    .filter(Boolean);
  if (absOffenders.length) {
    console.log('=== selftest 门禁：可移植性静态扫描 ===');
    absOffenders.forEach((o) => console.log('   ★ ' + o.f + ':' + o.ln + ' 写死盘符绝对路径（跨机器必崩）→ ' + o.code));
    console.log('\n❌❌ 门禁不通过：测试不可跨机器复现。请改用 __dirname 相对定位（path.join(__dirname, \'..\', \'lib\', ...)），不要用 --update-baseline 豁免——豁免解决不了"换机器就崩"。');
    return 1;
  }


  if (MODE_LIST) {
    const nd = files.filter(needDbOf).length;
    console.log('套件总数 ' + files.length + '；依赖生产库快照 ' + nd + ' 个（CI 里将 SKIP）；可跑 ' + (files.length - nd) + ' 个');
    console.log('data/db.json 存在: ' + (fs.existsSync(DB_FILE) ? '是（本机可全跑）' : '否（CI 环境）'));
    return 0;
  }

  console.log('=== selftest 门禁 ===');
  console.log('套件 ' + files.length + ' 个 · 串行 · 单套上限 ' + Math.round(PER_TIMEOUT_MS / 1000) + 's');
  console.log('data/db.json: ' + (fs.existsSync(DB_FILE) ? '存在 → 全量可跑' : '【不存在 → 依赖它的判 SKIP（CI 正常态）】') + '\n');

  const results = {};
  const t0 = Date.now();
  for (const f of files) {
    const needDb = needDbOf(f);
    if (needDb && !fs.existsSync(DB_FILE)) { results[f] = { s: 'SKIP', why: '依赖 data/db.json（CI 无此文件）' }; continue; }
    const r = await runOne(f);
    results[f] = classify(r.code, r.out, r.timedOut, needDb);
    const icon = results[f].s === 'PASS' ? '✅' : results[f].s === 'SKIP' ? '⏭ ' : '❌';
    console.log(icon + ' ' + f.padEnd(36) + results[f].s.padEnd(8) + (results[f].why ? '｜' + String(results[f].why).slice(0, 64) : ''));
  }

  const by = (s) => Object.keys(results).filter((k) => results[k].s === s);
  const pass = by('PASS'), skip = by('SKIP');
  const badAll = [].concat(by('FAIL'), by('CRASH'), by('TIMEOUT'), by('NOTAG'));
  console.log('\n--- 汇总（' + Math.round((Date.now() - t0) / 1000) + 's）---');
  console.log('PASS ' + pass.length + ' · SKIP ' + skip.length + ' · 不良 ' + badAll.length + '（' + badAll.map((k) => results[k].s).join(',') + '）');

  if (MODE_BASELINE) {
    const exempt = {};
    badAll.forEach((k) => { exempt[k] = { s: results[k].s, why: results[k].why || '', recordedAt: new Date().toISOString().slice(0, 10) }; });
    fs.writeFileSync(BASELINE, JSON.stringify({ _说明: '既有失败豁免清单：门禁只卡【新增】失败。收紧需人工评审后 --update-baseline 重新生成，并在提交说明里写明为何可豁免。', exempt }, null, 2) + '\n');
    console.log('\n✅ baseline 已写入，豁免 ' + Object.keys(exempt).length + ' 项（需人工评审，别当绿）');
    return 0;
  }

  let exempt = {};
  if (fs.existsSync(BASELINE)) { try { exempt = JSON.parse(fs.readFileSync(BASELINE, 'utf8')).exempt || {}; } catch (e) { console.log('⚠ baseline 解析失败，按无豁免处理：' + e.message); } }
  else console.log('\n⚠ 无 selftest-baseline.json —— 先 --update-baseline 生成豁免清单，否则历史债会把门禁一次卡死');

  const fresh = badAll.filter((k) => !exempt[k]), waived = badAll.filter((k) => !!exempt[k]);
  if (waived.length) { console.log('\n⚠ ' + waived.length + ' 项为【已记录豁免】，本次不拦（不是通过）：'); waived.forEach((k) => console.log('   · ' + k + ' [' + results[k].s + '] ' + String(results[k].why || '').slice(0, 58))); }
  if (skip.length) console.log('\n⏭ ' + skip.length + ' 项因缺 data/db.json 被跳过 —— 本机带库跑可覆盖。');
  if (fresh.length) {
    console.log('\n❌❌ 门禁不通过：新增失败 ' + fresh.length + ' 项 ❌❌');
    fresh.forEach((k) => console.log('   ★ ' + k + ' [' + results[k].s + '] ' + String(results[k].why || '').slice(0, 78)));
    console.log('\n处置：修到绿；确属测试自身缺陷需豁免，则 --update-baseline 并在提交说明写清理由。');
    return 1;
  }
  console.log('\n✅ 门禁通过：无新增失败（PASS ' + pass.length + ' / 豁免 ' + waived.length + ' / 跳过 ' + skip.length + '）');
  return 0;
}

main().then((code) => process.exit(code)).catch((e) => { console.log('RUNNER 自身异常：' + (e && e.stack || e)); process.exit(2); });
