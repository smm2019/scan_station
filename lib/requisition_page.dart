part of 'main.dart';

// ===================== 领料单（物料员下单/签收 · 仓管接单/扫码发料） =====================
// 状态机（服务端强制）：pending待接单 → accepted备料中 → ready待签收 → done已完成
//                        pending → rejected已拒绝 / pending|accepted → cancelled已取消

/// 领料已发料标签本地缓存：每次拉取领料列表后刷新，库存计算据此剔除已发框（离线兜底）
class RequisitionCache {
  static const String _kIssued = "req_issued_barcodes";
  static const String _kIssuedPending =
      "req_issued_pending_barcodes"; // ㉖v107 已发未转（活跃单里 issued 但行未 transferred）
  static Future<void> saveIssued(List<Map> reqs) async {
    final set = <String>{};
    final pending = <String>{};
    const active = {'accepted', 'ready', 'done'}; // 取消/拒单整单退回库存
    for (final r in reqs) {
      if (!active.contains(r["status"])) continue;
      final finished = r["status"] == 'ready' ||
          r["status"] == 'done'; // ready/done 时所有行必已 transfer/skip
      for (final it in List<Map>.from(r["items"] ?? [])) {
        final cs = List.from(it["issued"] ?? [])
            .map((x) => x is Map ? (x["c"]?.toString() ?? "") : x.toString())
            .where((s) => s.isNotEmpty)
            .toList();
        if (!finished && it["transferred"] != true) {
          // 备料中且行未转：这些框"已发未转"——货已离架但尚无出库记录（卡单/在途），供档案页诚实标注
          pending.addAll(cs);
          continue;
        }
        set.addAll(cs); // 已转MES/整单完成：计入已出库剔除集
      }
    }
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kIssued, jsonEncode(set.toList()));
    await sp.setString(_kIssuedPending, jsonEncode(pending.toList()));
  }

  static Future<Set<String>> loadIssued() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_kIssued);
    if (s == null || s.isEmpty) return {};
    try {
      return (jsonDecode(s) as List).map((e) => e.toString()).toSet();
    } catch (_) {
      return {};
    }
  }

  static Future<Set<String>> loadIssuedPending() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_kIssuedPending);
    if (s == null || s.isEmpty) return {};
    try {
      return (jsonDecode(s) as List).map((e) => e.toString()).toSet();
    } catch (_) {
      return {};
    }
  }
}

class RequisitionPage extends StatefulWidget {
  const RequisitionPage({super.key});
  @override
  State<RequisitionPage> createState() => _RequisitionPageState();
}

/// 服务器时间（UTC ISO串）→ 本地 MM-DD HH:mm 显示（修复直接截取导致差8小时）
String reqTimeLocal(dynamic s) {
  final str = s?.toString() ?? "";
  if (str.isEmpty) return "";
  final dt = DateTime.tryParse(str);
  if (dt == null)
    return str.length >= 16 ? str.substring(5, 16).replaceFirst("T", " ") : str;
  final lo = DateTime.fromMillisecondsSinceEpoch(
      dt.toLocal().millisecondsSinceEpoch + kClockOffsetMs); // ㉒G11 按服务器时钟校正
  return "${lo.month.toString().padLeft(2, "0")}-${lo.day.toString().padLeft(2, "0")} ${lo.hour.toString().padLeft(2, "0")}:${lo.minute.toString().padLeft(2, "0")}";
}

/// v60 建单弹层历史行压缩："10-12 20:51 领5000件 LL2026101212510740" → "10-12 领5000件"
String _histShort(String h) {
  final m = RegExp(r'^(\d{2}-\d{2})\s+\d{2}:\d{2}\s+(领\S+件?)').firstMatch(h);
  if (m != null) return "${m.group(1)} ${m.group(2)}";
  final m2 = RegExp(r'^(\d{2}-\d{2})\s+(领\S+件?)').firstMatch(h); // 无时分的旧格式
  if (m2 != null) return "${m2.group(1)} ${m2.group(2)}";
  return h.length > 14 ? "${h.substring(0, 14)}…" : h;
}

class _RequisitionPageState extends State<RequisitionPage>
    with AutomaticKeepAliveClientMixin {
  List<Map> _reqs = [];
  bool _loading = true;
  String _err = "";
  Timer? _listTimer;

  @override
  bool get wantKeepAlive => true;

  String _search = ""; // ⑰领料记录搜索：零件号/物料名/单号/人/日期
  String _fltSt =
      ""; // ㉖v98 状态筛选：''=全部 / todo=在办(待接单+备料中+待签收) / 具体状态码 / mine=我下的单 / rush=🔥急料
  @override
  void initState() {
    super.initState();
    _load();
    _listTimer = Timer.periodic(
        const Duration(seconds: 30), (_) => _loadSilent()); // ⑪自动刷新
    kReqJump.addListener(_onJump); // ㉖通知点击直达详情
    kReqAgain.addListener(_onAgain); // ㉖v76 领料账本一键续领
    kReqFilter.addListener(_onReqFilter); // ㉖v289 数据驾驶舱下钻：带状态筛选跳本页
    // ㉖v289 懒加载双保险：本页首次被构建时（驾驶舱可能先写了 kReqFilter 才切到本 tab），
    // 监听尚未注册会漏掉那条——initState 直接消费一次待处理筛选。
    if (kReqFilter.value.isNotEmpty) {
      final st = kReqFilter.value.split("@").first;
      kReqFilter.value = "";
      _fltSt = st;
    }
  }

  /// ㉖v289 驾驶舱点击 KPI 下钻：外部写 kReqFilter(筛选码@时间戳) → 设置 _fltSt 状态筛选。
  /// 筛选是纯前端（基于内存 _reqs 的 _shown getter），setState 即刷新 chip 高亮与列表，无需重新拉取。
  void _onReqFilter() {
    final v = kReqFilter.value;
    if (v.isEmpty || !mounted) return;
    kReqFilter.value = "";
    final st = v.split("@").first;
    setState(() {
      _fltSt = st;
      _search = ""; // 清搜索词，避免与状态筛选叠加造成"跳过来是空的"困惑
    });
  }

  bool _jumping = false;
  void _onJump() {
    final v = kReqJump.value;
    if (v.isEmpty || _jumping) return;
    kReqJump.value = "";
    final id = v.split("@").first;
    _jumping = true;
    _load().then((_) {
      _jumping = false;
      if (!mounted) return;
      Map? hit;
      for (final r in _reqs) {
        if (r["id"]?.toString() == id) {
          hit = r;
          break;
        }
      }
      if (hit != null)
        _detail(hit);
      else
        _toast("该单不在当前列表（可能已归档或无权限）");
    });
  }

  // ㉖v76 领料账本"一键续领"：零件号|件数 → 开建单弹层预填（弹层自动按均值换算框数）
  void _onAgain() {
    final v = kReqAgain.value;
    if (v.isEmpty) return;
    kReqAgain.value = "";
    final seg = v.split("|");
    if (seg.length < 2) return;
    if (!Auth.can("requisition")) {
      _toast("当前角色无领料下单权限");
      return;
    }
    _create(prefill: {seg[0]: seg[1]});
  }

  @override
  void dispose() {
    _listTimer?.cancel();
    kReqJump.removeListener(_onJump);
    kReqAgain.removeListener(_onAgain);
    kReqFilter.removeListener(_onReqFilter); // ㉖v289 驾驶舱下钻筛选监听释放
    super.dispose();
  }

  /// 静默刷新：不转圈、失败不报错，只更新列表数据
  Future<void> _loadSilent() async {
    if (!mounted) return;
    final r = await AuthApi.reqList();
    if (!mounted || r["ok"] != true) return;
    final list = List<Map>.from(r["reqs"] ?? []);
    RequisitionCache.saveIssued(list);
    setState(() => _reqs = list);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = "";
    });
    // 物料员本机没有采集/登记数据：先与电脑账本增量合并，建单选件才有库存与货位
    // ㉖ 页面级5分钟节流取消，统一走 ledgerPullMerge 内 20 秒全局节流（多页共享，不会重复打服务器）
    if (Auth.user?.role == 'material') await ledgerPullMerge();
    final r = await AuthApi.reqList();
    if (!mounted) return;
    if (r["ok"] == true) {
      final list = List<Map>.from(r["reqs"] ?? []);
      RequisitionCache.saveIssued(list); // 刷新已发料标签缓存（库存联动）
      setState(() {
        _reqs = list;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _err = (r["msg"] ?? "加载失败").toString();
      });
    }
  }

  // ㉖v98 状态筛选定义：''=全部；todo=在办(页签已删，留作外部下钻兼容)；arch=归档(四终态合并)；其余=具体状态；mine=我下的单；rush=急料
  // ㉖v296 ready 对外叫法改回「待签收」（v129 曾统一为"已备齐"）：领料员视角行动指令优先——卡片徽章(服务器 REQ_STATUS_TEXT)/页签/推送三处同步，流程条步骤名"备齐"不变
  bool _stMatch(Map r) {
    final st = r["status"]?.toString() ?? "";
    switch (_fltSt) {
      case "":
        return true;
      case "mine":
        return r["by"] == Auth.user?.id;
      case "rush":
        return r["rush"] == true;
      case "todo":
        // ㉖v296 页签已删（=三段并集，点了等于没点），保留供驾驶舱等外部下钻兼容
        return ["pending", "accepted", "ready"].contains(st);
      case "arch": // ㉖v296 归档合并筛选：查旧账专用
        return ["done", "rejected", "cancelled", "closed"].contains(st);
      default:
        return st == _fltSt;
    }
  }

  List<Map> get _shown {
    final k = _search.trim().toLowerCase();
    Iterable<Map> it = _reqs;
    if (_fltSt.isNotEmpty) it = it.where(_stMatch); // ㉖v98 状态筛选与搜索叠加
    if (k.isEmpty) return it.toList();
    return it.where((r) {
      for (final e in List<Map>.from(r["items"] ?? [])) {
        if ((e["partNo"]?.toString().toLowerCase().contains(k) ?? false) ||
            (e["itemName"]?.toString().toLowerCase().contains(k) ?? false))
          return true;
      }
      if ((r["no"]?.toString().toLowerCase().contains(k) ?? false) ||
          (r["byName"]?.toString().toLowerCase().contains(k) ?? false) ||
          (r["remark"]?.toString().toLowerCase().contains(k) ?? false))
        return true;
      return (r["createdAt"]?.toString().toLowerCase() ?? "")
          .contains(k); // 支持 10-09 / 2026-10 等日期片段
    }).toList();
  }

  void _toast(String m, {bool err = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m), backgroundColor: err ? Colors.red : Colors.green));
  }

  /// ㉖v52 备料排队看板：排位一目了然——我正排第几、仓管在给谁备料、前面都有谁
  Future<void> _showQueueBoard() async {
    // 本人最早的未完单作为排位锚点（物料员视角）；仓管/管理员传空看全景
    final mine = _reqs
        .where((r) =>
            r["by"] == Auth.user?.id &&
            (r["status"] == "pending" || r["status"] == "accepted"))
        .toList();
    mine.sort((a, b) => (a["createdAt"] ?? "")
        .toString()
        .compareTo((b["createdAt"] ?? "").toString()));
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => _QueueBoardSheet(
            myId: mine.isEmpty ? "" : mine.first["id"].toString()));
  }

  Color _statusColor(String s) => switch (s) {
        'pending' => Colors.orange,
        'accepted' => Colors.blue,
        'ready' => Colors.teal,
        'done' => Colors.green,
        'rejected' || 'cancelled' => Colors.grey,
        _ => Colors.grey,
      };

  Future<void> _create({Map<String, String>? prefill}) async {
    // ㉖v108 领料时段预检（全角色）：时段外弹「系统维护中」，防填完整单才被拒返工；查询失败不拦（POST 兜底闸门仍在）
    try {
      final gj = await AuthApi.reqGate();
      final h = gj["hours"];
      if (h is Map && h["allow"] == false) {
        if (!mounted) return;
        showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
                    icon: const Icon(Icons.construction,
                        color: Colors.deepOrange, size: 32),
                    title: const Text("系统维护中"),
                    content: Text(h["msg"]?.toString() ?? "当前不在领料时段，请稍后再下单",
                        style: const TextStyle(fontSize: 13)),
                    actions: [
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text("知道了"))
                    ]));
        return;
      }
    } catch (_) {}
    // ㉖v98c 待签收预检：调服务器统一判定端点（reqGateOf），口径与 POST 兜底闸门永不漂移
    // 规则：只拦物料员；急料单豁免；模式1有待签收宽限期（默认30分钟）；参数在网页控制台「运营参数→领料闸门」可调
    // 链式引导：多张拦下→逐张签收，每轮重查，全部清零才放行建单
    if (Auth.user?.role == 'material') {
      while (mounted) {
        List<Map> block = [];
        Map fz = const {}, th = const {};
        var thrOverMin = 120; // ㉖v289修CI门禁：j是try块内局部变量，块外引用=undefined_identifier（#510/#511唯一error）；阈值随响应在此取出
        try {
          final j = await AuthApi.reqGate();
          if (j["ok"] != true) break; // 查询失败不拦（POST 兜底闸门仍在），网络抖动不误伤下单
          block = List<Map>.from(j["block"] ?? []);
          fz = (j["freeze"] as Map?) ?? const {}; // ㉖v264
          th = (j["throttle"] as Map?) ?? const {};
          thrOverMin = (j["freezeOverMin"] as num?)?.toInt() ?? 120;
        } catch (_) {
          break;
        }
        if (!mounted) return;
        // ㉖v264 逾期签收冻结：硬拦无直通（到期自动解除），弹提示引导先签收在手的单
        if (fz["frozen"] == true) {
          final uAt = (fz["until"] as num?)?.toInt() ?? 0;
          final uD = uAt > 0 ? DateTime.fromMillisecondsSinceEpoch(uAt) : null;
          // ㉖v288 逐单明细（用户拍板：哪张单、备齐/签收几点、超多久要写清让领料员看见）：
          // gate 下发 fz.over=[{no,mins,late,readyAt,cfAt}]；旧服务器无 over 字段→回退旧单句文案
          final ov = (fz["over"] as List?)?.whereType<Map>().toList() ?? const [];
          final thr = thrOverMin; // ㉖v289修CI门禁：原写 (j["freezeOverMin"])，j 是上方 try 块内局部变量、此处不可见（undefined_identifier）；改用块内已取出的 thrOverMin
          String fm(dynamic t) {
            final v = (t as num?)?.toInt() ?? 0;
            if (v <= 0) return "?";
            final d = DateTime.fromMillisecondsSinceEpoch(v);
            return "${d.month.toString().padLeft(2, "0")}-${d.day.toString().padLeft(2, "0")} ${d.hour.toString().padLeft(2, "0")}:${d.minute.toString().padLeft(2, "0")}";
          }
          await showDialog(
              context: context,
              builder: (dc) => AlertDialog(
                      icon: const Icon(Icons.block,
                          color: Colors.deepOrange, size: 32),
                      title: const Text("🧊 下单冻结中"),
                      content: SingleChildScrollView(
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(
                                ov.isEmpty
                                    ? "您有领料单备齐后超时限未签收或签收超期，${uD == null ? "" : "至 ${uD.month}月${uD.day}日 ${uD.hour.toString().padLeft(2, "0")}:${uD.minute.toString().padLeft(2, "0")} "}前暂停下单（到期自动解除）。\n\n请先到领料列表完成签收。"
                                    : "您有 ${ov.length} 张单逾期，${uD == null ? "" : "至 ${uD.month}月${uD.day}日 ${uD.hour.toString().padLeft(2, "0")}:${uD.minute.toString().padLeft(2, "0")} 前暂停下单"}（到期自动解除）：",
                                style: const TextStyle(fontSize: 13)),
                            for (final o in ov.take(5))
                              Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                      o["late"] == true
                                          ? "· ${o["no"]}：备齐 ${fm(o["readyAt"])} → 签收 ${fm(o["cfAt"])}，历时 ${o["mins"]} 分（超 ${((o["mins"] as num?)?.toInt() ?? 0) - thr} 分）"
                                          : "· ${o["no"]}：备齐 ${fm(o["readyAt"])} 起 ${o["mins"]} 分仍未签收（超 ${((o["mins"] as num?)?.toInt() ?? 0) - thr} 分）",
                                      style: const TextStyle(
                                          fontSize: 12,
                                          height: 1.45,
                                          fontFamily: "monospace",
                                          color: Color(0xFF455A64)))),
                            if (ov.length > 5)
                              Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text("…等共 ${ov.length} 张",
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Color(0xFF90A4AE)))),
                            const SizedBox(height: 8),
                            const Text("请先到领料列表完成在手的单签收；超时未到会自动解除冻结。",
                                style: TextStyle(
                                    fontSize: 12, color: Color(0xFF6B7A8D))),
                          ])),
                      actions: [
                        FilledButton(
                            onPressed: () => Navigator.pop(dc),
                            child: const Text("知道了"))
                      ]));
          return;
        }
        // ㉖v264 连开限流：软提示（继续=填单，POST 层还会 confirmThrottle 二次确认；急料在服务器豁免）
        if (th["hit"] == true) {
          final _ra = (th["releaseAt"] as num?)?.toInt() ?? 0;
          final _raw =
              ((_ra - DateTime.now().millisecondsSinceEpoch) ~/ 60000) + 1;
          final rm = _raw > 1 ? _raw : 1;
          if (!mounted) return;
          final go2 = await showDialog<bool>(
              context: context,
              builder: (dc) => AlertDialog(
                      title: const Text("⚠ 连开提醒"),
                      content: Text(
                          "限流窗口内您已有 ${(th["n"] as num?)?.toInt() ?? 0} 张领料单，约 $rm 分钟后解除。\n\n确属批量补料可继续填单（提交时仍需再确认一次），否则先处理已有的单。",
                          style: const TextStyle(fontSize: 13)),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dc, false),
                            child: const Text("先处理已有的单")),
                        FilledButton(
                            onPressed: () => Navigator.pop(dc, true),
                            child: const Text("确属批量，继续填单")),
                      ]));
          if (go2 != true) return;
        }
        if (block.isEmpty) break; // 无拦下单（含急料豁免/宽限期内）→ 放行建单
        final names = block
            .map((r) => "${r["no"]}（${(r["n"] as num?)?.toInt() ?? 0}行）")
            .join("\n");
        final go = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
                    icon: const Icon(Icons.hourglass_bottom,
                        color: Colors.teal, size: 32),
                    title: const Text("先签收，再下单"),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text("您有 ${block.length} 张领料单货到待签收未处理，签收后才能下新单：",
                          style: const TextStyle(fontSize: 13)),
                      const SizedBox(height: 6),
                      Container(
                          constraints: const BoxConstraints(maxHeight: 160),
                          child: SingleChildScrollView(
                              child: Text(names,
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontFamily: "monospace",
                                      color: Colors.blueGrey)))),
                      const SizedBox(height: 6),
                      Text(
                          block.length > 1
                              ? "（将逐张引导签收，全部清零后可下单）"
                              : "（急料单豁免有时限；宽限期内可正常下单）",
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey)),
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text("稍后再说")),
                      FilledButton.icon(
                          onPressed: () => Navigator.pop(ctx, true),
                          icon:
                              const Icon(Icons.check_circle_outline, size: 18),
                          label: Text(
                              "签收这${block.length > 1 ? " ${block.length}" : ""}张（从第1张开始）")),
                    ]));
        if (go != true) return; // 放弃下单
        if (!mounted) return;
        final ch = await _detail(block.first); // 打开第一张详情=签收弹层
        if (ch != true) return; // 没签收就关掉→退出引导不反复骚扰（POST 闸门仍兜底）
        // 签完返回→重查闸门，还有下一张拦下单则继续引导，清零放行建单
      }
    }
    if (!mounted) return;
    // 从库存选零件号下单：多行 items；prefill=再来一单（原单零件号+数量带入，可改）
    // ㉖v299 建单点击先强制对齐服务器账本（实锤：别台 13 分钟前登记的零件本机本地账没有，
    // computeStock 只算本机数据→弹层搜不到；回库存页进页强拉后才能搜到。建单前对齐=与库存页同口径，
    // ledgerPullMerge 单飞+在飞去重内部自带，不会连环打服务器）
    await ledgerPullMerge(force: true);
    if (!mounted) return;
    final agg = await computeStock();
    if (!mounted) return;
    final parts = agg.parts.values.where((p) => p.inStockQty > 0).toList()
      ..sort((a, b) => a.partNo.compareTo(b.partNo));
    if (parts.isEmpty) {
      _toast("当前库存为空，无法下单");
      return;
    }
    if (prefill != null && prefill.isNotEmpty) {
      final miss = prefill.keys
          .where((pn) => !parts.any((p) => p.partNo == pn))
          .toList();
      if (miss.isNotEmpty)
        _toast("原单零件 ${miss.join("、")} 当前无在库，未预填", err: false);
    }
    // ⑰该零件最近领用记录（从可见领料单聚合，最新在前）
    final hist = <String, List<String>>{};
    for (final r in _reqs) {
      final t = reqTimeLocal(r["createdAt"]);
      for (final e in List<Map>.from(r["items"] ?? [])) {
        final pn = e["partNo"]?.toString() ?? "";
        if (pn.isEmpty) continue;
        (hist[pn] ??= <String>[]).add("$t 领${e["qty"]}件 ${r["no"]}");
      }
    }
    hist.forEach((k, v) => hist[k] = v.take(3).toList());
    // ㉖v137 重复在途提示：本人未完结单 零件号→"单号（申请N件）"摘要（同人同零件在途=可能重复下单，提示不拦截）
    final openByPn = <String, String>{};
    {
      final myUid = Auth.user?.id ?? "";
      for (final r in _reqs) {
        if (r["by"]?.toString() != myUid) continue;
        final st = r["status"]?.toString() ?? "";
        if (st != "pending" && st != "accepted" && st != "ready") continue;
        final no = r["no"]?.toString() ?? "";
        for (final e in List<Map>.from(r["items"] ?? [])) {
          final pn = e["partNo"]?.toString() ?? "";
          if (pn.isEmpty) continue;
          final need = (e["qty"] as num?)?.toInt() ?? 0;
          final old = openByPn[pn];
          openByPn[pn] = old == null ? "$no（申请${need}件）" : "$old、$no";
        }
      }
    }
    final res = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => _ReqCreateSheet(
            parts: parts, hist: hist, prefill: prefill, openByPn: openByPn));
    if (res == null || !mounted) return;
    var r = await AuthApi.reqCreate(
        res["items"] as List<Map>, res["remark"]?.toString() ?? "",
        assigneeId: res["assigneeId"]?.toString() ?? "",
        rush: res["rush"] == true,
        needDate: res["needDate"]?.toString() ?? "");
    if (!mounted) return;
    // ㉖v264 逾期签收冻结：硬拦无直通（到期自动解除），提示引导先签收在手的单
    if (r["_status"] == 409 && r["code"] == "freeze") {
      _toast(r["msg"]?.toString() ?? "下单冻结中，请先完成签收");
      return;
    }
    // ㉖v264 连开限流软拦：确认后带 confirmThrottle 直通（合法批量补料不误伤）
    if (r["_status"] == 409 && r["code"] == "throttle") {
      if (!mounted) return;
      final goT = await showDialog<bool>(
          context: context,
          builder: (dc) => AlertDialog(
                  title: const Text("⚠ 连开限流"),
                  content: Text(
                      "${r["msg"] ?? "窗口内连开多张领料单"}\n\n确属批量补料请点「继续提交」；疑似误操作点「取消」。",
                      style: const TextStyle(fontSize: 13)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dc, false),
                        child: const Text("取消")),
                    FilledButton(
                        onPressed: () => Navigator.pop(dc, true),
                        child: const Text("确属批量，继续提交")),
                  ]));
      if (goT != true) return;
      if (!mounted) return;
      r = await AuthApi.reqCreate(
          res["items"] as List<Map>, res["remark"]?.toString() ?? "",
          assigneeId: res["assigneeId"]?.toString() ?? "",
          rush: res["rush"] == true,
          needDate: res["needDate"]?.toString() ?? "",
          confirmThrottle: true);
      if (!mounted) return;
    }
    // ㉖v313 同零件号多行软拦（服务器权威）：一张单同零件号≥2行时行级操作必歧义（PDA 选中模型
    //   按零件号，点哪张卡都同时选中两行；一行到终态另一行即死锁，12-04 实锤）。首次 409 给看，
    //   确属分批领用（不同数量/批次）确认后带 confirmDupPart 直通；多数情况是重复添加应删行合并。
    if (r["_status"] == 409 && r["code"] == "dup_part_row") {
      if (!mounted) return;
      final goP = await showDialog<bool>(
          context: context,
          builder: (dc) => AlertDialog(
                  title: const Text("⚠ 同零件号出现多行"),
                  content: Text(
                      "${r["msg"] ?? "同一零件号在单内有多行"}\n\n疑似重复添加请点「取消」回去删行合并；确需分批领用点「仍然提交」。",
                      style: const TextStyle(fontSize: 13)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dc, false),
                        child: const Text("取消（回去删行合并）")),
                    FilledButton(
                        onPressed: () => Navigator.pop(dc, true),
                        child: const Text("确需分批，仍然提交")),
                  ]));
      if (goP != true) return;
      if (!mounted) return;
      r = await AuthApi.reqCreate(
          res["items"] as List<Map>, res["remark"]?.toString() ?? "",
          assigneeId: res["assigneeId"]?.toString() ?? "",
          rush: res["rush"] == true,
          needDate: res["needDate"]?.toString() ?? "",
          confirmDupPart: true);
      if (!mounted) return;
    }
    // ㉖v235 重复下单软拦：服务器判 10 分钟内同人同零件同数量 → 弹明细确认，确属补料再带 confirmDup 重提
    if (r["_status"] == 409 && r["code"] == "dup_req" && r["dups"] is List) {
      final dups = List<Map>.from(r["dups"] as List);
      final go = await showDialog<bool>(
          context: context,
          builder: (dc) => AlertDialog(
                  title: const Text("⚠ 刚提交过相同需求的单"),
                  content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: dups
                          .map((d) => Text(
                              "${d["no"]}（${d["status"] == "accepted" ? "备料中" : d["status"] == "ready" ? "待签收" : "待接单"} · ${(d["items"] as List?)?.join("、") ?? ""})",
                              style: const TextStyle(fontSize: 13)))
                          .toList()),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dc, false),
                        child: const Text("取消（可能重复提交）")),
                    FilledButton(
                        onPressed: () => Navigator.pop(dc, true),
                        child: const Text("确属补料，继续提交")),
                  ]));
      if (go != true) return;
      if (!mounted) return;
      r = await AuthApi.reqCreate(
          res["items"] as List<Map>, res["remark"]?.toString() ?? "",
          assigneeId: res["assigneeId"]?.toString() ?? "",
          rush: res["rush"] == true,
          needDate: res["needDate"]?.toString() ?? "",
          confirmDup: true);
      if (!mounted) return;
    }
    if (r["ok"] == true) {
      if (r["dupWarn"] is List && (r["dupWarn"] as List).isNotEmpty) {
        _toast("⚠ 与近期单据同需求，已按急料放行");
      }
      // ㉖v52 排队看板回执：我排几号 / 正在给谁备料 / 前面还有谁在等 / 仓库在跑多少 AGV 任务
      final q = r["queue"];
      String qTxt = "";
      if (q is Map) {
        final rank = (q["rank"] as num?)?.toInt() ?? 0;
        final total = (q["total"] as num?)?.toInt() ?? 0;
        final serving = List<Map>.from(q["servingNow"] ?? [])
            .map((x) =>
                "${x["byName"]}的单（${x["acceptedBy"]}备料中${(x["acceptedMin"] as num?) != null ? "·已${x["acceptedMin"]}分钟" : ""}）")
            .take(2)
            .join("、");
        final ahead = List<Map>.from(q["ahead"] ?? []);
        final aheadWho = ahead
            .map((x) =>
                "${x["byName"]}${x["status"] == "pending" ? "（待接单）" : "（备料中）"}")
            .take(3)
            .join("、");
        final eta = (q["etaMin"] as num?)?.toInt();
        final agv = (q["agvActive"] as num?)?.toInt() ?? 0;
        if (rank <= 1 && ahead.isEmpty) {
          qTxt = "，你排第 $rank 位${total > 1 ? "（共 $total 单）" : ""}，仓管马上就能接你的单";
        } else {
          qTxt = "，你排第 $rank 位（共 $total 单）"
              "${ahead.isNotEmpty ? "，前面：$aheadWho${ahead.length > 3 ? "…等${ahead.length}单" : ""}" : ""}"
              "${serving.isNotEmpty ? "，正在给 $serving" : ""}"
              "${eta != null && eta > 0 ? "，预计 ${eta > 90 ? "${(eta / 60).ceil()} 小时" : "$eta 分钟"}后轮到你" : ""}"
              "${agv > 0 ? "｜仓库在跑 $agv 个AGV任务" : ""}";
        }
      } else {
        final ahead = (r["queueAhead"] as num?)?.toInt();
        qTxt = ahead == null
            ? ""
            : ahead == 0
                ? "，当前无单排队，仓管接单最快"
                : "，前面还有 $ahead 张单在排队";
      }
      final aName = res["assigneeName"]?.toString() ?? "";
      // ㉜v324 自动分配回执：让下单人当场知道货已指向哪个转入位
      final _tlNew = r["req"]["toLoc"];
      final _autoTxt = (_tlNew is Map &&
              (_tlNew["LOC_CODE"]?.toString().isNotEmpty ?? false))
          ? "\n📍 转入货位已自动分配：${_tlNew["LOC_CODE"]}"
          : "";
      _toast(
          "领料单已提交：${r["req"]["no"]}"
          "${aName.isNotEmpty ? "，已指定 $aName 备料（30分钟未接自动放开）" : ""}$qTxt$_autoTxt\n（点顶部「排队」按钮随时看进度）",
          err: false);
      _load();
    } else
      _toast((r["msg"] ?? "提交失败").toString());
  }

  Future<bool?> _detail(Map rq) async {
    // ㉖v98 列表 lite 化后卡片无 suggest：打开详情时拉一次单张全量（失败静默用行数据兜底）
    try {
      final r = await AuthApi.reqOne(rq["id"].toString());
      if (r["ok"] == true && r["req"] is Map) rq = Map.from(r["req"] as Map);
    } catch (_) {}
    final changed = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => _ReqDetailSheet(
            rq: rq, toast: _toast, statusColor: _statusColor, onAgain: _again));
    if (changed == true) _load();
    return changed; // ㉖v98c 返回是否发生签收等变更（链式引导判断用）
  }

  /// ㉖ 再来一单：把原单零件号+数量带入新建弹层（可改），下单人为当前账号
  void _again(Map rq) {
    final pf = <String, String>{};
    for (final e in List<Map>.from(rq["items"] ?? [])) {
      final pn = e["partNo"]?.toString() ?? "";
      if (pn.isEmpty) continue;
      pf[pn] = (e["qty"] ?? "").toString();
    }
    if (pf.isEmpty) {
      _toast("原单无有效零件行");
      return;
    }
    _create(prefill: pf);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // 入口门禁：物料员看领料开关；仓管/管理员可进（接单发料由服务端按角色强制）
    final role = Auth.user?.role ?? "";
    if (!Auth.can("requisition") &&
        !Auth.can("receive_confirm") &&
        role != "warehouse" &&
        role != "admin") {
      return const Center(
          child:
              Text("当前角色未开通领料功能，请联系管理员", style: TextStyle(color: Colors.grey)));
    }
    final canOrder = Auth.can("requisition");
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7FA),
      appBar: AppBar(
        title: const Text("领料单"),
        toolbarHeight: 44,
        actions: [
          IconButton(
              icon: const Icon(Icons.query_stats_outlined),
              tooltip: "领料账本（消耗聚合/撑几天/呆滞榜/报告分享）",
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const ReqLedgerPage()))),
          IconButton(
              icon: const Icon(Icons.groups_outlined),
              tooltip: "备料排队看板",
              onPressed: _showQueueBoard),
          IconButton(
              icon: const Icon(Icons.share_outlined, color: Color(0xFF07C160)),
              tooltip: "缺料反馈分享（微信）",
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const ShortageReportPage()))),
          // ㉖v179 我的预约来料：物料员无库存权限（库存页"我的预约"页签进不去），在此给独立入口
          if (Auth.can("requisition"))
            IconButton(
                icon: const Icon(Icons.local_shipping_outlined),
                tooltip: "我的预约来料（到料通知/够数自动开领料单）",
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const WatchListPage()))),
          IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _load), // ㉖ 顶栏铃铛按用户要求移除（消息入口保留在底部"消息"页签）
        ],
      ),
      floatingActionButton: canOrder
          ? FloatingActionButton.extended(
              onPressed: () => _create(),
              backgroundColor: const Color(0xFF515BD4),
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text("新建领料单"),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Text(_err, style: const TextStyle(color: Colors.red)))
              : _reqs.isEmpty
                  ? const Center(
                      child:
                          Text("暂无领料单", style: TextStyle(color: Colors.grey)))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: Column(children: [
                        Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                            child: TextField(
                              onChanged: (v) => setState(() => _search = v),
                              decoration: InputDecoration(
                                  hintText: "搜零件号/物料名/单号/日期（如 10-09）",
                                  isDense: true,
                                  prefixIcon:
                                      const Icon(Icons.search, size: 20),
                                  suffixIcon: _search.isEmpty
                                      ? null
                                      : IconButton(
                                          icon:
                                              const Icon(Icons.clear, size: 18),
                                          onPressed: () =>
                                              setState(() => _search = "")),
                                  border: const OutlineInputBorder()),
                            )),
                        // ㉖v98 状态筛选 chips（单子太多不好找：各状态带计数，与搜索叠加）
                        // ㉖v129 人性化重排：流程三段恒定前置——0 也显示，让人一眼扫到"卡在哪个环节"；
                        //   计数按紧急度着色（待接单>0 橙=有活没人接，待签收>0 青=货到了等你处理）
                        // ㉖v296 现场反馈落地：①"已备齐"改"📦待签收"（行动指令优先，PDA/服务器徽章同源）
                        //   ②"在办"=三段并集属重复页签→删（todo码保留供外部下钻）③物料员服务器只下发
                        //   本人单，"我下的"筛选零效果→仅非物料员渲染 ④done/rejected/cancelled/closed
                        //   合并🗂归档一枚置末（查旧账专用，干活时不占位）
                        Builder(builder: (bc2) {
                          int cnt(String key) {
                            final old = _fltSt;
                            _fltSt = key;
                            final n = _reqs.where(_stMatch).length;
                            _fltSt = old;
                            return n;
                          }

                          // chip 计数颜色：流程段按语义色，>0 才上色；其余淡灰
                          Color cntColor(String key, int n) {
                            if (n <= 0) return Colors.blueGrey.shade300;
                            switch (key) {
                              case "pending":
                                return Colors.deepOrange; // 还没人接单=最该被看到
                              case "accepted":
                                return Colors.blue; // 仓管正在备
                              case "ready":
                                return Colors.teal; // 货到了=催签收
                              case "rush":
                                return Colors.redAccent;
                              default:
                                return Colors.blueGrey;
                            }
                          }

                          final flow = <List<String>>[
                            ["pending", "📥待接单"],
                            ["accepted", "🔧备料中"],
                            ["ready", "📦待签收"],
                          ];
                          // ㉖v296 物料员服务器只下发本人单，"我下的"筛选零效果→不渲染该签
                          final isMt = Auth.user?.role == "material";
                          final chips = <List<String>>[
                            ["", "全部"],
                            ...flow,
                            if (cnt("rush") > 0) ["rush", "🔥急料"],
                            if (!isMt) ["mine", "我下的"],
                            if (cnt("arch") > 0) ["arch", "🗂归档"], // 查旧账专用，四终态合并
                          ];
                          return SizedBox(
                              height: 38,
                              child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10),
                                  children: chips.map((c) {
                                    final on = _fltSt == c[0];
                                    final n = cnt(c[0]);
                                    return Padding(
                                        padding: const EdgeInsets.only(
                                            right: 6, top: 5),
                                        child: ChoiceChip(
                                            label: RichText(
                                                text: TextSpan(children: [
                                              TextSpan(
                                                  text: c[1],
                                                  style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: on
                                                          ? Colors.white
                                                          : Colors.blueGrey)),
                                              TextSpan(
                                                  text: " $n",
                                                  style: TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: on
                                                          ? Colors.white
                                                          : cntColor(c[0], n))),
                                            ])),
                                            selected: on,
                                            showCheckmark: false,
                                            selectedColor:
                                                const Color(0xFF515BD4),
                                            labelPadding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 6),
                                            onSelected: (_) => setState(() =>
                                                _fltSt = on ? "" : c[0])));
                                  }).toList()));
                        }),
                        Expanded(
                            child: _shown.isEmpty
                                ? Center(
                                    child: Text("没有匹配「$_search」的领料记录，清空搜索可看全部",
                                        style: const TextStyle(
                                            color: Colors.grey)))
                                : ListView.builder(
                                    padding: const EdgeInsets.fromLTRB(
                                        10, 8, 10, 90),
                                    itemCount: _shown.length,
                                    itemBuilder: (ctx, i) {
                                      final r = _shown[i];
                                      final items =
                                          List<Map>.from(r["items"] ?? []);
                                      final st = r["status"].toString();
                                      final itemsText = items
                                          .map((e) =>
                                              "${e["partNo"]}×${e["qty"]}")
                                          .join("、");
                                      final aName =
                                          r["assigneeName"]?.toString() ?? "";
                                      final aOpen = (r["assignOpenAt"] ?? "")
                                          .toString()
                                          .isNotEmpty;
                                      final assignTxt = aName.isEmpty
                                          ? ""
                                          : (st == 'pending' && aOpen
                                              ? "\n📌 已指定 $aName"
                                              : (st == 'pending'
                                                  ? "\n（原指定 $aName 超时放开）"
                                                  : ""));
                                      // ㉖v129 在办三态显示"卡在这一步多久"：超阈值橙色警示（没人接/备太久/没人签收一眼可见）
                                      final waitH = reqWaitHint(r);
                                      // ㉖v296 步内进度行：进度条只到"步"，步内还剩多少全靠这行
                                      final progTxt = reqIssueProgress(r);
                                      return Card(
                                        margin: const EdgeInsets.symmetric(
                                            vertical: 5),
                                        child: Column(children: [
                                          ListTile(
                                            leading: CircleAvatar(
                                                backgroundColor:
                                                    _statusColor(st)
                                                        .withOpacity(0.14),
                                                child: Icon(_stIcon(st),
                                                    color: _statusColor(st),
                                                    size: 22)),
                                            title: Text(
                                                "${r["rush"] == true ? "🔥 " : ""}${r["no"]}  ${r["byName"]}",
                                                style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w600,
                                                    color: r["rush"] == true
                                                        ? Colors.red.shade700
                                                        : null)),
                                            subtitle: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                      "$itemsText\n${reqTimeLocal(r["createdAt"])}${(r["remark"]?.toString().isNotEmpty ?? false) ? " · ${r["remark"]}" : ""}$assignTxt",
                                                      style: const TextStyle(
                                                          fontSize: 12)),
                                                  if (waitH != null)
                                                    Text(waitH[0] as String,
                                                        style: TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                (waitH[2]
                                                                        as bool)
                                                                    ? FontWeight
                                                                        .w700
                                                                    : FontWeight
                                                                        .w500,
                                                            color: waitH[1]
                                                                as Color)),
                                                  // ㉖v296 步内进度：备料中"🔧 已扫 2框/560件 · 共3框1160件"，
                                                  // 待签收"📦 共 3框 1160件 待签收"——件数缺记录时只报框数，不硬凑
                                                  if (progTxt != null)
                                                    Text(progTxt,
                                                        style: const TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight
                                                                    .w500,
                                                            color:
                                                                Color(
                                                                0xFF37474F))),
                                                ]),
                                            isThreeLine:
                                                false, // ㉖v199c 行数可变交自适应高度（v129 防裁行教训同款）
                                            trailing: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3),
                                                decoration: BoxDecoration(
                                                    color: _statusColor(st)
                                                        .withOpacity(0.12),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            6)),
                                                child: Text(
                                                    r["statusText"]
                                                            ?.toString() ??
                                                        st,
                                                    style: TextStyle(
                                                        fontSize: 11,
                                                        color:
                                                            _statusColor(st)))),
                                            onTap: () => _detail(r),
                                          ),
                                          // ㉖v199c 流程条移出 ListTile 到卡片底沿全宽（参考出库卡进度线样式）：
                                          // 原放 subtitle 内被左侧头像+右侧状态徽标夹在中间只剩半宽，用户实嫌"太短"
                                          Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                      16, 2, 16, 12),
                                              child: reqStepsBar(r)),
                                        ]),
                                      );
                                    },
                                  ))
                      ])),
    );
  }
}

IconData _stIcon(String s) => switch (s) {
      'pending' => Icons.hourglass_top,
      'accepted' => Icons.local_shipping_outlined,
      'ready' => Icons.inventory,
      'done' => Icons.check_circle_outline,
      _ => Icons.cancel_outlined,
    };

// ㉖v129 时长中文格式化（列表卡片用；详情弹层的 _dur 在 Sheet 类内不可复用）
String reqDurCn(int min) {
  if (min < 1) return "刚刚";
  if (min < 60) return "$min 分钟";
  final h = min ~/ 60, mm = min % 60;
  if (h < 24) return mm == 0 ? "$h 小时" : "$h 小时 $mm 分";
  return "${h ~/ 24} 天${h % 24} 小时";
}

/// ㉖v199c 领料单卡片级流程条（对齐检验工单同款）：下单→接单→备齐→签收 四段，
/// 当前步高亮（蓝=进行中、绿=完成、红=中止），一眼看到每张单走到哪一步。
/// rejected/cancelled 不走四段，渲染红色"已中止"单段防误导。
Widget reqStepsBar(Map r) {
  final st = r["status"]?.toString() ?? "";
  final dead = st == "rejected" || st == "cancelled";
  if (dead) {
    return Row(children: [
      Expanded(
          child: Container(
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.red.shade300,
                  borderRadius: BorderRadius.circular(2)))),
      const SizedBox(width: 6),
      Text(st == "rejected" ? "已拒绝" : "已取消",
          style: TextStyle(fontSize: 8.5, color: Colors.red.shade400)),
    ]);
  }
  final done = st == "pending"
      ? 1
      : st == "accepted"
          ? 2
          : st == "ready"
              ? 3
              : st == "done"
                  ? 4
                  : 0;
  final labels = ["下单", "接单", "备齐", "签收"];
  return Row(children: [
    for (int i = 0; i < 4; i++)
      Expanded(
          child: Column(children: [
        Container(
            height: 4,
            decoration: BoxDecoration(
                color: i < done
                    ? const Color(0xFF00897B)
                    : i == done
                        ? const Color(0xFF515BD4)
                        : const Color(0xFFE3E7EE),
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 2),
        Text(labels[i],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 8.5,
                fontWeight: i == done ? FontWeight.w700 : FontWeight.normal,
                color: i < done
                    ? const Color(0xFF00897B)
                    : i == done
                        ? const Color(0xFF515BD4)
                        : Colors.grey))
      ])),
  ]);
}

/// ㉖v129 在办单"卡在这一步多久"提示——列表人性化的核心缺环：
/// 满屏"已备齐"分不清刚备好的还是 3 小时没人签收；等待接单/备料中同理。
/// 返回 [文案, 颜色, 是否超阈值]；非在办三态/无时刻数据返回 null（不显示）。
/// 阈值：待接单>30分橙（有活没人接）、备料中>60分橙（备太久催一催）、待签收>30分橙（货到了等人签）
List<Object>? reqWaitHint(Map r) {
  final st = r["status"]?.toString() ?? "";
  final now = DateTime.now().millisecondsSinceEpoch;
  int? msOfV(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toInt() > 0 ? v.toInt() : null;
    final s = v.toString();
    if (s.isEmpty) return null;
    return DateTime.tryParse(s)?.millisecondsSinceEpoch;
  }

  int? from;
  String label;
  int warnMin;
  if (st == "pending") {
    from = msOfV(r["createdAt"]);
    label = "⏳ 已等待";
    warnMin = 30;
  } else if (st == "accepted") {
    from = msOfV(r["acceptedAt"]) ?? msOfV(r["createdAt"]);
    label = "🔧 已备料";
    warnMin = 60;
  } else if (st == "ready") {
    from =
        msOfV(r["readyAt"]) ?? msOfV(r["acceptedAt"]) ?? msOfV(r["createdAt"]);
    label = "📦 待签收";
    warnMin = 30;
  } else {
    return null;
  }
  if (from == null || from <= 0) return null;
  final m = ((now - from) / 60000).round();
  if (m < 0) return null;
  final over = m >= warnMin;
  return [
    "$label ${reqDurCn(m)}",
    over ? Colors.deepOrange : Colors.blueGrey.shade400,
    over
  ];
}

/// ㉖v296 卡片"步内"发料进度行——流程条只到步（下单/接单/备齐/签收），步内还剩多少全靠这行：
/// 备料中="🔧 已扫 N 框 X 件 · 还需 Y 件"，待签收="📦 共 N 框 X 件 待签收"。
/// 口径：框数=items[].issued 条数；件数=Σq（纯字符串旧标签无件数→只报框数不硬凑）；
/// 需求合计剔除 skipped 行（跳过=已确认短装）。无发料记录/pending 等返回 null 不显示。
String? reqIssueProgress(Map r) {
  final st = r["status"]?.toString() ?? "";
  if (st != "accepted" && st != "ready") return null;
  int boxes = 0;
  double qty = 0, need = 0;
  bool hasQty = false; // 有任一数字件数记录；全无（旧格式）回退只报框数
  double num2(dynamic v) =>
      v is num ? v.toDouble() : double.tryParse(v?.toString() ?? "") ?? 0;
  for (final e in List<Map>.from(r["items"] ?? [])) {
    for (final x in List.from(e["issued"] ?? [])) {
      boxes++; // 字符串旧标签也算 1 框
      if (x is Map) {
        final q = num2(x["q"]);
        if (q > 0) hasQty = true;
        qty += q;
      }
    }
    if (e["skipped"] != true) need += num2(e["qty"]);
  }
  if (boxes == 0 && qty <= 0) return null; // 零发料记录（如刚接单）不显示
  if (st == "accepted") {
    if (!hasQty) return "🔧 已扫 $boxes 框"; // 旧格式无件数记录：只报框数，不用0冒充
    final left = need - qty;
    return left > 0
        ? "🔧 已扫 $boxes 框 ${_fmtInvNum(qty)} 件 · 还需 ${_fmtInvNum(left)} 件"
        : "🔧 已扫 $boxes 框 ${_fmtInvNum(qty)} 件";
  }
  return hasQty
      ? "📦 共 $boxes 框 ${_fmtInvNum(qty)} 件 待签收"
      : "📦 共 $boxes 框 待签收";
}

// ---------- 新建领料单弹层：从库存选零件号+数量，可多行 ----------
class _ReqCreateSheet extends StatefulWidget {
  final List<_StockPartRow> parts;
  final Map<String, List<String>> hist; // 零件号→最近领用记录
  final Map<String, String>? prefill; // 再来一单：原单零件号→数量预填（可改）
  final Map<String, String>
      openByPn; // ㉖v137 重复在途提示：本人未完结单 零件号→"单号(已发件/申请件)"摘要，已选行命中即警示
  const _ReqCreateSheet(
      {required this.parts,
      this.hist = const {},
      this.prefill,
      this.openByPn = const {}});
  @override
  State<_ReqCreateSheet> createState() => _ReqCreateSheetState();
}

class _ReqCreateSheetState extends State<_ReqCreateSheet> {
  final Map<String, TextEditingController> _qtyCtrl = {}; // partNo -> qty 输入控制器
  final ScrollController _stockScroll =
      ScrollController(); // ㉖v149 库存列表懒加载滚动控制器（防输入框数整表重建卡顿）
  String _search = "";
  List<Map> _warehouses = []; // 可选仓管员（指定备料）
  String _assigneeId = "";
  String _lastAsg = ""; // 第3档 上次指定仓管（默认沿用）
  bool _defAssignee = true; // 第3档 是否默认沿用上次指定
  String _needDate = ""; // 第3档 期望到货日期 yyyy-MM-dd
  bool _rush = false; // 急料：AGV优先排队+到站5分钟催扫广播
  final List<String> _order = []; // v55 已选物料行序（靠前=加急，入队按此序）
  final Map<String, int> _tplQty = {}; // ㉖v300 模板载入的建议框数（零件号→框）：输入框灰字提示用，不再自动入选
  final Set<String> _rushLines = {}; // v55 行级急料开关
  List<Map> _freq = []; // ㉖v62 常领清单（近60天本人聚合，服务端排序）
  List<Map> _tpls = []; // v62 产线模板（私有+共享）
  String _myUid = ""; // v62 当前用户id（判断模板归属：自己的才显示删除）
  // ㉖v137 补料建议：服务器按出库日均消耗预估的告急清单（纯只读预估，加入仍需人工确认）
  List<Map> _sug = [];
  bool _sugOn = true;
  int _sugWin = 14, _sugCover = 3;
  // ㉖v175 预占预览：填框数 → 服务器按发料同一 FIFO 贪心回"将发哪几筐/实数合计"（混框零件防均值失真）
  Timer? _pvT;
  int _pvSeq = 0;
  final Map<String, Map> _pv =
      {}; // partNo -> {mode,estQty,boxes:[{c,l,b,q,cs}],note,perBox,boxesReq,pickedN,shortN}

  /// v55 数量变化同步已选区：填>0入选（追加到队尾）；零件下架由提交时兜底过滤
  /// ㉖v323 清空≠删除（用户实锤：模板载入后清掉框数想改数，整行连带消失）：
  /// 空文本=待填态保留行（模板载入行本就是空框挂单，同一语义）；明确填 0 才视为除名；
  /// 移除整行只走 ✕ 按钮。待填行 qty=0 被预览/提交/存模板按 >0 过滤，绝不误下单
  void _syncChosen(String partNo) {
    final txt = _qtyCtrl[partNo]?.text.trim() ?? "";
    final q = int.tryParse(txt) ?? 0;
    if (q > 0) {
      if (!_order.contains(partNo)) _order.add(partNo);
    } else if (txt.isNotEmpty && _order.contains(partNo)) {
      _order.remove(partNo);
      _rushLines.remove(partNo);
      _pv.remove(partNo.toUpperCase()); // 行清掉预览同步撤（key 大写对齐，防旧预览混进提交件数）
    }
    if (q <= 0) _pv.remove(partNo.toUpperCase()); // ㉖v323 待填/清零行旧预览即撤，防恢复数字瞬间闪过期件数
    _reqPv(); // ㉖v175 数量任一变化即防抖重问预览
  }

  /// ㉖v323 −/＋步进调框数：下限1（要删行走 ✕，按 minus 不会把行按没）；
  /// 待填行点＋从模板建议数起步（无建议从1），点−也落到建议数/1——改数不再靠全清重打
  void _stepQty(String pn, int delta) {
    final c = _qtyCtrl.putIfAbsent(pn, () => TextEditingController());
    final cur = int.tryParse(c.text.trim()) ?? 0;
    final base = cur > 0 ? cur : (_tplQty[pn] ?? 1);
    final next = (base + delta).clamp(1, 999);
    c.text = "$next";
    c.selection = TextSelection.collapsed(offset: c.text.length);
    setState(() => _syncChosen(pn));
  }

  /// ㉖v175 防抖 600ms 拉预览：一次请求带全部已选行；seq 只认最新响应（防乱序覆盖）；失败静默=回退均值模式
  void _reqPv() {
    _pvT?.cancel();
    _pvT = Timer(const Duration(milliseconds: 600), () async {
      final rows = _order
          .map((pn) {
            final b = int.tryParse(_qtyCtrl[pn]?.text.trim() ?? "") ?? 0;
            return b > 0 ? "$pn:$b" : null;
          })
          .whereType<String>()
          .toList();
      if (rows.isEmpty) {
        if (mounted) setState(() => _pv.clear());
        return;
      }
      final reqPns = rows
          .map((s) => s.split(":").first)
          .toList(); // ㉖v175 请求行的原 key（服务器返回 pn 已大写，按行序映射回本地下标，防大小写不一致静默失效）
      final seq = ++_pvSeq;
      try {
        final r = await AuthApi.reqPreview(rows.join(","));
        if (!mounted || seq != _pvSeq) return;
        final rl = ((r["rows"] as List?) ?? const []);
        setState(() {
          final next = <String, Map>{};
          for (var i = 0; i < rl.length && i < reqPns.length; i++) {
            next[reqPns[i].toUpperCase()] =
                Map<String, dynamic>.from(rl[i] as Map);
          } // 同请求同序同行数；key 大写与两处读取侧(_chosenItems/_pvBoxText)对齐
          _pv
            ..clear()
            ..addAll(next); // 全量替换：未再请求的行（已移除/清零）自然撤下
        });
      } catch (_) {} // 网络失败保留旧值/静默，提交走 fallback 均值，绝不阻塞下单
    });
  }

  /// ㉖v175 行右侧换算显示：有预占→按将发筐实数（绿，混框防均值幻数）+ 将发批次；否则回退"≈件/框均值"。
  /// 仅当预览框数=当前输入才采信（防改框数后旧预览未回显示过期数）。tooltip 给逐筐明细。
  Widget _pvBoxText(String pn, int q, double perBox) {
    final pv = _pv[pn.toUpperCase()]; // 写入侧已大写，读侧同口径（防小写 partNo 静默失效）
    final fresh = pv != null && (pv["boxesReq"] as num?)?.toInt() == q;
    if (q > 0 && fresh && pv["mode"] == "real") {
      final bs = ((pv["boxes"] as List?) ?? const []).cast<Map>();
      final tot = ((pv["estQty"] as num?) ?? 0).toInt();
      final lots = bs
          .map((b) {
            final s = b["b"].toString();
            return s.length >= 10 ? s.substring(5, 10) : s;
          })
          .toSet()
          .take(2)
          .join("、");
      final shortN = ((pv["shortN"] as num?) ?? 0).toInt();
      final tip = "将发 ${bs.length} 筐（第 ${pv["boxesReq"]} 筐请求）：\n" +
          bs
              .map((b) =>
                  "  ${b["c"]}  ${b["l"]}  ${_fmtInvNum((b["q"] as num?)?.toDouble() ?? 0)}件  批次${b["b"]?.toString().isEmpty ?? true ? "无日期" : b["b"]}${((b["cs"] as num?) ?? 1).toInt() > 1 ? "（同托${(b["cs"] as num).toInt()}码）" : ""}")
              .join("\n") +
          "\n合计 ${_fmtInvNum(tot.toDouble())} 件（整筐发料，签收以此为准）" +
          (shortN > 0 ? "\n⚠ 在架不足：还有 $shortN 筐需等入库" : "");
      return SizedBox(
          width: 62,
          child: Tooltip(
              waitDuration: const Duration(milliseconds: 350),
              richMessage: WidgetSpan(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Text(tip,
                          style:
                              const TextStyle(fontSize: 11.5, height: 1.5)))),
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(_fmtInvNum(tot.toDouble()) + "件",
                        maxLines: 1,
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2E7D32))),
                    Text(lots.isEmpty ? "在架不足" : lots,
                        maxLines: 1,
                        style: const TextStyle(
                            fontSize: 8.5, color: Color(0xFF2E7D32))),
                  ])));
    }
    if (q > 0 && fresh && pv["mode"] == "fallback") {
      return SizedBox(
          width: 62,
          child: Tooltip(
              message: pv["note"]?.toString() ?? "暂无在架可预占",
              child: Text(
                  q > 0 && perBox > 0 ? "≈${_fmtInvNum(q * perBox)}件" : "$q 框",
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10, color: Color(0xFFEF6C00)))));
    }
    if (q <= 0) {
      // ㉖v323 待填行不再空白：有模板建议→点一下按建议数入单；无建议→灰字引导
      final sug = _tplQty[pn];
      if (sug != null && sug > 0)
        return SizedBox(
            width: 62,
            child: InkWell(
                onTap: () {
                  final c =
                      _qtyCtrl.putIfAbsent(pn, () => TextEditingController());
                  c.text = "$sug";
                  setState(() => _syncChosen(pn));
                },
                child: Text("按模板${sug}框",
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 9.5,
                        color: Color(0xFF5C6BC0),
                        fontWeight: FontWeight.w600))));
      return const SizedBox(
          width: 62,
          child: Text("待填框数",
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 9.5, color: Color(0xFFB0BEC5))));
    }
    return SizedBox(
        width: 62,
        child: Text(
            perBox > 0 ? "≈${_fmtInvNum(q * perBox)}件" : "$q 框",
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10.5, color: Color(0xFF78909C))));
  }

  /// v55 提交行集：按已选顺序输出，零件中途清零/下架跳过（沿用 v53 防崩口径）
  /// ㉖v71b 单位统一：输入框=框数，服务器/详情/发料进度=件数——提交按平均件/框换算（修"填10框提交变10件"）
  List<Map> _chosenItems() {
    final out = <Map>[];
    for (final pn in _order) {
      final found = widget.parts.where((x) => x.partNo == pn).toList();
      if (found.isEmpty) continue;
      final q = int.tryParse(_qtyCtrl[pn]?.text.trim() ?? "") ?? 0;
      if (q <= 0) continue;
      final p = found.first;
      // ㉖v175 仅当预览框数与当前输入一致才采用（防改框数后旧预览未回即提交→写进过期件数）；key 大写对齐服务端返回
      final pvR = _pv[pn.toUpperCase()];
      final pvOk = pvR != null &&
          pvR["mode"] == "real" &&
          (pvR["boxesReq"] as num?)?.toInt() == q &&
          (pvR["estQty"] as num?) != null;
      final hp = (pvR?["perBox"] as num?)?.toDouble() ?? 0; // ㊶v361 预占回传的均值（零在架时=近90天出库实发均值，服务端同口径）
      final int qtyPieces = pvOk
          ? (pvR["estQty"] as num).round() // 预占实数：按将发筐真实件数（混框防均值失真，与签收对账同源）
          : (p.perBoxQty > 0
              ? (q * p.perBoxQty).round()
              : (hp > 0 ? (q * hp).round() : q)); // 无预览/框数已改未回→回退 v71b 均值换算；㊶v361 零在架再回退出库均值（1框不再假落成1件），全无才按原值（服务端兜底+标记）
      // ㉖v185 补传原始框数 boxes：申请数换算移到服务端 FIFO 权威核准（创建端点与预览同码
      // 重算覆盖 qty），本地 qtyPieces 退居兜底初值——预览没回、均值失真的场景不再漏进单
      out.add({
        "partNo": p.partNo,
        "itemName": p.itemName,
        "qty": qtyPieces,
        "boxes": q,
        "rush": _rushLines.contains(pn)
      });
    }
    return out;
  }

  /// ㉖v71b 件数→框数（预填用，向上取整至少1框）
  int _boxesFromPieces(double pieces, double perBox) => pieces > 0 && perBox > 0
      ? (pieces / perBox).ceil()
      : (pieces > 0 ? pieces.round() : 1);

  @override
  void initState() {
    super.initState();
    // ㉖ 再来一单：预填原单零件号数量（在库有才填，用户可改可清空）
    final pf = widget.prefill;
    if (pf != null && pf.isNotEmpty) {
      for (final p in widget.parts) {
        final q = pf[p.partNo];
        if (q != null && q.isNotEmpty) {
          // ㉖v71b 原单qty=件数，预填换算回框数（输入框口径=框）
          final pieces = double.tryParse(q) ?? 0;
          final boxes = _boxesFromPieces(pieces, p.perBoxQty);
          _qtyCtrl[p.partNo] = TextEditingController(text: "$boxes");
          _syncChosen(p.partNo); // v55 预填行同步入已选区
        }
      }
    }
    SharedPreferences.getInstance().then((sp) {
      final off = sp.getInt("pd_dateOffset") ?? 0;
      final d = DateTime.now().add(Duration(days: off));
      if (!mounted) return;
      setState(() {
        _defAssignee = sp.getBool("pd_defAssignee") ?? true;
        _needDate =
            "${d.year.toString().padLeft(4, "0")}-${d.month.toString().padLeft(2, "0")}-${d.day.toString().padLeft(2, "0")}";
      });
      _applyAssignee(); // 第3档 sp 与用户列表哪个后到都再判一次
    });
    AuthApi.reqWarehouseUsers().then((r) {
      if (!mounted) return;
      if (r["ok"] == true) {
        setState(() {
          _warehouses = List<Map>.from(r["users"] ?? []);
          _lastAsg = r["lastAssigneeId"]?.toString() ?? "";
        });
        _applyAssignee();
      }
    });
    // ㉖v62 建单提效：并行拉常领清单与产线模板（失败静默，不影响正常建单）
    AuthStore.user().then((au) {
      if (mounted && au != null) setState(() => _myUid = au.id);
    });
    AuthApi.reqFrequent().then((r) {
      if (!mounted) return;
      if (r["ok"] == true)
        setState(() => _freq = List<Map>.from(r["list"] ?? []));
    });
    AuthApi.tplList().then((r) {
      if (!mounted) return;
      if (r["ok"] == true)
        setState(() => _tpls = List<Map>.from(r["list"] ?? []));
    });
    // ㉖v137 补料建议：近窗口出库日均消耗预估告急件（失败静默，不影响正常建单）
    AuthApi.reqSuggest().then((r) {
      if (!mounted) return;
      if (r["ok"] == true)
        setState(() {
          _sug = List<Map>.from(r["list"] ?? []);
          _sugOn = r["on"] == 1;
          _sugWin = (r["win"] as num?)?.toInt() ?? 14;
          _sugCover = (r["cover"] as num?)?.toInt() ?? 3;
        });
    });
  }

  /// ㉖v62 建单提效：常领一键加（近60天本人聚合）+ 产线模板整单载入
  void _toast(String m, {bool err = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        duration: const Duration(seconds: 2),
        backgroundColor: err ? Colors.red.shade700 : Colors.blueGrey));
  }

  /// ㉖v62 一键把常领零件加入已选（数量默认=上次领用，可改）；已在清单里的跳过
  void _addFrequent(List<String> pns) {
    final byPn = {for (final p in widget.parts) p.partNo: p};
    final fm = {for (final f in _freq) f["pn"].toString(): f};
    int added = 0;
    for (final pn in pns) {
      if (byPn[pn] == null) continue; // 当前无在架，不加
      if (_order.contains(pn)) continue;
      final last = (fm[pn]?["lastQty"] as num?)?.toDouble() ?? 0; // 上次领用=件数
      // ㉖v71b 件数换算回框数填入（输入框口径=框）
      final boxes = _boxesFromPieces(last, byPn[pn]!.perBoxQty);
      _qtyCtrl[pn] = TextEditingController(text: "$boxes");
      _syncChosen(pn);
      added++;
    }
    if (added > 0) setState(() {});
  }

  /// ㉖v137 补料建议弹层：按出库日均消耗预估的告急清单，按库存状态给两种正确动作
  ///   · 在架有货但撑不过目标天数 → 勾选后「加入领料单」（建议框数预填，可改）
  ///   · 已断供(在架0) → 「🔔预约到货」：登记 watchlist 够数自动开单（断供件本就不在可下单零件列表，预约才是正解）
  Future<void> _showSugSheet() async {
    final byPn = {for (final p in widget.parts) p.partNo: p};
    final sel = <String>{}; // 勾选的可下单件
    // ㉖v146 预约反馈修复：旧版 SnackBar 显示在底层 Scaffold，被本弹层(86%高)完全挡住=看着"没反应"（预约其实已成功）；
    //   改行内状态机（预约中…/✓已预约/✗点击重试），并打开时回读服务器存量预约（booked 种子，重开弹层也显示已预约）
    final selOut = <String>{}; // 勾选的断供件（批量预约）
    final booking = <String>{}, bookFail = <String>{};
    final booked = <String>{};
    try {
      final wl = await AuthApi.watchlistGet();
      for (final w in List<Map>.from(wl["list"] ?? []))
        booked.add(w["partNo"].toString().toUpperCase());
    } catch (_) {}
    final orderable = _sug
        .where((x) =>
            (x["stock"] as num?)?.toInt() != 0 &&
            byPn.containsKey(x["pn"].toString()))
        .toList();
    final outOfStock = _sug
        .where((x) =>
            (x["stock"] as num?)?.toInt() == 0 ||
            !byPn.containsKey(x["pn"].toString()))
        .toList();
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (mctx) => SafeArea(
            child: ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.86),
                child: StatefulBuilder(builder: (bctx, setSt) {
                  String dTxt(num d) => d <= 0
                      ? "已断供"
                      : d < 1
                          ? "不足1天"
                          : "约${d.round()}天";
                  return Column(children: [
                    Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                        child: Row(children: [
                          const Icon(Icons.psychology,
                              size: 20, color: Color(0xFFEF6C00)),
                          const SizedBox(width: 6),
                          Text("补料建议（近${_sugWin}天消耗）",
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 15)),
                          const Spacer(),
                          Text("撑不过${_sugCover}天",
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.blueGrey)),
                        ])),
                    Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                        child: Text(
                            "日均=近${_sugWin}天出库实发件数÷天数；可撑=（在架+在途未发）÷日均。仅供审单参考，不自动下单。",
                            style: const TextStyle(
                                fontSize: 10.5,
                                color: Colors.grey,
                                height: 1.4),
                            textAlign: TextAlign.left)),
                    Expanded(
                        child: ListView(children: [
                      if (orderable.isNotEmpty) ...[
                        Padding(
                            padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
                            child: Row(children: [
                              Text("可下单补货（${orderable.length}）",
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF2E7D32))),
                              const Spacer(),
                              GestureDetector(
                                  onTap: () => setSt(() {
                                        sel.clear();
                                        for (final x in orderable) {
                                          final pn = x["pn"].toString();
                                          if (!_order.contains(pn)) sel.add(pn);
                                        }
                                      }),
                                  child: const Text("全选",
                                      style: TextStyle(
                                          fontSize: 11.5,
                                          color: Color(0xFF515BD4)))),
                            ])),
                        ...orderable.map((x) {
                          final pn = x["pn"].toString();
                          final already = _order.contains(pn);
                          final on = sel.contains(pn) || already;
                          return CheckboxListTile(
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: on,
                            enabled: !already,
                            onChanged: already
                                ? null
                                : (v) => setSt(() {
                                      v == true ? sel.add(pn) : sel.remove(pn);
                                    }),
                            title: Text("$pn  ${x["nm"]?.toString() ?? ""}",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13, fontFamily: "monospace")),
                            subtitle: Text(
                                "日均${x["avgDay"]}件 · 在架${x["stock"]} · ${dTxt((x["days"] as num?)?.toDouble() ?? 0)} · 建议${x["boxes"]}框(${x["need"]}件)",
                                style: const TextStyle(
                                    fontSize: 11, color: Color(0xFF78909C))),
                          );
                        }),
                      ],
                      if (outOfStock.isNotEmpty) ...[
                        Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
                            child: Row(children: [
                              Text("已断供 · 建议预约到货（${outOfStock.length}）",
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFC62828))),
                              const Spacer(),
                              GestureDetector(
                                  onTap: () => setSt(() {
                                        if (selOut.length ==
                                            outOfStock.length) {
                                          selOut.clear();
                                        } else {
                                          selOut.clear();
                                          for (final x in outOfStock)
                                            selOut.add(x["pn"].toString());
                                        }
                                      }),
                                  child: Text(
                                      selOut.length == outOfStock.length &&
                                              outOfStock.isNotEmpty
                                          ? "取消全选"
                                          : "全选",
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Color(0xFF515BD4)))),
                            ])),
                        ...outOfStock.map((x) {
                          final pn = x["pn"].toString();
                          final isBooked = booked.contains(pn.toUpperCase()),
                              isBusy = booking.contains(pn),
                              isFail = bookFail.contains(pn);
                          Future<void> doBook() async {
                            // ㉖v147 单件预约先弹框：预填建议框数可改；填 0/留空=纯到货提醒(不自动开单)；取消=不预约
                            final sug = (x["boxes"] as num?)?.toInt() ?? 0;
                            final ctl = TextEditingController(
                                text: sug > 0 ? "$sug" : "");
                            int? picked;
                            final ok = await showDialog<bool>(
                                context: mctx,
                                builder: (c2) => AlertDialog(
                                        icon: Icon(Icons.notifications_active,
                                            color: Colors.amber.shade700,
                                            size: 30),
                                        title: Text("预约到货\n$pn",
                                            style:
                                                const TextStyle(fontSize: 15)),
                                        content: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                  "建议框数 $sug 框（按近14天日均消耗算，到货够数自动开领料单）",
                                                  style: const TextStyle(
                                                      fontSize: 12.5,
                                                      color:
                                                          Color(0xFF607D8B))),
                                              const SizedBox(height: 10),
                                              TextField(
                                                  controller: ctl,
                                                  autofocus: true,
                                                  keyboardType:
                                                      TextInputType.number,
                                                  decoration: const InputDecoration(
                                                      labelText: "预约框数",
                                                      hintText: "0=只提醒不到货开单",
                                                      isDense: true,
                                                      border:
                                                          OutlineInputBorder()),
                                                  onChanged: (v) => picked =
                                                      int.tryParse(v.trim())),
                                            ]),
                                        actions: [
                                          TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(c2, false),
                                              child: const Text("取消")),
                                          FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(c2, true),
                                              child: const Text("确认预约")),
                                        ]));
                            if (ok != true) return;
                            final q = picked ?? sug;
                            setSt(() {
                              booking.add(pn);
                              bookFail.remove(pn);
                            });
                            try {
                              final r = await watchBookWithGate(mctx, pn,
                                  qty: q > 0 ? q : 0,
                                  itemName: x["nm"]?.toString() ?? "",
                                  auto: q > 0);
                              // r==null=闸上用户改选"去开领料单"：只撤进行中态，不记预约成败
                              setSt(() {
                                booking.remove(pn);
                                if (r != null && r["ok"] == true) {
                                  booked.add(pn.toUpperCase());
                                  bookFail.remove(pn);
                                } else if (r != null) {
                                  bookFail.add(pn);
                                }
                              });
                            } catch (_) {
                              setSt(() {
                                booking.remove(pn);
                                bookFail.add(pn);
                              });
                            }
                          }

                          return Row(children: [
                            Checkbox(
                                value: selOut.contains(pn),
                                visualDensity: VisualDensity.compact,
                                onChanged: (v) => setSt(() {
                                      v == true
                                          ? selOut.add(pn)
                                          : selOut.remove(pn);
                                    })),
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                  Text("$pn  ${x["nm"]?.toString() ?? ""}",
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontFamily: "monospace")),
                                  Text(
                                      "日均${x["avgDay"]}件 · 在架0 · ${dTxt((x["days"] as num?)?.toDouble() ?? 0)} · 到货约${x["boxes"]}框时自动开单",
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF78909C))),
                                ])),
                            isBooked
                                ? const Padding(
                                    padding: EdgeInsets.only(right: 10),
                                    child: Text("✓已预约",
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            color: Color(0xFF2E7D32),
                                            fontWeight: FontWeight.w700)))
                                : TextButton(
                                    onPressed: isBusy ? null : doBook,
                                    child: Text(
                                        isBusy
                                            ? "预约中…"
                                            : (isFail ? "✗重试" : "🔔预约"),
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: isFail
                                                ? Colors.red.shade700
                                                : null))),
                          ]);
                        }),
                      ],
                      if (_sug.isEmpty)
                        const Padding(
                            padding: EdgeInsets.all(30),
                            child: Center(
                                child: Text("暂无告急件",
                                    style: TextStyle(color: Colors.grey)))),
                    ])),
                    SafeArea(
                      child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                          child: Row(children: [
                            TextButton(
                                onPressed: () => Navigator.pop(mctx),
                                child: const Text("关闭")),
                            const Spacer(),
                            // ㉖v146 批量预约：勾选的断供件串行逐个登记（防并发打爆服务器），已预约项自动跳过
                            if (outOfStock.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFC62828)),
                                  icon: const Icon(
                                      Icons.notifications_active_outlined,
                                      size: 16),
                                  label: Text(
                                      "批量预约(${selOut.where((p) => !booked.contains(p.toUpperCase())).length})"),
                                  onPressed: () async {
                                    final todo = selOut
                                        .where((p) =>
                                            !booked.contains(p.toUpperCase()))
                                        .toList();
                                    for (final pn in todo) {
                                      setSt(() {
                                        booking.add(pn);
                                        bookFail.remove(pn);
                                      });
                                      final x = outOfStock.firstWhere(
                                          (e) => e["pn"].toString() == pn);
                                      try {
                                        // 批量场景不逐个弹闸确认框（选5项弹5次不可用）：本列表本就是
                                        // "在架0"告急件，被 in_stock 拦=建约瞬间刚好到货，归入既有
                                        // 失败态(bookFail 红标)让现场可见即可，不弹窗打断批量。
                                        final r = await AuthApi.watchlistSet(
                                            pn, true,
                                            qty:
                                                (x["boxes"] as num?)?.toInt() ??
                                                    0,
                                            itemName: x["nm"]?.toString() ?? "",
                                            auto: true);
                                        setSt(() {
                                          booking.remove(pn);
                                          if (r["ok"] == true) {
                                            booked.add(pn.toUpperCase());
                                            selOut.remove(pn);
                                          } else
                                            bookFail.add(pn);
                                        });
                                      } catch (_) {
                                        setSt(() {
                                          booking.remove(pn);
                                          bookFail.add(pn);
                                        });
                                      }
                                    }
                                  },
                                ),
                              ),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF515BD4),
                                  foregroundColor: Colors.white),
                              icon: const Icon(Icons.add, size: 18),
                              label: Text(
                                  "加入领料单(${sel.where((p) => !_order.contains(p)).length})"),
                              onPressed: sel
                                      .where((p) => !_order.contains(p))
                                      .isEmpty
                                  ? null
                                  : () {
                                      int added = 0;
                                      for (final pn in sel) {
                                        if (_order.contains(pn)) continue;
                                        final x = _sug.firstWhere(
                                            (e) => e["pn"].toString() == pn,
                                            orElse: () => const {});
                                        final boxes =
                                            (x["boxes"] as num?)?.toInt() ?? 1;
                                        _qtyCtrl[pn] = TextEditingController(
                                            text: "$boxes");
                                        _syncChosen(pn);
                                        added++;
                                      }
                                      setState(() {});
                                      Navigator.pop(mctx);
                                      _toast("已加入 $added 件，请核对框数后提交",
                                          err: false);
                                    },
                            ),
                          ])),
                    ),
                  ]);
                }))));
  }

  /// ㉖v62 存/编辑产线模板：edit=null 新建（取当前已选行）；edit=模板 原地编辑我的母本
  /// ㉖v175b 升级：编辑弹层内可直接「加零件 / 删零件 / 改框数」，保存走 tplSave(id) 原地更新（保留使用计数），
  ///   不再逼用户"载入到清单→另存为新模板"（那会撞名且产生冗余副本）。行口径固定=框数（v71b，与载入端一致）。
  ///   加零件从在架库存 widget.parts 搜选、排除已在行内的；上限 20 行（与服务端同）。深拷贝，编辑不影响原模板。
  void _saveAsTpl({Map? edit}) {
    final src = edit != null
        ? List<Map>.from(edit["items"] ?? [])
        : _order
            .map((pn) {
              final p = widget.parts.where((x) => x.partNo == pn).firstOrNull;
              final q = int.tryParse(_qtyCtrl[pn]?.text.trim() ?? "") ?? 0;
              if (p == null || q <= 0) return null;
              return {"partNo": p.partNo, "itemName": p.itemName, "qty": q};
            })
            .whereType<Map>()
            .toList();
    final rows = src
        .map((m) => {
              "partNo": m["partNo"].toString(),
              "itemName": (m["itemName"] ?? "").toString(),
              "qty": (m["qty"] as num?)?.toInt() ?? 1,
            })
        .toList();
    final rowCtrls = <String, TextEditingController>{
      for (final r in rows)
        r["partNo"] as String: TextEditingController(text: "${r["qty"]}")
    };
    final nameCtrl =
        TextEditingController(text: edit?["name"]?.toString() ?? "");
    bool shared = edit == null ? false : edit["shared"] == true;
    bool addOpen = false;
    String addQ = "";
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (mctx) => Padding(
            padding: EdgeInsets.fromLTRB(
                16, 14, 16, MediaQuery.of(mctx).viewInsets.bottom + 16),
            child: SizedBox(
                height: MediaQuery.of(mctx).size.height * 0.82,
                child: StatefulBuilder(builder: (mctx2, setS) {
                  final exist = rows
                      .map((r) => (r["partNo"] as String).toUpperCase())
                      .toSet();
                  final kw = addQ.trim().toUpperCase();
                  final cands = kw.isEmpty
                      ? <dynamic>[]
                      : widget.parts
                          .where((p) =>
                              !exist.contains(p.partNo.toUpperCase()) &&
                              (p.partNo.toUpperCase().contains(kw) ||
                                  p.itemName.contains(addQ.trim())))
                          .take(30)
                          .toList();
                  return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Expanded(
                              child: Text(
                                  "${edit == null ? "存为" : "编辑"}产线模板（${rows.length} 行）",
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold))),
                          IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: () => Navigator.pop(mctx),
                              icon: const Icon(Icons.close,
                                  size: 20, color: Colors.grey)),
                        ]),
                        TextField(
                            controller: nameCtrl,
                            maxLength: 20,
                            decoration: const InputDecoration(
                                labelText: "模板名",
                                hintText: "如：焊装一线常领",
                                isDense: true,
                                counterText: "",
                                border: OutlineInputBorder())),
                        CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: shared,
                            onChanged: (v) => setS(() => shared = v ?? false),
                            title: const Text("共享给同事（公共模板，同产线的人可直接用/按需改后另存）",
                                style: TextStyle(fontSize: 12.5))),
                        const Divider(height: 14),
                        const Text("物料行 · 填框数（1 框=发料最小单位）",
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF3949AB))),
                        const SizedBox(height: 2),
                        Expanded(
                            child: rows.isEmpty
                                ? const Center(
                                    child: Text("还没有零件，点下方「＋加零件」",
                                        style: TextStyle(
                                            fontSize: 12, color: Colors.grey)))
                                : ListView.builder(
                                    shrinkWrap: true,
                                    itemCount: rows.length,
                                    itemBuilder: (_, i) {
                                      final r = rows[i];
                                      final pn = r["partNo"] as String;
                                      return Row(children: [
                                        Expanded(
                                            child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                              Text(pn,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontFamily: "monospace")),
                                              Text(
                                                  (r["itemName"] as String)
                                                          .isEmpty
                                                      ? "—"
                                                      : r["itemName"] as String,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      fontSize: 10.5,
                                                      color:
                                                          Color(0xFF78909C))),
                                            ])),
                                        SizedBox(
                                            width: 54,
                                            child: TextField(
                                              controller: rowCtrls[pn],
                                              keyboardType:
                                                  TextInputType.number,
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600),
                                              decoration: const InputDecoration(
                                                  isDense: true,
                                                  contentPadding:
                                                      EdgeInsets.symmetric(
                                                          horizontal: 2,
                                                          vertical: 7),
                                                  suffixText: "框",
                                                  suffixStyle: TextStyle(
                                                      fontSize: 9,
                                                      color: Colors.grey),
                                                  border: OutlineInputBorder()),
                                            )),
                                        IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            tooltip: "删除该零件",
                                            onPressed: () => setS(() {
                                                  rows.removeAt(i);
                                                  rowCtrls
                                                      .remove(pn)
                                                      ?.dispose();
                                                }),
                                            icon: const Icon(
                                                Icons.remove_circle_outline,
                                                size: 20,
                                                color: Colors.redAccent)),
                                      ]);
                                    })),
                        InkWell(
                            onTap: () => setS(() => addOpen = !addOpen),
                            child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 6),
                                child: Row(children: [
                                  Icon(
                                      addOpen
                                          ? Icons.expand_less
                                          : Icons.add_circle_outline,
                                      size: 20,
                                      color: const Color(0xFF2E7D32)),
                                  const SizedBox(width: 6),
                                  const Text("＋ 加零件（在架库存搜索）",
                                      style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF2E7D32))),
                                ]))),
                        if (addOpen) ...[
                          TextField(
                            onChanged: (v) => setS(() => addQ = v),
                            decoration: const InputDecoration(
                                isDense: true,
                                prefixIcon: Icon(Icons.search, size: 18),
                                hintText: "输入零件号 / 物料名搜索",
                                border: OutlineInputBorder()),
                          ),
                          ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 150),
                              child: ListView(shrinkWrap: true, children: [
                                if (cands.isEmpty)
                                  Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(
                                          kw.isEmpty
                                              ? "输入关键词搜索在架零件"
                                              : "无匹配的在架零件（可能已被加入或无库存）",
                                          style: const TextStyle(
                                              fontSize: 11.5,
                                              color: Colors.grey))),
                                ...cands.map((p) => ListTile(
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    title: Text(p.partNo,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontFamily: "monospace")),
                                    subtitle: Text(p.itemName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 10.5)),
                                    trailing: Text(
                                        // ㉖v269 与主候选同口径：可发框数为主，楼下待转入另标
                                        p.recvBoxes > 0
                                            ? (p.readyBoxes > 0
                                                ? "可发${p.readyBoxes}框\n+楼下${p.recvBoxes}框"
                                                : "仅楼下${p.recvBoxes}框")
                                            : "在架${p.inBoxes}框",
                                        textAlign: TextAlign.right,
                                        style: TextStyle(
                                            fontSize: 10.5,
                                            color: p.recvBoxes > 0
                                                ? const Color(0xFFEF6C00)
                                                : const Color(0xFF2E7D32),
                                            fontWeight: p.recvBoxes > 0
                                                ? FontWeight.w600
                                                : FontWeight.normal)),
                                    onTap: () {
                                      if (rows.length >= 20) {
                                        _toast("单模板最多20行", err: false);
                                        return;
                                      }
                                      setS(() {
                                        rows.add({
                                          "partNo": p.partNo,
                                          "itemName": p.itemName,
                                          "qty": 1
                                        });
                                        rowCtrls[p.partNo] =
                                            TextEditingController(text: "1");
                                      });
                                    })),
                              ])),
                        ],
                        const SizedBox(height: 8),
                        Row(children: [
                          Expanded(
                              child: OutlinedButton(
                                  onPressed: () => Navigator.pop(mctx),
                                  child: const Text("取消"))),
                          const SizedBox(width: 10),
                          Expanded(
                              flex: 2,
                              child: ElevatedButton(
                                  onPressed: () async {
                                    final nm = nameCtrl.text.trim();
                                    if (nm.isEmpty) {
                                      _toast("请给模板起个名字", err: false);
                                      return;
                                    }
                                    final out = <Map>[];
                                    for (final r in rows) {
                                      final q = int.tryParse(
                                              rowCtrls[r["partNo"]]
                                                      ?.text
                                                      .trim() ??
                                                  "") ??
                                          0;
                                      if (q > 0)
                                        out.add({
                                          "partNo": r["partNo"],
                                          "itemName": r["itemName"],
                                          "qty": q
                                        });
                                    }
                                    if (out.isEmpty) {
                                      _toast("至少一个零件且框数>0", err: false);
                                      return;
                                    }
                                    if (out.length > 20) {
                                      _toast("单模板最多20行", err: false);
                                      return;
                                    }
                                    final r = await AuthApi.tplSave(
                                        nm, out, shared,
                                        id: edit?["id"]?.toString() ?? "");
                                    if (!mctx.mounted) return;
                                    Navigator.pop(mctx);
                                    if (r["ok"] == true) {
                                      _toast(
                                          "模板「$nm」已${edit == null ? "保存" : "更新"}（${out.length} 行）",
                                          err: false);
                                      final g = await AuthApi.tplList();
                                      if (mounted && g["ok"] == true)
                                        setState(() => _tpls =
                                            List<Map>.from(g["list"] ?? []));
                                    } else {
                                      _toast(r["msg"]?.toString() ?? "保存失败");
                                    }
                                  },
                                  child: Text(edit == null ? "保存" : "更新模板"))),
                        ]),
                      ]);
                })))).whenComplete(() {
      nameCtrl.dispose();
      for (final c in rowCtrls.values) {
        c.dispose();
      }
    });
  }

  /// ㉖v62 把他人共享模板载入当前清单并提示另存为自己的（可改行改量后存）
  /// ㉖v293 修漏路（用户实锤"点载入之后能分享缺料吗"）：建单弹窗模板卡「载入」走本函数，
  /// 旧版缺料行只 toast"已跳过"不弹分享面板（v283 只接了管理页 onTap 那条路）。
  /// 现与 v283 同口径：盘点 miss/recv 后直接弹分享面板（面板自带根 context 铁律）。
  void _forkTpl(Map t) {
    final items = List<Map>.from(t["items"] ?? []);
    final miss = <Map>[], recv = <Map>[];
    for (final it in items) {
      final pn = it["partNo"].toString();
      final q = (it["qty"] as num?)?.toInt() ?? 1;
      final rows = widget.parts.where((p) => p.partNo == pn).toList();
      final pr = rows.isEmpty ? null : rows.first;
      if (pr == null) {
        miss.add({"pn": pn, "nm": it["itemName"]?.toString() ?? "", "q": q});
        continue;
      }
      if (pr.readyBoxes <= 0 && pr.recvBoxes > 0)
        recv.add({"pn": pn, "nm": (it["itemName"]?.toString().isNotEmpty ?? false) ? it["itemName"].toString() : pr.itemName, "rb": pr.recvBoxes});
      if (_order.contains(pn)) continue;
      // ㉖v300 模板载入改"按需填框"（用户拍板）：旧版载入即整单自动入选（无qty还静默补1框），
      // 物料员顺子一点提交=模板全量下单。现输入框留空、模板量只做灰字提示，填了框数的行才进单。
      // ㉖v315 修"载入没反应"（用户实锤）：v300 行不进已选清单、库存列表又不自动滚动，
      // 载入后界面毫无变化只剩缺料面板=看着像没载入。现行直接挂进已选清单（框数留空，
      // _chosenItems/预览均按 qty>0 过滤，不填绝不会被提交，防误下单语义不变）。
      _qtyCtrl.remove(pn)?.dispose(); // ㉖v323 旧控制器先释放再换新，防泄漏
      _qtyCtrl[pn] = TextEditingController();
      _order.add(pn);
      final qb = (it["qty"] as num?)?.toInt() ?? 0;
      if (qb > 0) _tplQty[pn] = qb;
    }
    setState(() {});
    _toast("已载入「${t["name"]}」——要哪个就在下方已选清单填框数，没填的不会下单", err: false);
    if (miss.isNotEmpty || recv.isNotEmpty)
      _showShortShareSheet(t["name"].toString(), miss, recv);
  }

  /// ㉖v331 模板载入共用核心（单载/多选批量共用）：叠加挂行（已在清单的零件保留不覆盖手填数）
  /// + 缺料/催转入分流盘点（去重）。v300 按需填框、v315 挂进已选清单、v323 控制器先释放语义不变。
  void _tplLoadCore(List<Map> tpls, List<Map> miss, List<Map> recv) {
    final missSeen = <String>{}, recvSeen = <String>{};
    for (final t in tpls) {
      for (final it in List<Map>.from(t["items"] ?? [])) {
        final pn = it["partNo"].toString();
        final q = (it["qty"] as num?)?.toInt() ?? 1;
        final rows = widget.parts.where((p) => p.partNo == pn).toList();
        final pr = rows.isEmpty ? null : rows.first;
        if (pr == null) {
          if (missSeen.add(pn))
            miss.add({"pn": pn, "nm": it["itemName"]?.toString() ?? "", "q": q});
          continue;
        }
        if (pr.readyBoxes <= 0 && pr.recvBoxes > 0 && recvSeen.add(pn))
          recv.add({"pn": pn, "nm": (it["itemName"]?.toString().isNotEmpty ?? false) ? it["itemName"].toString() : pr.itemName, "rb": pr.recvBoxes});
        if (_order.contains(pn)) continue;
        // ㉖v300 载入只给清单，框数留空由物料员按需填（填了才入选）
        // ㉖v315 行挂进已选清单立即可见，不填不会下单
        _qtyCtrl.remove(pn)?.dispose(); // ㉖v323 旧控制器先释放再换新，防泄漏
        _qtyCtrl[pn] = TextEditingController();
        _order.add(pn);
        final qb = (it["qty"] as num?)?.toInt() ?? 0;
        if (qb > 0) _tplQty[pn] = qb;
      }
      AuthApi.tplUse(t["id"].toString());
    }
    setState(() {}); // 缺料行照旧不进单，其余载入后在已选清单按需填框
  }

  /// ㉖v331 载入收尾：无缺料绿条提示；有缺料/催转入只弹一次汇总面板
  /// （v282铁律：面板用根context弹，绝不吃已销毁弹层的context）
  void _tplLoadFinish(String label, List<Map> miss, List<Map> recv) {
    // ㉖v333 label=裸模板名（调用方不再自带「模板」包装）：绿条提示统一包一层，面板内另行包装
    final disp = label.startsWith("模板「") ? label : "模板「$label」";
    if (miss.isEmpty && recv.isEmpty) {
      final rc = _globalNavigatorKey.currentContext;
      if (rc != null && rc.mounted)
        ScaffoldMessenger.of(rc).showSnackBar(SnackBar(
            backgroundColor: Colors.green,
            content: Text("✅ $disp全部物料二楼有在架",
                style: const TextStyle(fontSize: 13))));
      return;
    }
    _showShortShareSheet(label, miss, recv);
  }

  /// ㉖v62 产线模板弹层：点模板整单载入（无在架行自动跳过并提示），左滑删除
  /// ㉖v331 多选勾选：勾多个模板点「一次载入」，缺料面板只弹一次汇总（用户拍板）
  void _showTplSheet() {
    final sel = <String>{}; // ㉖v331 弹层内勾选态（StatefulBuilder 局部刷新）
    showModalBottomSheet(
        context: context,
        builder: (mctx) => StatefulBuilder(
            builder: (mctx, setSheet) => SafeArea(
                child: ListView(shrinkWrap: true, children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                  child: Row(children: [
                    const Expanded(
                        child: Text("产线模板 · 点名字整单载入，勾选可一次载入多个",
                            style: TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 13))),
                    if (sel.isNotEmpty)
                      TextButton.icon(
                          onPressed: () {
                            final tpls = _tpls
                                .where((t) =>
                                    sel.contains(t["id"].toString()))
                                .toList();
                            Navigator.pop(mctx);
                            final miss = <Map>[], recv = <Map>[];
                            _tplLoadCore(tpls, miss, recv);
                            _tplLoadFinish(
                                tpls.map((t) => t["name"]).join("、"), // ㉖v333 裸名
                                miss,
                                recv);
                          },
                          icon: const Icon(Icons.playlist_add_check, size: 18),
                          label: Text("一次载入(${sel.length})")),
                  ])),
              ..._tpls.map((t) {
                final items = List<Map>.from(t["items"] ?? []);
                final mine = t["byName"]?.toString();
                final tid = t["id"].toString();
                return ListTile(
                  dense: true,
                  leading: Row(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(
                        width: 28,
                        child: Checkbox(
                            value: sel.contains(tid),
                            visualDensity: VisualDensity.compact,
                            onChanged: (v) => setSheet(() {
                                  if (v == true)
                                    sel.add(tid);
                                  else
                                    sel.remove(tid);
                                }))),
                    CircleAvatar(
                        radius: 15,
                        backgroundColor: t["shared"] == true
                            ? const Color(0xFF26A69A)
                            : const Color(0xFF5C6BC0),
                        child: Text("${items.length}",
                            style: const TextStyle(
                                fontSize: 12, color: Colors.white))),
                  ]),
                  title: Text(t["name"]?.toString() ?? "",
                      style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                      "${t["shared"] == true ? "共享" : "私有"} · ${mine ?? ""} · 用过${t["use"] ?? 0}次",
                      style: const TextStyle(fontSize: 11)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (t["by"] == _myUid || Auth.isAdmin) ...[
                      IconButton(
                          tooltip: t["by"] == _myUid
                              ? "编辑模板（改名/共享、增删零件、改框数）"
                              : "管理员编辑他人模板",
                          icon: const Icon(Icons.edit_outlined,
                              size: 20, color: Color(0xFF3949AB)),
                          onPressed: () {
                            Navigator.pop(mctx);
                            _saveAsTpl(edit: Map<String, dynamic>.from(t));
                          }),
                      IconButton(
                          tooltip: "删除",
                          icon: const Icon(Icons.delete_outline,
                              size: 20, color: Colors.redAccent),
                          onPressed: () async {
                            await AuthApi.tplDelete(tid);
                            final r = await AuthApi.tplList();
                            if (mounted && r["ok"] == true)
                              setState(() =>
                                  _tpls = List<Map>.from(r["list"] ?? []));
                            if (mctx.mounted) Navigator.pop(mctx);
                          }),
                    ] else
                      IconButton(
                          tooltip: "载入后另存为我的模板",
                          icon: const Icon(Icons.copy_all_outlined,
                              size: 20, color: Color(0xFF00897B)),
                          onPressed: () {
                            Navigator.pop(mctx);
                            _forkTpl(t);
                          }),
                    const Icon(Icons.chevron_right, size: 20),
                  ]),
                  onTap: () {
                    Navigator.pop(mctx);
                    // ㉖v283 对齐网页版分享面板（用户拍板"载入模板后直接显示哪些缺料、可多选分享"）：
                    // 两类分流同网页：全厂零在架=缺料行（勾选分享）；货全在一楼来料区=催转入行（不算缺料）
                    // ㉖v331 抽共用核心 _tplLoadCore/_tplLoadFinish，单载行为与旧版逐字等价
                    final miss = <Map>[], recv = <Map>[];
                    _tplLoadCore([t], miss, recv);
                    _tplLoadFinish(t["name"].toString(), miss, recv); // ㉖v333 传裸名，「模板」包装统一由收口/面板负责
                  },
                );
              }),
            ]))));
  }

  /// ㉖v292 建单清单缺料检测→分享面板（网页「缺料分享」按钮的 App 镜像）：
  /// 已选行中二楼可发0框的进缺料清单（不在库存列表=全厂零在架；在但仅一楼=催转入桶），
  /// 复用 v283 面板（多选/复制/提交同一后端闭环）。无缺料行时如实提示不弹空面板。
  void _shareShortFromOrder() {
    final byPn = {for (final p in widget.parts) p.partNo: p};
    final miss = <Map>[], recv = <Map>[];
    for (final e in _qtyCtrl.entries) {
      final q = int.tryParse(e.value.text.trim()) ?? 0;
      if (q <= 0) continue;
      final pn = e.key;
      final p = byPn[pn];
      if (p == null) {
        miss.add({"pn": pn, "nm": "", "q": q});
        continue;
      }
      if (p.readyBoxes <= 0 && p.recvBoxes > 0) {
        recv.add({"pn": pn, "nm": p.itemName, "rb": p.recvBoxes});
        continue;
      }
      if (p.readyBoxes <= 0) miss.add({"pn": pn, "nm": p.itemName, "q": q});
    }
    if (miss.isEmpty && recv.isEmpty) {
      _toast("当前清单各行二楼都有在架，无需缺料分享", err: false);
      return;
    }
    _showShortShareSheet("领料单草稿", miss, recv);
  }

  /// ㉖v283 缺料分享面板（对齐网页版 tplShort 浮层，观感按 PDA 既有弹窗习惯）：
  /// 载入模板后盘点出「全厂零在架」行默认全勾可多选，实时预览=复制所见；
  /// 「货全在一楼来料区」类目单独橙色列示催转入（不算缺料，v275 口径）；
  /// 提交走 /api/shortages 与网页同一后端闭环（到料自动核销），forceStock 同网页语义。
  /// v282 铁律：面板与提示一律根 context 现取现用，绝不吃已销毁弹层的捕获 context。
  void _showShortShareSheet(String tn, List<Map> miss, List<Map> recv) {
    final root = _globalNavigatorKey.currentContext;
    if (root == null || !root.mounted) return;
    final sel = <int>{for (var i = 0; i < miss.length; i++) i}; // 默认全选（同网页）
    var submitting = false;
    // ㉖v333 缺料预约筐数：每缺料行一个输入框（默认=模板需求数，无则 1，1~9999 自定义）；
    // bookMode 默认开=「预约并分享」，关掉=仅分享。面板关闭统一释放控制器防泄漏。
    final qtyCtl = <int, TextEditingController>{
      for (var i = 0; i < miss.length; i++)
        i: TextEditingController(
            text: "${((miss[i]["q"] as num?)?.toInt() ?? 0) > 0 ? (miss[i]["q"] as num).toInt() : 1}")
    };
    var bookMode = true;
    // ㉖v283 自纠（用户截图实锤）：分享文案必须=系统标准【缺料反馈】模板（shortFeedText：
    // 反馈日期/零件号/物料名称/全厂零在架/在途需求/上次领用/异常描述/反馈单位/责任单位/
    // 确认人/确认日期/@人，字段读缺料页「缺料单默认字段」sr_* 自定义键）——旧版自造简化
    // 【豪斯特缺料单】两行体=群里老同事认出的标准格式被我们自己破坏了，现改回同源。
    final gapByIdx = <int, _ShortGap>{}; // 行→全厂缺口快照（异步核算，标准文案数据源）
    String preview = "正在核算全厂缺口…"; // 面板灰框实时预览；文案异步生成
    var gapDone = false, gapFail = false; // 快照加载态：失败=降级裸模板（shortFeedText 支持 noData 行）
    int pvSeq = 0; // 预览异步令牌（v283 自纠：局部变量必须先声明后引用，旧版闭包引用后声明的 _pvSeq 编译不过）
    void Function()? rebuild; // builder 挂载的重绘钩子（快照异步回来时用）
    // ㉖v327 面板存活标志：关闭/销毁即置假并摘钩子——异步核算/预览回来时面板已不在，
    // 旧钩子再调 setState 空崩溃（12-14 PDA-75948 两次实锤：关面板后快照才回来）
    var sheetAlive = true;
    Future<void>? loadTask; // 快照核算在途任务（buildFeed 极速点击时 await 它，防未核算完写假数据）
    String descOf() => "生产急需，请安排采购/到货"; // 兜底描述（下方 shortDefDesc 读自定义后覆盖）
    var desc = descOf();

    Future<String> buildFeed(List<int> idx) async {
      // 勾选行 → 标准【缺料反馈】文案（与缺料反馈页/搜不到卡片完全同源同键）
      if (!gapDone && loadTask != null) await loadTask; // 极速点击防未核算完就出文案（零在架未经确认=不能写）
      final rows = idx.map((i) {
        final g = gapByIdx[i];
        if (g != null) return g;
        final m = miss[i];
        return _ShortGap(m["pn"].toString(), m["nm"].toString(), 0, 0, 0, 0, 0,
            true, // backed=档案认得此号（模板自带行）
            noData: gapFail); // 快照拉失败=如实标注数据不可用，绝不写假0
      }).toList();
      return await shortFeedText(rows, desc);
    }

    void refreshPreview() {
      // 勾选变化→重算预览（异步，防旧请求回来后覆盖新选择：seq 令牌）
      final idx = sel.toList()..sort();
      if (idx.isEmpty) {
        preview = "（未勾选缺料行）";
        return;
      }
      if (!gapDone) return; // 快照未就绪先等核算统一刷
      final mySeq = ++pvSeq;
      buildFeed(idx).then((t) {
        if (sheetAlive && pvSeq == mySeq) preview = t;
      }).catchError((Object e) {
        // ㉖v327 异步链必须有错误接收者：旧版裸 then 一旦文案核算抛错即逃逸「未捕获」
        try {
          LocalLog.err('缺料分享预览', e, StackTrace.current);
        } catch (_) {}
      });
    }
    // 开面板即并发核算：①全厂缺口快照 ②末次领用并入（shortGapLoad 内部已带） ③自定义描述
    loadTask = () async {
      try {
        desc = await shortDefDesc(descOf());
        final gaps = await shortGapLoad(miss.map((m) => m["pn"].toString()).toList());
        if (gaps == null) {
          gapFail = true;
        } else {
          for (var i = 0; i < miss.length; i++) {
            final g = gaps[miss[i]["pn"].toString().toUpperCase()];
            if (g != null) gapByIdx[i] = g;
          }
        }
      } catch (e) {
        // ㉖v327 核算抛错=如实降级裸模板（noData 行），绝不抛未捕获、也不让预览永卡"正在核算"
        gapFail = true;
        try {
          LocalLog.err('缺料分享核算', e, StackTrace.current);
        } catch (_) {}
      }
      gapDone = true;
      if (sheetAlive) rebuild?.call(); // 快照就绪→刷面板（面板已关则不刷）
      refreshPreview();
    }();
    loadTask.catchError((Object _) {}); // ㉖v327 在途任务兜底接收者（内部已全捕获，双保险防逃逸）

    void rootToast(String m, Color bg) {
      final c = _globalNavigatorKey.currentContext;
      if (c != null && c.mounted)
        ScaffoldMessenger.of(c).showSnackBar(SnackBar(
            backgroundColor: bg, content: Text(m, style: const TextStyle(fontSize: 13))));
    }

    showModalBottomSheet(
        context: root,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
        builder: (sc) => StatefulBuilder(builder: (c2, setS) {
          rebuild = () {
            // ㉖v327 双守卫：面板存活+元素在架才 setState（旧版裸 setS 在销毁后空崩溃）
            if (sheetAlive && c2.mounted) setS(() {});
          }; // 挂重绘钩子：快照异步核算完成后刷预览
          if (gapDone && preview == "正在核算全厂缺口…") refreshPreview();
          return SafeArea(
              child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(c2).size.height * 0.86),
                  child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                      child: SingleChildScrollView(
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                        Row(children: [
                          const Text("🧯", style: TextStyle(fontSize: 18)),
                          const SizedBox(width: 6),
                          Expanded(
                              child: Text(
                                  // ㉖v333 标题防双重「模板」嵌套：调用方一律传裸名；存量包装先剥再统一包
                                  "缺料分享 · ${tn == "领料单草稿" ? tn : "模板「${tn.replaceFirst(RegExp(r'^模板「'), "").replaceFirst(RegExp(r'」$'), "")}」"}",
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold))),
                          if (miss.isNotEmpty)
                            Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                    color: const Color(0xFFFFEBEE),
                                    borderRadius: BorderRadius.circular(10)),
                                child: Text("缺 ${miss.length} 项",
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFFC62828)))),
                        ]),
                        const SizedBox(height: 4),
                        const Text("勾选缺料行（默认全选），筐数可改。分享时可选：仅发微信群催货，或先自动预约来料（一楼扫码计到料、够数自动开单）再分享。来料区有料的行不算缺料，单独列示催转入。",
                            style: TextStyle(
                                fontSize: 11.5, color: Color(0xFF6B7A8D))),
                        if (miss.isNotEmpty)
                          Container(
                              margin: const EdgeInsets.only(top: 8),
                              decoration: BoxDecoration(
                                  border: Border.all(color: const Color(0xFFE3E8F0)),
                                  borderRadius: BorderRadius.circular(10)),
                              child: Column(
                                  children: List.generate(miss.length, (i) {
                                final m = miss[i];
                                return CheckboxListTile(
                                    contentPadding:
                                        const EdgeInsets.symmetric(
                                            horizontal: 8),
                                    visualDensity: VisualDensity.compact,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    activeColor: const Color(0xFF515BD4),
                                    value: sel.contains(i),
                                    onChanged: (v) => setS(() {
                                      if (v == true)
                                        sel.add(i);
                                      else
                                        sel.remove(i);
                                      refreshPreview(); // ㉖v283 勾选变化→标准【缺料反馈】文案重算
                                    }),
                                    title: Row(children: [
                                      Text(m["pn"].toString(),
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontFamily: "monospace",
                                              fontWeight: FontWeight.w600)),
                                      const SizedBox(width: 6),
                                      Expanded(
                                          child: Text(
                                              m["nm"].toString().isEmpty
                                                  ? "（无物料名）"
                                                  : m["nm"].toString(),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: Color(0xFF455A64)))),
                                      // 全厂零在架=分流前提恒真；需框数仅模板行有
                                      Text(gapByIdx[i] != null || m["q"] == null
                                          ? "全厂零在架"
                                          : "需${m["q"]}框·全厂零在架",
                                          style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFFC62828))),
                                    ]),
                                    // ㉖v333 预约筐数（仅「预约并分享」模式显示；1~9999，提交时再校验兜底）
                                    subtitle: bookMode
                                        ? Padding(
                                            padding:
                                                const EdgeInsets.only(top: 4),
                                            child: Row(children: [
                                              const Text("预约筐数",
                                                  style: TextStyle(
                                                      fontSize: 11,
                                                      color:
                                                          Color(0xFF6B7A8D))),
                                              const SizedBox(width: 6),
                                              SizedBox(
                                                  width: 86,
                                                  child: TextField(
                                                      controller: qtyCtl[i],
                                                      keyboardType:
                                                          TextInputType
                                                              .number,
                                                      style: const TextStyle(
                                                          fontSize: 12.5),
                                                      decoration:
                                                          const InputDecoration(
                                                              isDense: true,
                                                              contentPadding:
                                                                  EdgeInsets
                                                                      .symmetric(
                                                                          horizontal:
                                                                              8,
                                                                          vertical:
                                                                              6),
                                                              suffixText: "筐",
                                                              border:
                                                                  OutlineInputBorder()))),
                                            ]))
                                        : null);
                              }))),
                        if (recv.isNotEmpty)
                          Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(top: 8),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                  color: const Color(0xFFFFF7E6),
                                  borderRadius: BorderRadius.circular(8)),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: recv
                                      .map((r) => Text(
                                          "🏜 ${r["pn"]} ${r["nm"]}：${r["rb"]}框全在一楼来料区——不算缺料，催仓管转入二楼即可发",
                                          style: const TextStyle(
                                              fontSize: 11.5,
                                              height: 1.6,
                                              color: Color(0xFFB26A00))))
                                      .toList())),
                        Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 10),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                                color: const Color(0xFFF4F6FA),
                                borderRadius: BorderRadius.circular(8)),
                            constraints: const BoxConstraints(maxHeight: 150),
                            child: SingleChildScrollView(
                                child: SelectableText(preview,
                                    style: const TextStyle(
                                        fontSize: 12, height: 1.5)))),
                        // ㉖v333 分享方式二选一：预约并分享（默认）=先逐行自动预约来料再拉起分享；仅分享=只发文案
                        if (miss.isNotEmpty)
                          Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Row(children: [
                                const Text("分享方式",
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF6B7A8D))),
                                const SizedBox(width: 8),
                                ChoiceChip(
                                    label: const Text("预约并分享",
                                        style: TextStyle(fontSize: 12)),
                                    selected: bookMode,
                                    selectedColor: const Color(0xFFB2DFDB),
                                    onSelected: submitting
                                        ? null
                                        : (_) => setS(() => bookMode = true)),
                                const SizedBox(width: 6),
                                ChoiceChip(
                                    label: const Text("仅分享",
                                        style: TextStyle(fontSize: 12)),
                                    selected: !bookMode,
                                    selectedColor: const Color(0xFFB2DFDB),
                                    onSelected: submitting
                                        ? null
                                        : (_) => setS(() => bookMode = false)),
                              ])),
                        const SizedBox(height: 10),
                        Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                  onPressed: () => Navigator.pop(c2),
                                  child: const Text("关闭",
                                      style: TextStyle(fontSize: 14))),
                              const SizedBox(width: 6),
                              // ㉖v333 「复制缺料反馈」按钮已删（用户拍板）：分享统一走微信通道
                              FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                      backgroundColor:
                                          const Color(0xFF07C160)),
                                  onPressed: submitting
                                      ? null
                                      : () async {
                                          // ㉖v315 分享走 v74 原生系统分享通道（微信排首位），文案=buildFeed 现生成。
                                          // ㉖v333 双模式：bookMode=先逐勾选行自动预约来料（串行防打爆服务器，同 v146
                                          // 批量预约口径），结果追加进分享文案；false=仅分享，行为与 v315 完全一致。
                                          if (sel.isEmpty) {
                                            rootToast("请先勾选要分享的缺料行",
                                                const Color(0xFFE65100));
                                            return;
                                          }
                                          final idx = sel.toList()..sort();
                                          final qtys = <int, int>{};
                                          if (bookMode) {
                                            for (final i in idx) {
                                              final n = int.tryParse(
                                                      qtyCtl[i]?.text.trim() ??
                                                          "") ??
                                                  0;
                                              if (n <= 0 || n > 9999) {
                                                rootToast(
                                                    "${miss[i]["pn"]} 的预约筐数需为 1~9999 的整数",
                                                    const Color(0xFFC62828));
                                                return;
                                              }
                                              qtys[i] = n;
                                            }
                                          }
                                          submitting = true;
                                          setS(() {});
                                          final bookOk = <String>[];
                                          final bookFail = <String>[];
                                          try {
                                            if (bookMode) {
                                              // 期望日=明天（缺料催货场景）；shortOk=超期望日按实际到料先开单；
                                              // auto=够数自动开领料单。与「我的预约」同一后端闭环。
                                              final d = DateTime.now()
                                                  .add(const Duration(days: 1));
                                              final due =
                                                  "${d.year.toString().padLeft(4, "0")}-${d.month.toString().padLeft(2, "0")}-${d.day.toString().padLeft(2, "0")}";
                                              for (final i in idx) {
                                                final pn =
                                                    miss[i]["pn"].toString();
                                                try {
                                                  var r =
                                                      await AuthApi.watchlistSet(
                                                          pn, true,
                                                          qty: qtys[i]!,
                                                          itemName: miss[i]["nm"]
                                                              .toString(),
                                                          due: due,
                                                          auto: true,
                                                          shortOk: true);
                                                  // 有货闸（in_stock）：面板勾选行本就是核算过的零在架，
                                                  // 被拦=建约瞬间刚好到货——缺料场景「有货仍要等下批」语义
                                                  // 成立，自动带 forceStock 重试一次，不弹窗打断（同 v146）。
                                                  if (r["ok"] != true &&
                                                      r["code"] == "in_stock") {
                                                    r = await AuthApi
                                                        .watchlistSet(pn, true,
                                                            qty: qtys[i]!,
                                                            itemName: miss[i][
                                                                    "nm"]
                                                                .toString(),
                                                            due: due,
                                                            auto: true,
                                                            shortOk: true,
                                                            forceStock: true);
                                                  }
                                                  if (r["ok"] == true) {
                                                    bookOk.add(
                                                        "$pn ${qtys[i]}筐");
                                                  } else {
                                                    bookFail.add(
                                                        "$pn（${(r["msg"] ?? "预约失败").toString()}）");
                                                  }
                                                } catch (_) {
                                                  bookFail.add("$pn（网络异常）");
                                                }
                                              }
                                            }
                                            var t = await buildFeed(idx);
                                            if (bookMode) {
                                              if (bookOk.isNotEmpty)
                                                t +=
                                                    "\n【已自动预约来料】${bookOk.join("；")}——一楼扫码计到料，够数自动开领料单";
                                              if (bookFail.isNotEmpty)
                                                t +=
                                                    "\n【预约未成功，请人工跟进】${bookFail.join("；")}";
                                            }
                                            await _shortShareCh.invokeMethod(
                                                "share",
                                                {"text": t, "paths": <String>[]});
                                            if (bookMode)
                                              rootToast(
                                                  bookFail.isEmpty
                                                      ? "✅ 已预约 ${bookOk.length} 项并拉起分享"
                                                      : "已预约 ${bookOk.length} 项、失败 ${bookFail.length} 项（详见分享文案），已拉起分享",
                                                  bookFail.isEmpty
                                                      ? const Color(0xFF2E7D32)
                                                      : const Color(0xFFE65100));
                                          } catch (_) {
                                            rootToast("拉起分享失败，请确认本机已安装微信",
                                                const Color(0xFFC62828));
                                          }
                                          submitting = false;
                                          // ㉖v332 双守卫（同 rebuild）：分享到微信/文案核算都是异步等待，
                                          // 期间用户关面板（下滑/返回/点关闭）StatefulBuilder 已销毁，
                                          // 旧版裸 setS 即 Null check 空崩（12-17 PDA-75948 五条实锤，
                                          // 栈帧 2465/2447=旧构建此处两连击的第二处）
                                          if (sheetAlive && c2.mounted)
                                            setS(() {});
                                        },
                                  icon: submitting
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white))
                                      : const Icon(Icons.wechat, size: 18),
                                  label: Text(
                                      submitting
                                          ? (bookMode ? "预约并分享中…" : "分享中…")
                                          : (bookMode
                                              ? "预约并分享到微信"
                                              : "分享到微信"),
                                      style:
                                          const TextStyle(fontSize: 13.5))),
                            ]),
                      ])))));
        })).whenComplete(() {
      // ㉖v327 面板关闭（含下滑 dismiss/返回键）即摘钩子：迟到异步不再触 setState
      sheetAlive = false;
      rebuild = null;
      for (final c in qtyCtl.values) {
        c.dispose(); // ㉖v333 筐数控制器随面板关闭统一释放
      }
    });
  }

  /// 第3档 开「默认沿用上次指定」且上次的人仍有效时自动带上（网络与本地偏好都就绪才决断）
  void _applyAssignee() {
    if (!_defAssignee || _lastAsg.isEmpty || _assigneeId.isNotEmpty) return;
    if (_warehouses.any((w) => w["id"] == _lastAsg))
      setState(() => _assigneeId = _lastAsg);
  }

  @override
  void dispose() {
    _stockScroll.dispose(); // ㉖v149
    for (final c in _qtyCtrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var list = widget.parts;
    if (_search.trim().isNotEmpty) {
      final k = _search.trim().toLowerCase();
      list = list
          .where((p) =>
              p.partNo.toLowerCase().contains(k) ||
              p.itemName.toLowerCase().contains(k))
          .toList();
    }
    final chosen = _qtyCtrl.entries
        .where((e) => (int.tryParse(e.value.text.trim()) ?? 0) > 0)
        .toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(
          14, 10, 14, MediaQuery.of(context).viewInsets.bottom + 14),
      child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.95,
          child: Column(children: [
            const Text("新建领料单（从库存选择）",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(
              onChanged: (v) => setState(() => _search = v),
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                  hintText: "搜索零件号/物料名",
                  isDense: true,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  prefixIcon: Icon(Icons.search, size: 18),
                  prefixIconConstraints:
                      BoxConstraints(minWidth: 34, minHeight: 0),
                  border: OutlineInputBorder()),
            ),
            // ㉖v146 布局压缩：补料建议不再独占一行，并入下方横滑工具条首位（用户实锤独占一行浪费空间）
            // ㉖v62 建单提效：常领一键加（近60天本人聚合）+ 产线模板整单载入
            if (_sugOn && _sug.isNotEmpty ||
                _freq.isNotEmpty ||
                _tpls.isNotEmpty) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 40,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  if (_sugOn && _sug.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        backgroundColor: const Color(0xFFFFF3E0),
                        avatar: const Icon(Icons.psychology,
                            size: 16, color: Color(0xFFEF6C00)),
                        label: Text("🧠 补料建议(${_sug.length} 件告急)",
                            style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF6D4C41),
                                fontWeight: FontWeight.w600)),
                        onPressed: _showSugSheet,
                      ),
                    ),
                  if (_tpls.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        avatar: const Icon(Icons.folder_copy_outlined,
                            size: 16, color: Color(0xFF3949AB)),
                        label: Text("产线模板(${_tpls.length})",
                            style: const TextStyle(fontSize: 12)),
                        onPressed: _showTplSheet,
                      ),
                    ),
                  if (_freq.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        avatar: const Icon(Icons.bolt,
                            size: 16, color: Color(0xFFEF6C00)),
                        label: const Text("常领", style: TextStyle(fontSize: 12)),
                        onPressed: () => _addFrequent(
                            _freq.map((f) => f["pn"].toString()).toList()),
                      ),
                    ),
                  ..._freq.take(12).map((f) {
                    final pn = f["pn"].toString();
                    final pp =
                        widget.parts.where((p) => p.partNo == pn).firstOrNull;
                    final inStock = pp != null;
                    // ㉖v71b chip 显示框数（与点击填入、输入框口径统一；lastQty=件数按均值换算）
                    final boxes = _boxesFromPieces(
                        (f["lastQty"] as num?)?.toDouble() ?? 0,
                        pp?.perBoxQty ?? 0);
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        backgroundColor: inStock
                            ? const Color(0xFFFFF3E0)
                            : const Color(0xFFF1F1F1),
                        label: Text(
                            "${pn.length > 6 ? pn.substring(pn.length - 6) : pn} ×${boxes}框",
                            style: TextStyle(
                                fontSize: 11.5,
                                color: inStock
                                    ? const Color(0xFF6D4C41)
                                    : Colors.grey),
                            overflow: TextOverflow.ellipsis),
                        onPressed: inStock ? () => _addFrequent([pn]) : null,
                      ),
                    );
                  }),
                ]),
              ),
            ],
            const SizedBox(height: 6),
            // ㉜v324b 转入货位按领料人自动解析（服务器人员映射>默认货位），建单即分配免仓管扫码
            if (kReqToLocOn && kReqToLoc.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 2, left: 2),
                  child: Text(
                      "📍 你的转入货位：$kReqToLoc（建单自动分配，无需扫码）",
                      style: const TextStyle(
                          fontSize: 11.5, color: Color(0xFF2E7D32)))),
            if (_warehouses.isNotEmpty) ...[
              const SizedBox(height: 6),
              InkWell(
                onTap: () => showModalBottomSheet(
                    context: context,
                    builder: (mctx) => SafeArea(
                            child: ListView(shrinkWrap: true, children: [
                          ListTile(
                              title: const Text("不指定（全部仓管可见抢单）"),
                              trailing: _assigneeId.isEmpty
                                  ? const Icon(Icons.check, color: Colors.teal)
                                  : null,
                              onTap: () {
                                setState(() => _assigneeId = "");
                                Navigator.pop(mctx);
                              }),
                          ..._warehouses.map((w) => ListTile(
                                leading: CircleAvatar(
                                    radius: 14,
                                    child: Text(
                                        (w["name"] ?? "?")
                                            .toString()
                                            .substring(0, 1),
                                        style: const TextStyle(fontSize: 12))),
                                title: Text(w["name"]?.toString() ?? ""),
                                trailing: _assigneeId == w["id"]
                                    ? const Icon(Icons.check,
                                        color: Colors.teal)
                                    : null,
                                onTap: () {
                                  setState(
                                      () => _assigneeId = w["id"].toString());
                                  Navigator.pop(mctx);
                                },
                              )),
                        ]))),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                  child: Row(children: [
                    const Icon(Icons.person_add_alt,
                        size: 18, color: Color(0xFF3949AB)),
                    const SizedBox(width: 6),
                    Text("指定仓管员：", style: const TextStyle(fontSize: 13)),
                    Text(
                        _assigneeId.isEmpty
                            ? "不指定（谁接都可以）"
                            : (_warehouses
                                    .firstWhere((w) => w["id"] == _assigneeId,
                                        orElse: () => const {})["name"]
                                    ?.toString() ??
                                "（已停用）"),
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _assigneeId.isEmpty
                                ? Colors.grey
                                : const Color(0xFF3949AB))),
                    const Spacer(),
                    const Icon(Icons.expand_more, size: 18, color: Colors.grey),
                  ]),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (_order.isNotEmpty)
              SizedBox(
                  height: 22.0 +
                      47.0 *
                          (_order.length > 8
                              ? 8
                              : _order
                                  .length), // ㉖v69b 行高按实测单行47配足（旧公式54<实际60致第6行被裁不显示），8行内全显、更多滚动
                  child: Column(children: [
                    const Text("已选物料（拖把手调序 · 靠前先出库 · 首位=🔥加急 · 数量填框数）",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF3949AB),
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 1),
                    Expanded(
                        child: ReorderableListView(
                            shrinkWrap: true,
                            buildDefaultDragHandles: false,
                            onReorder: (oldI, newI) => setState(() {
                                  final pn = _order.removeAt(oldI);
                                  _order.insert(
                                      newI > oldI ? newI - 1 : newI, pn);
                                }),
                            children: [
                          ..._order.asMap().entries.map((en) {
                            final i = en.key, pn = en.value;
                            final p = widget.parts
                                .where((x) => x.partNo == pn)
                                .firstOrNull;
                            final q =
                                int.tryParse(_qtyCtrl[pn]?.text.trim() ?? "") ??
                                    0;
                            final r = _rushLines.contains(pn);
                            return Card(
                                key: ValueKey(pn),
                                margin: const EdgeInsets.symmetric(vertical: 1),
                                color:
                                    r ? const Color(0xFFFFF6F0) : Colors.white,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    side: BorderSide(
                                        color: r
                                            ? const Color(0xFFE65100)
                                            : const Color(0xFFD7DEE8))),
                                child: Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(2, 2, 6, 2),
                                    child: Row(children: [
                                      ReorderableDragStartListener(
                                          index: i,
                                          child: const Padding(
                                              padding: EdgeInsets.symmetric(
                                                  horizontal: 3),
                                              child: Icon(Icons.drag_handle,
                                                  size: 20,
                                                  color: Colors.blueGrey))),
                                      CircleAvatar(
                                          radius: 9,
                                          backgroundColor: r
                                              ? const Color(0xFFE65100)
                                              : const Color(0xFF90A4AE),
                                          child: Text("${i + 1}",
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.white,
                                                  fontWeight:
                                                      FontWeight.bold))),
                                      const SizedBox(width: 6),
                                      Expanded(
                                          child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment
                                                  .centerLeft, // ㉖v70b 零件号按可用宽自动缩放，10位完整显示不再截断
                                              child: Text(pn,
                                                  maxLines: 1,
                                                  style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight:
                                                          FontWeight.w600)))),
                                      // ㉖v323 −/＋步进调框数（用户实锤：清掉重打会把整行删没）：
                                      // 点按±1、空框从模板建议数起步；输入框点一下全选直接打新数覆盖
                                      InkWell(
                                          onTap: () =>
                                              setState(() => _stepQty(pn, -1)),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: const Padding(
                                              padding: EdgeInsets.symmetric(
                                                  horizontal: 2, vertical: 6),
                                              child: Icon(Icons.remove,
                                                  size: 14,
                                                  color: Color(0xFF5C6BC0)))),
                                      SizedBox(
                                          width: 44,
                                          child: TextField(
                                            controller: _qtyCtrl.putIfAbsent(pn,
                                                () => TextEditingController()),
                                            keyboardType: TextInputType.number,
                                            inputFormatters: [
                                              FilteringTextInputFormatter
                                                  .digitsOnly
                                            ],
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600),
                                            decoration: InputDecoration(
                                                hintText: _tplQty[pn] != null
                                                    ? "${_tplQty[pn]}"
                                                    : "待填",
                                                hintStyle: TextStyle(
                                                    fontSize: 11,
                                                    color: _tplQty[pn] != null
                                                        ? const Color(
                                                            0xFF7986CB)
                                                        : const Color(
                                                            0xFFB0BEC5)),
                                                isDense: true,
                                                contentPadding: const EdgeInsets
                                                    .symmetric(
                                                    horizontal: 2, vertical: 7),
                                                enabledBorder:
                                                    OutlineInputBorder(
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(6),
                                                        borderSide: BorderSide(
                                                            color: r
                                                                ? const Color(
                                                                    0xFFE65100)
                                                                : const Color(
                                                                    0xFFB9C4D6),
                                                            width: 1)),
                                                border:
                                                    const OutlineInputBorder()),
                                            onTap: () {
                                              final c = _qtyCtrl[pn];
                                              if (c != null &&
                                                  c.text.isNotEmpty)
                                                c.selection = TextSelection(
                                                    baseOffset: 0,
                                                    extentOffset:
                                                        c.text.length);
                                            },
                                            onChanged: (_) {
                                              setState(() =>
                                                  _syncChosen(pn)); // ㉖v323 清空=待填保留行，填0才除名
                                            },
                                          )),
                                      InkWell(
                                          onTap: () =>
                                              setState(() => _stepQty(pn, 1)),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: const Padding(
                                              padding: EdgeInsets.symmetric(
                                                  horizontal: 2, vertical: 6),
                                              child: Icon(Icons.add,
                                                  size: 14,
                                                  color: Color(0xFF5C6BC0)))),
                                      _pvBoxText(
                                          pn,
                                          q,
                                          (p?.perBoxQty ?? 0)
                                              .toDouble()), // ㉖v175 预占实数（绿）/fallback≈均值/无在架橙提示
                                      IconButton(
                                          tooltip: r ? "取消加急" : "加急此行",
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => setState(() => r
                                              ? _rushLines.remove(pn)
                                              : _rushLines.add(pn)),
                                          icon: Icon(
                                              r
                                                  ? Icons.local_fire_department
                                                  : Icons
                                                      .local_fire_department_outlined,
                                              size: 20,
                                              color: r
                                                  ? const Color(0xFFE65100)
                                                  : Colors.blueGrey.shade300)),
                                      IconButton(
                                          tooltip: "移除该行",
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => setState(() {
                                                _order.remove(pn);
                                                _rushLines.remove(pn);
                                                _qtyCtrl[pn]?.clear();
                                              }),
                                          icon: const Icon(Icons.close,
                                              size: 18, color: Colors.grey)),
                                    ])));
                          })
                        ])),
                  ])),
            // ㉖v137 重复在途警示：已选行命中本人未完结单 → 黄条点名（提示不拦截：急料重复领用合法）
            if (_order.any((pn) => widget.openByPn.containsKey(pn)))
              Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E1),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: const Color(0xFFFFE082))),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.warning_amber_rounded,
                            size: 15, color: Color(0xFFEF6C00)),
                        const SizedBox(width: 5),
                        Expanded(
                            child: Text(
                                "已在途未完结：" +
                                    _order
                                        .where((pn) =>
                                            widget.openByPn.containsKey(pn))
                                        .map((pn) =>
                                            "$pn→${widget.openByPn[pn]}")
                                        .join("；") +
                                    "。重复下单会占用仓管产能，确认确需再领。",
                                style: const TextStyle(
                                    fontSize: 10.5,
                                    color: Color(0xFF8D6E00),
                                    height: 1.4))),
                      ])),
            const SizedBox(height: 6),
            const SizedBox(height: 4),
            const Text("从库存勾选 · 填框数自动加入上方清单",
                style: TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF3949AB),
                    fontWeight: FontWeight.w600)),
            Expanded(
                // ㉖v177 搜不到不再空白：给"档案核查+缺料反馈"诊断卡（区分 真缺货/快照滞后/查无此号）
                child: (list.isEmpty && _search.trim().length >= 3)
                    ? SingleChildScrollView(
                        child: ShortNotFoundCard(
                            keyword: _search.trim(),
                            extraHint: "零件不在本机在架清单里（下单只能从在架零件选，故搜不到≠系统坏了）"))
                    : ListView.builder(
                        // ㉖v149 懒加载：旧 ListView(children:) 一次构建全部行（约250行×输入框），
                        // 填框数每次 setState 整表重建=手机卡顿主因；builder 只渲染可视窗口，控制器经 putIfAbsent 与行生命周期解耦不丢
                        controller: _stockScroll,
                        itemCount: list.length,
                        itemBuilder: (ctx, i) {
                          final p = list[i];
                          final h = widget.hist[p.partNo] ?? [];
                          return ListTile(
                            dense: true,
                            visualDensity: const VisualDensity(vertical: -1),
                            title: Text("${p.partNo}  ${p.itemName}",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.w600)),
                            subtitle: Text(
                                // ㉖v269 人性化：把"在库N框"拆成"现在能发几框 + 楼下还有几框待转入"，
                                //   物料员下单前就知道能拿到多少、剩下的要催谁，而不是下完单发现发不出料干等
                                (p.recvBoxes > 0
                                        ? (p.readyBoxes > 0
                                            ? "可发 ${p.readyBoxes} 框 · 另 ${p.recvBoxes} 框在一楼待转入(需仓管转入)"
                                            : "⚠ ${p.recvBoxes} 框全在一楼来料区，转入后才能发料")
                                        : "在库 ${p.inBoxes} 框") +
                                    "${p.perBoxQty > 0 ? " · ≈${_fmtInvNum(p.perBoxQty.roundToDouble())}件/框" : ""}${h.isNotEmpty ? " · 上次 ${_histShort(h.first)}" : ""}",
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: p.recvBoxes > 0
                                        ? (p.readyBoxes > 0
                                            ? const Color(0xFFEF6C00)
                                            : const Color(0xFFC62828))
                                        : const Color(0xFF78909C),
                                    fontWeight: p.recvBoxes > 0
                                        ? FontWeight.w600
                                        : FontWeight.normal)),
                            trailing:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              SizedBox(
                                  width: 56,
                                  child: TextField(
                                    controller: _qtyCtrl.putIfAbsent(p.partNo,
                                        () => TextEditingController()),
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly
                                    ],
                                    textAlign: TextAlign.center,
                                    decoration: InputDecoration(
                                        // ㉖v300 模板载入行：灰字提示模板建议框数（一填就盖掉提示），
                                        // 未填的行不进单——替代旧版"载入即全量入选"的误下单
                                        hintText: _tplQty[p.partNo] != null
                                            ? "模板${_tplQty[p.partNo]}框"
                                            : "框数",
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(
                                            horizontal: 2, vertical: 8),
                                        border: const OutlineInputBorder()),
                                    onChanged: (_) {
                                      setState(() => _syncChosen(
                                          p.partNo)); // ㉖v323 填数即入选；已入选行清空=待填保留，填0才除名
                                    },
                                  )),
                              const SizedBox(width: 2),
                              const Icon(Icons.chevron_right,
                                  size: 18, color: Color(0xFFB0BEC5)),
                            ]),
                          );
                        },
                      )),
            const SizedBox(height: 6),
            // ㉖v146 底部合并一行：急料勾选与「存为产线模板」同行（各占一行浪费空间，用户实锤）；
            //   急料说明长括号删除（悬停 title 保留详情，行内已见🔥语义不再啰嗦）
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _rush = !_rush),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 8, horizontal: 2),
                      child: Row(children: [
                        Icon(
                            _rush
                                ? Icons.check_box
                                : Icons.check_box_outline_blank,
                            size: 20,
                            color: _rush ? Colors.red : Colors.grey),
                        const SizedBox(width: 6),
                        Flexible(
                            child: Text("急料",
                                style: TextStyle(
                                    fontSize: 12.5,
                                    color: _rush
                                        ? Colors.red.shade700
                                        : Colors.blueGrey,
                                    fontWeight: _rush
                                        ? FontWeight.bold
                                        : FontWeight.normal))),
                      ])),
                ),
              ),
              if (chosen.isNotEmpty) // ㉖v62 把本单物料存成产线模板，下次一键载入
                TextButton.icon(
                    onPressed: _saveAsTpl,
                    style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact),
                    icon: const Icon(Icons.folder_open_outlined,
                        size: 16, color: Color(0xFF3949AB)),
                    label: const Text("存为产线模板",
                        style:
                            TextStyle(fontSize: 12, color: Color(0xFF3949AB)))),
              // ㉖v292 App建单补「缺料分享」入口（用户实锤：模板载入后无在架行只有橙≈件数、
              // 没有分享按钮，网页有App没有不人性化）。检测当前清单无在架行→复用v283分享面板。
              if (chosen.isNotEmpty)
                TextButton.icon(
                    onPressed: _shareShortFromOrder,
                    style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact),
                    icon: const Icon(Icons.local_fire_department_outlined,
                        size: 16, color: Color(0xFFE65100)),
                    label: const Text("缺料分享",
                        style:
                            TextStyle(fontSize: 12, color: Color(0xFFE65100)))),
            ]),
            Row(children: [
              Expanded(
                  child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text("取消"))),
              const SizedBox(width: 10),
              Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF515BD4),
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: Colors.grey.shade300),
                    onPressed: chosen.isEmpty
                        ? null
                        : () {
                            final items =
                                _chosenItems(); // v55 按已选顺序提交，行级 rush（靠前=加急）
                            if (items.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text("所选零件行已无库存，请重新选择")));
                              return;
                            }
                            Navigator.pop(context, {
                              "items": items,
                              "remark": "", // ㉖v68 建单不再收集备注
                              "rush": _rush,
                              "needDate": _needDate,
                              "assigneeId": _assigneeId,
                              "assigneeName": _assigneeId.isEmpty
                                  ? ""
                                  : (_warehouses
                                          .firstWhere(
                                              (w) => w["id"] == _assigneeId,
                                              orElse: () => const {})["name"]
                                          ?.toString() ??
                                      "")
                            });
                          },
                    // ㉖v323 待填行明示：清空/载入未填的行保留在清单但不进单，按钮点名提醒
                    child: Text(chosen.isEmpty
                        ? "请至少填一行数量"
                        : "提交（${chosen.length} 行）" +
                            (_order.length > chosen.length
                                ? " · ${_order.length - chosen.length} 行待填不提交"
                                : "")),
                  )),
            ]),
          ])),
    );
  }
}

// ---------- 领料单详情弹层：状态动作 + 扫码发料 ----------
class _ReqDetailSheet extends StatefulWidget {
  final Map rq;
  final void Function(String, {bool err}) toast;
  final Color Function(String) statusColor;
  final void Function(Map rq)? onAgain; // ㉖ 再来一单：零件号+数量预填新建（下单人=当前账号）
  const _ReqDetailSheet(
      {required this.rq,
      required this.toast,
      required this.statusColor,
      this.onAgain});
  @override
  State<_ReqDetailSheet> createState() => _ReqDetailSheetState();
}

class _ReqDetailSheetState extends State<_ReqDetailSheet> {
  late Map _r;
  final _scanCtrl = TextEditingController();
  final _scanFocus = FocusNode();
  final _locCtrl = TextEditingController();
  final _locFocus = FocusNode();
  bool _busy = false;
  String? _issuePart; // 当前发料目标零件号：选定后扫码框连续发料
  Map<String, String> _to = {}; // 转入货位（本单所有行转同一目标位）
  bool _checkSap = false; // 转MES时是否开启SAP库存校验
  final Map<String, Map<String, dynamic>> _boxData = {}; // 标签 -> 转单所需MES数据
  Map<String, dynamic>? _lastBoxData; // 本次扫码抓到的MES数据
  // ㉖v208 乐观并发三件套（防两人同备一单互相蒙眼盖单）：
  // _rev=打开弹层时服务器给的单据版本号，每个动作带 baseRev=此值，成功/冲突刷新后同步；
  // _staleWarn=刚被他人改过（409后为真），头部红条点名最后操作人直至本弹层下一次成功操作。
  int _rev = 0;
  bool _staleWarn = false;
  // ㉖v217 地面排取货路线：默认关=零件行渲染与扫满切行与旧版逐字一致；
  // 开启后面板按排列未扫地面框，点击框=切发料目标行，扫满自动切行改按路线排序。
  bool _pickOn = false;
  bool _pickOpen = true;
  static const Map<String, String> _actCn = {
    'accept': '接单',
    'reject': '拒单',
    'scan': '扫码发料',
    'unscan': '撤扫',
    'transfer': '转单',
    'skip': '跳过行',
    'loc': '设转入货位',
    'confirm': '签收',
    'cancel': '取消单',
    'reassign': '转派',
    'agv': '叫车登记',
    'rush': '急料标记',
    'urge': '催单',
    'delitem': '删行',
    'ready': '标备齐',
    'back': '退回',
    'close': '关单',
    'unskip': '恢复备料',
    'posttransfer': '补转回写',
    'postreturn': '补退回',
    'cancelwithdraw': '撤回取消申请',
    'cancelreject': '驳回取消申请'
  }; // ㉖v208 lastAct.act 动作码→中文名（红条点名用）㊴v349 补补账与取消审批动作名目
  Map<String, String> _agvStat = {}; // "起点|站台" → 排队/在途/已到站（哈工库讯RCS实时状态）
  Map<String, String> _liveStn =
      {}; // ㉖v98 标签→队列项实时台号：调度分配后覆盖快照"已叫"占位（旧版chip台号停在打开弹层时的快照，分配真台号后不更新，须重开弹层才对）
  // ㉖v91 统一状态：优先用服务端权威 stage 归并成粗粒度3态（排队/在途/已到站），无 stage 回退 state
  static String agvCoarse(Map q) {
    final stg = q["stage"];
    if (stg is int) {
      if (stg == 1) return "排队";
      if (stg == 5 || stg == 6) return "已到站";
      if (stg == 0) return "完成";
      if (stg == -1) return "失败";
      if (stg == -2) return "取消";
      return "在途";
    }
    final s0 = q["state"]?.toString() ?? "?";
    return s0 == "排队"
        ? "排队"
        : s0 == "到站"
            ? "已到站"
            : s0 == "完成"
                ? "完成"
                : s0 == "失败"
                    ? "失败"
                    : s0 == "取消"
                        ? "取消"
                        : "在途";
  }

  Timer? _agvTimer;
  // ㉖v209 AGV 区局部刷新：间隔由服务器参数 kPdaAgvRefSec 驱动（自排链定时器，心跳同步新值后下一轮自动采用）；
  // 拉到新状态只 bump _agvTick 重绘 AGV 监听区（队列条+行内🚗芯片），不再整页 setState 卡顿；数据没变连重绘都省。
  final ValueNotifier<int> _agvTick = ValueNotifier<int>(0);
  bool _agvLoading = false; // 防慢网卡死叠加重入
  String _queueSig =
      "\u0000init"; // ㉖v209 队列状态摘要串，脏检查用（init=首屏必算一次，不用""防与"零项"空串误判相等）

  /// 拉RCS任务表，把已叫AGV的框标出实时配送状态（AGV账号未配置则静默跳过）
  Future<void> _loadAgvStat() async {
    if (_agvLoading) return; // ㉖v209 上一轮没回来不叠第二笔（8秒节奏下慢网防请求雪崩）
    _agvLoading = true;
    try {
      await _loadAgvStatInner();
    } finally {
      _agvLoading = false;
    }
  }

  Future<void> _loadAgvStatInner() async {
    final st = _r["status"].toString();
    final hasCalled = List<Map>.from(_r["items"] ?? [])
        .any((i) => (i["agvCalled"] as List?)?.isNotEmpty == true);
    if (st != 'accepted') return;
    if (!hasCalled) {
      await _loadQueue();
      return;
    } // 没叫过车也要拉队列：别台设备叫的/失败项需可见可清理
    if (await AgvApi.token() == null) {
      await _loadQueue();
      return;
    } // AGV账号未配置：不显示配送状态，静默跳过
    final rs = await Future.wait([AgvApi.tasksRunning(), AgvApi.tasksDone()]);
    final m = <String, String>{};
    for (final t in rs[0] as List<Map>) {
      final rt = AgvApi.taskRoute(t);
      final key =
          "${(rt["startPoint"] ?? "").toString().toUpperCase()}|${(rt["endPoint"] ?? "").toString().toUpperCase()}";
      final nt = AgvApi.nodeTimesOf(t); // [叉出, 到达]：执行中若已叉出，状态带上叉出时刻
      m[key] = t["taskState"] == 1
          ? (nt[0] > 0 ? "在途·${AgvApi.fmtClock(nt[0])}叉出" : "在途")
          : "排队";
    }
    for (final t in rs[1] as List<Map>) {
      final rt = AgvApi.taskRoute(t);
      final key =
          "${(rt["startPoint"] ?? "").toString().toUpperCase()}|${(rt["endPoint"] ?? "").toString().toUpperCase()}";
      if (m.containsKey(key)) continue; // 历史同路线只补空，不覆盖进行中
      final nt = AgvApi.nodeTimesOf(t);
      m[key] = t["taskState"] == 2
          ? (nt[1] > 0 ? "已到站·${AgvApi.fmtClock(nt[1])}" : "已到站")
          : "异常";
    }
    if (!mounted) return;
    // ㉖v209 不整页 setState：本轮 RCS 新鲜表交给 _loadQueue 统一脏检查，变了才局部重绘 AGV 区
    await _loadQueue(m);
  }

  /// ㉖v96 队列条计数：按 agvCoarse 粗粒度态统计（与采集页 _qSeg 同语义）
  /// ㉖v97 复检修正：直接用 agvCoarse 归类，删掉多余的手动失败/取消分支——旧写法把"取消"项误计入"失败"数
  int _queueCnt(String coarse) {
    var n = 0;
    for (final q in _queueItems) {
      if (agvCoarse(q) == coarse) n++;
    }
    return n;
  }

  /// 拉本单AGV排队队列状态摘要
  List<Map> _queueItems = [];
  String _queueMode = "dry"; // 服务器真实调度模式：dry演算 / live真实下发
  Future<void> _loadQueue([Map<String, String>? rcsM]) async {
    final r = await AuthApi.rcsStations();
    if (!mounted || r["ok"] != true) return;
    final mine = List<Map>.from(r["queue"] ?? [])
        .where((q) => q["reqId"] == _r["id"])
        .toList();
    // ㉖v316 老化升急标记（与调度器 12679 组级口径一致：本单任一排队框超 agingMin 且无手标急框
    // →整单按急调度，面板各行标⏳；手标急已有🔥表达，不重复标）。agingMin 由接口透传。
    {
      final agMs = ((r["agingMin"] as num?)?.toInt() ?? 10) * 60000;
      final now = DateTime.now().millisecondsSinceEpoch;
      bool anyRush = false, anyAged = false;
      for (final q in mine) {
        if (q["state"] != "排队") continue;
        if (q["rush"] == true) {
          anyRush = true;
        } else if (now - ((q["at"] as num?)?.toInt() ?? 0) >
            agMs) anyAged = true;
      }
      final aged = anyAged && !anyRush;
      for (final q in mine) {
        q["_aged"] = aged && q["state"] == "排队" && q["rush"] != true;
      }
    }
    // 活跃队列项注入配送状态：chip key为"起点|站台"，未分配站台时登记在"起点|已叫"下
    // ㉖v209 rcsM=本轮RCS新鲜表（定时链传入，保持旧语义：以RCS表为底叠加队列注入）；直调=沿用上轮（同旧版）
    final m2 = Map<String, String>.from(rcsM ?? _agvStat);
    final ls = <String, String>{}; // ㉖v98 标签→实时台号（调度分配后覆盖快照"已叫"，无需重开弹层）
    for (final q in mine) {
      final s0 = q["state"]?.toString() ?? "";
      if (!["排队", "下发中", "已下发", "到站"].contains(s0)) continue;
      final from = (q["fromLoc"] ?? "").toString().toUpperCase(),
          stn = (q["station"] ?? "").toString().toUpperCase();
      final qc = (q["code"] ?? "").toString().toUpperCase();
      if (qc.isNotEmpty && stn.isNotEmpty) ls[qc] = stn;
      if (from.isEmpty) continue;
      final txt = agvCoarse(q); // ㉖v91 统一粗粒度（排队/在途/已到站）
      if (stn.isNotEmpty) m2["$from|$stn"] = txt;
      if (!m2.containsKey("$from|已叫")) m2["$from|已叫"] = txt;
    }
    // ㉖v209 脏检查：把本轮结果算成"界面可见摘要"与现值比对，没变就一个像素都不重绘。
    // 比对口径=队列摘要串 + 配送状态表 + 实时台号增量 + 调度模式（全部是界面真正消费的内容）。
    final newLive = {..._liveStn, ...ls}; // 台号只进不出：出队后 chip 仍显示最后已知台号
    final qSig = mine
        .map((q) =>
            "${q["id"] ?? ""}|${q["state"] ?? ""}|${q["stage"] ?? ""}|${q["station"] ?? ""}|${q["rush"] == true ? 1 : 0}|${q["_aged"] == true ? 1 : 0}") // ㉖v316 升急标记入摘要，翻转即重绘
        .join(";"); // ㉖v209 stage 必入摘要：agvCoarse 优先按 stage 归并，漏比会出现"变了但不重绘"
    final newMode = r["mode"]?.toString() ?? "dry";
    final changed = qSig != _queueSig ||
        newMode != _queueMode ||
        !_sameStrMap(m2, _agvStat) ||
        !_sameStrMap(newLive, _liveStn);
    _queueItems = mine;
    _queueSig = qSig;
    _agvStat = m2;
    _liveStn = newLive;
    _queueMode = newMode;
    if (changed && mounted) _agvTick.value++; // 只重绘 AGV 监听区，不整页 setState
  }

  /// ㉖v209 字符串表比对（局部刷新脏检查用；量小，逐键比即可）
  static bool _sameStrMap(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }

  /// 队列管理面板：按项状态糅合 RCS 任务同款操作——排队=置顶/取消，失败=取消（重叫即再入队），
  /// 下发中/已下发=撤销任务（服务器先撤 WMAS，未叉出才撤得掉），到站=提示扫码清台；整单清空与关闭移底部拇指区
  void _showQueueSheet() {
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (mctx) =>
            SafeArea(child: StatefulBuilder(builder: (mctx, setSt) {
              Future<void> _reload() async {
                await _loadQueue();
                if (mctx.mounted)
                  setSt(() {}); // ㉖ 弹层独立 context：外层 setState 不会重建它，操作后必须手动刷新
              }

              Future<void> _doPrio(Map q) async {
                final off = (q["prio"] ?? 0) != 0;
                final r =
                    await AuthApi.agvQueuePrio(q["code"].toString(), off: off);
                if (!mctx.mounted) return;
                widget.toast(
                    r["ok"] == true ? r["msg"].toString() : "失败：${r["msg"]}",
                    err: r["ok"] != true);
                await _reload();
              }

              Future<void> _doCancel(Map q, {bool task = false}) async {
                final yes = await showDialog<bool>(
                    context: mctx,
                    builder: (c2) => AlertDialog(
                            title: Text(task ? "撤销 AGV 任务" : "取消排队"),
                            content: Text(task
                                ? "${q["code"]} 已下发给 AGV。撤销会先请求 WMAS 停单：车还没叉货则撤销成功、任务取消；已叉出会被拒绝（货不能悬半路）。确认撤销？"
                                : "取消 ${q["code"]} 的排队任务？"),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(c2, false),
                                  child: const Text("返回")),
                              FilledButton(
                                  style: FilledButton.styleFrom(
                                      backgroundColor: Colors.red),
                                  onPressed: () => Navigator.pop(c2, true),
                                  child: const Text("确定"))
                            ]));
                if (yes != true) return;
                final r = await AuthApi.agvQueueCancel([q["code"].toString()]);
                if (!mctx.mounted) return;
                widget.toast(
                    r["ok"] == true
                        ? (r["msg"].toString().isEmpty
                            ? "已取消"
                            : r["msg"].toString())
                        : "取消失败：${r["msg"]}",
                    err: r["ok"] != true);
                await _reload();
              }

              Future<void> _clearAll() async {
                final yes = await showDialog<bool>(
                    context: mctx,
                    builder: (c2) => AlertDialog(
                          title: const Text("清空本单队列"),
                          content: const Text(
                              "未下发的直接取消；已下发的逐条向 AGV 系统申请撤单（车还没叉货则撤成功，已叉出会保留并告知原因）。确认？"),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(c2, false),
                                child: const Text("取消")),
                            FilledButton(
                                style: FilledButton.styleFrom(
                                    backgroundColor: Colors.red),
                                onPressed: () => Navigator.pop(c2, true),
                                child: const Text("清空"))
                          ],
                        ));
                if (yes != true || !mctx.mounted) return;
                final r = await AuthApi.agvQueueCancel(const [],
                    reqId: _r["id"].toString());
                if (!mctx.mounted) return;
                // ㉖v72 有内容必提示；全部撤净才关窗，有被拒/到站项留在弹层让用户看见并逐条处置
                final msg = (r["msg"] ?? "").toString();
                if (r["ok"] != true) {
                  widget.toast("清空失败：${r["msg"] ?? ""}");
                  return;
                }
                if (msg.isNotEmpty) widget.toast(msg, err: false);
                final denied = List.from(r["denied"] ?? []);
                if (denied.isEmpty && (r["atStation"] ?? 0) == 0) {
                  if (mctx.mounted) Navigator.pop(mctx);
                } else {
                  await _reload();
                }
              }

              final canCtl = Auth.can("agv_control");
              return Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                    child: Row(children: [
                      const Expanded(
                          child: Text("AGV 排队队列",
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 16))),
                      Text(_queueItems.isEmpty ? "" : "共${_queueItems.length}项",
                          style: const TextStyle(
                              fontSize: 12, color: Colors.blueGrey)),
                    ])),
                Flexible(
                    child: ListView(
                        padding: const EdgeInsets.only(bottom: 4),
                        children: [
                      for (final q in _queueItems)
                        ListTile(
                          dense: true,
                          leading: CircleAvatar(
                              radius: 15,
                              backgroundColor: switch (q["state"]?.toString()) {
                                "排队" => const Color(0xFFE3F2FD),
                                "下发中" => const Color(0xFFFFF3E0),
                                "已下发" => const Color(0xFFFFF3E0),
                                "到站" => const Color(0xFFE8F5E9),
                                _ => const Color(0xFFFAFAFA)
                              },
                              child: Text(
                                  switch (q["state"]?.toString()) {
                                    "排队" => "排",
                                    "下发中" => "运",
                                    "已下发" => "运",
                                    "到站" => "达",
                                    _ => "其"
                                  },
                                  style: const TextStyle(fontSize: 12))),
                          title: Text(
                              "${(q["prio"] ?? 0) != 0 ? "📌 " : ""}${q["rush"] == true ? "🔥 " : ""}${q["_aged"] == true ? "⏳升急 " : ""}${q["code"]}  ${q["fromLoc"]}${(q["station"] ?? "").toString().isNotEmpty ? " → ${q["station"]}" : ((q["plan"] ?? "").toString().isNotEmpty ? " → ${q["plan"]}（计划）" : "")}",
                              style: const TextStyle(
                                  fontSize: 12, fontFamily: "monospace")),
                          subtitle: Text(
                              "${q["state"]}${(q["err"] ?? "").toString().isNotEmpty ? " · ${q["err"]}" : ""}${(q["palletType"] ?? "").toString().isNotEmpty ? " · ${q["palletType"]}" : ""}${q["state"] == "到站" ? " · 已到站台，请扫码发料/入库清台" : ""}${((q["trace"] is List && (q["trace"] as List).isNotEmpty) ? "\n🧭 ${(q["trace"] as List).last}" : "")}",
                              style: TextStyle(
                                  fontSize: 11,
                                  color:
                                      q["state"] == "到站" ? Colors.teal : null)),
                          trailing: !canCtl
                              ? null
                              : Wrap(spacing: 2, children: [
                                  if (q["state"] == "排队")
                                    TextButton(
                                        style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8),
                                            visualDensity:
                                                VisualDensity.compact,
                                            minimumSize: Size.zero),
                                        onPressed: () => _doPrio(q),
                                        child: Text(
                                            (q["prio"] ?? 0) != 0
                                                ? "取消置顶"
                                                : "置顶",
                                            style: const TextStyle(
                                                fontSize: 12,
                                                color: Color(0xFF515BD4)))),
                                  if (q["state"] == "排队" || q["state"] == "失败")
                                    TextButton(
                                        style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8),
                                            visualDensity:
                                                VisualDensity.compact,
                                            foregroundColor: Colors.red),
                                        onPressed: () => _doCancel(q),
                                        child: const Text("取消",
                                            style: TextStyle(fontSize: 12))),
                                  if (q["state"] == "下发中" ||
                                      q["state"] == "已下发")
                                    TextButton(
                                        style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8),
                                            visualDensity:
                                                VisualDensity.compact,
                                            foregroundColor:
                                                Colors.red.shade800),
                                        onPressed: () =>
                                            _doCancel(q, task: true),
                                        child: const Text("撤销任务",
                                            style: TextStyle(fontSize: 12))),
                                ]),
                        ),
                      if (_queueItems.isEmpty)
                        const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(
                                child: Text("本单暂无队列（点行内「一键叫车」入队）",
                                    style: TextStyle(color: Colors.grey)))),
                    ])),
                Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: Row(children: [
                      if (canCtl)
                        Expanded(
                            child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.red.shade700,
                                    side:
                                        BorderSide(color: Colors.red.shade200),
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12)),
                                onPressed:
                                    _queueItems.isEmpty ? null : _clearAll,
                                icon: const Icon(Icons.delete_sweep_outlined,
                                    size: 18),
                                label: const Text("清空本单"))),
                      if (canCtl) const SizedBox(width: 10),
                      Expanded(
                          child: FilledButton(
                              style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF515BD4),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12)),
                              onPressed: () => Navigator.pop(mctx),
                              child: const Text("关闭"))),
                    ])),
              ]);
            })));
  }

  /// 一键叫车：本行全部货架框入服务器队列，自动分配空闲站台排队下发
  Future<void> _queueAll(Map item, List<Map> boxes) async {
    final agvMap = <String>{
      for (final e in List<Map>.from(item["agvCalled"] ?? []))
        e["c"]?.toString().toUpperCase() ?? ""
    };
    final issuedSet = _issuedCodesOf(item).map((e) => e.toUpperCase()).toSet();
    final its = <Map>[];
    for (final b in boxes) {
      final l = b["l"]?.toString() ?? "";
      if (!l.startsWith('NB02-') || l.contains('-CK-')) continue;
      final cs = List<String>.from(
          (b["codes"] as List? ?? const []).map((e) => e.toString()));
      if (cs.isEmpty || cs.any((c) => issuedSet.contains(c.toUpperCase())))
        continue;
      if (cs.any((c) => agvMap.contains(c.toUpperCase()))) continue;
      its.add({
        "code": cs.first,
        "fromLoc": l,
        "palletType": b["f"]?.toString() ?? "",
        "partNo": item["partNo"]?.toString() ?? ""
      });
    }
    if (its.isEmpty) {
      // ㉖v268 静默过滤改明确提示（11-25 现场：同框被两单推荐，别单叫走到站后本单点了没反应）：
      // 候选被「已到站(-CK-)/已叫过/已发料」三重过滤后为空时，讲清框的去向而不是干说一句"没有可叫车的框"。
      final held = List<Map>.from(
          ((item["suggest"] as Map?)?["heldByOthers"] as List?) ?? const []);
      final atStn = boxes
          .where((b) => (b["l"]?.toString().contains('-CK-') ?? false))
          .map((b) =>
              "${(List<String>.from((b["codes"] as List? ?? const []).map((e) => e.toString()))).join('/')} 已在 ${b["l"]} 台上")
          .toList();
      final msg = <String>[
        if (atStn.isNotEmpty) "建议框${atStn.join('、')}——台面上的框 AGV 叉不走，请直接扫码发料",
        if (held.isNotEmpty)
          "另有 ${held.length} 框被其他单叫走：${held.take(3).map((h) => "${h["c"]}→${h["byReq"]}${h["onStn"] == true ? "(已到站${h["l"]})" : "(在途)"}").join('、')}",
        if (atStn.isEmpty && held.isEmpty) "没有可叫车的货架框（已叫过的请点标签看状态）",
      ].join("\n");
      widget.toast(msg, err: false);
      return;
    }
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text("一键叫车"),
              content: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                        "将 ${its.length} 框加入AGV队列？\n系统自动分配空闲站台，台满自动排队，空了就下发。\n当前模式：${_queueMode == "live" ? "⚠️ 真实下发（入队后会真的叫AGV）" : "演算（只排计划不下发）"}"),
                    // ㉖v82 严重超发显式确认：红字列出多搬件数，防"为补109件白搬2400大筐"
                    if (((item["suggest"] as Map?)?["severeOver"]) == true)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                              "⛔ 注意严重超发：本轮整筐合计 ${_fmtInvNum(((item["suggest"] as Map?)?["total"] as num?)?.toDouble() ?? 0)} 件，超出需求 ${_fmtInvNum(((item["suggest"] as Map?)?["over"] as num?)?.toDouble() ?? 0)} 件——叫车后要么白搬大筐，要么人工拆框。确定还要叫吗？",
                              style: const TextStyle(
                                  color: Color(0xFFC62828),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12))),
                  ]),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text("取消")),
                FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor:
                            ((item["suggest"] as Map?)?["severeOver"]) == true
                                ? const Color(0xFFC62828)
                                : null),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text("加入队列"))
              ],
            ));
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    final r = await AuthApi.agvQueueEnqueue(
        reqId: _r["id"].toString(), reqNo: _r["no"].toString(), items: its);
    if (!mounted) return;
    setState(() => _busy = false);
    widget.toast(r["ok"] == true ? r["msg"].toString() : "排队失败：${r["msg"]}",
        err: r["ok"] != true);
    await _loadQueue();
  }

  @override
  void initState() {
    super.initState();
    _r = Map.from(widget.rq);
    _rev = (_r["rev"] as num?)?.toInt() ?? 0; // ㉖v208 记住打开时的版本（旧服务器无字段=0，行为同旧版）
    final tl = _r["toLoc"];
    if (tl is Map)
      _to = tl.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ""));
    if ((_to["LOC_CODE"] ?? "").isEmpty) _to = {};
    // ㉜v324 服务端自动解析失败时留的建议码：预填输入框，仓管核对后一键「设定」（仍走 MES 校验）
    final _alSug = _r["autoLoc"]?.toString() ?? "";
    if (_to.isEmpty && _alSug.isNotEmpty) _locCtrl.text = _alSug;
    if (_to.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _to.isEmpty) _locFocus.requestFocus();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _to.isNotEmpty) _scanFocus.requestFocus();
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAgvStat());
    _scheduleAgvTick(); // ㉖v209 间隔=kPdaAgvRefSec（服务器参数，默认8秒），每轮重读，运维改值经心跳同步后自动生效
  }

  /// ㉖v209 AGV 自排链定时器：不用 Timer.periodic 固定周期——每轮跑完按当前 kPdaAgvRefSec 重排下一次，
  /// 心跳把服务器改的新间隔同步进来后，下一轮即用新节奏；配合 _loadAgvStat 重入锁防慢网叠拉。
  void _scheduleAgvTick() {
    _agvTimer?.cancel();
    if (!mounted) return;
    _agvTimer = Timer(Duration(seconds: kPdaAgvRefSec), () async {
      await _loadAgvStat();
      await _syncReqIfChanged(); // ㉖v248 多仓管协同：单据本体搭车自动同步（见下）
      _scheduleAgvTick();
    });
  }

  /// ㉖v248 多仓管协同备料·单据搭车同步（用户实锤：两人同备一单，同事扫码发走的框必须
  /// 关页面重进才看得到）：AGV 定时链每轮顺带 reqOne 比对服务器版本号 rev——没变=绝大多数轮次，
  /// 零重绘；rev 前进=他人已扫码/跳过/标备齐等，拉回整单 setState 即时反映（他人框变绿、
  /// 行计数、"已发 n 框·已转"、状态徽章全自动更新）。只挂定时器链不掺扫码直调链，发料节奏零拖累。
  /// 防竞态三则：①拿回 rev < 本地 = 自己动作落库前发出的陈旧包，丢弃不回退显示（下轮追平）；
  /// ②自己每个动作成功后 _rev 已同步抬升，正常轮次 rev 相等不误刷；③重入锁防慢网叠拉。
  /// 目标行被他人处理时人性化点名：选中行被删/被跳过 → 取消选中并提示重选，防继续往消失的行扫码。
  bool _reqSyncing = false;
  Future<void> _syncReqIfChanged() async {
    if (_reqSyncing || !mounted) return;
    _reqSyncing = true;
    try {
      final j = await AuthApi.reqOne(_r["id"].toString());
      if (!mounted || j["ok"] != true || j["req"] is! Map) return;
      final fresh = Map<String, dynamic>.from(j["req"] as Map);
      final sRev = (fresh["rev"] as num?)?.toInt() ?? 0;
      if (sRev <= _rev) return; // 无变化(相等)或陈旧包(更小)：丢弃
      final oldSt = _r["status"].toString();
      final myPart = _issuePart;
      setState(() {
        _r = fresh;
        _rev = sRev;
      });
      // 状态被同事推进：点名一句（发料中的人最怕不知道单子已经不是自己在推）
      const stTxt = {
        'pending': '待接单',
        'accepted': '备料中',
        'ready': '待签收', // ㉖v296 与徽章/页签统一叫法
        'done': '已签收',
        'cancelled': '已取消',
        'rejected': '已拒单'
      };
      final newSt = _r["status"].toString();
      if (newSt != oldSt)
        widget.toast("同事已操作，本单状态更新为「${stTxt[newSt] ?? newSt}」", err: false);
      // 选中目标行被他人删除/跳过 → 取消选中并提示重选
      if (myPart != null && myPart.isNotEmpty) {
        final rows = List<Map>.from(_r["items"] ?? []);
        final row = rows.firstWhere((e) => e["partNo"] == myPart,
            orElse: () => const {});
        if (row.isEmpty || row["skipped"] == true) {
          setState(() => _issuePart = null);
          widget.toast(
              row.isEmpty
                  ? "发料目标行 $myPart 已被同事删除，请重新选择"
                  : "发料目标行 $myPart 已被同事标记无货，请重新选择",
              err: false);
        }
      }
    } finally {
      _reqSyncing = false;
    }
  }

  @override
  void dispose() {
    _scanCtrl.dispose();
    _scanFocus.dispose();
    _locCtrl.dispose();
    _locFocus.dispose();
    _agvTimer?.cancel();
    _agvTick.dispose(); // ㉖v209 释放局部刷新信号
    super.dispose();
  }

  Future<void> _act(String action, [Map? body]) async {
    if (_busy) return;
    setState(() => _busy = true);
    // ㉖v208 乐观并发：动作统一带上记住的版本号 baseRev，服务器比对一致才执行（旧服务器忽略该字段，零影响）
    final res = await AuthApi.reqAction(
        _r["id"].toString(), action, {...?body, "baseRev": _rev});
    if (!mounted) return;
    setState(() => _busy = false);
    if (res["ok"] == true) {
      setState(() {
        _r = Map.from(res["req"]);
        _rev = (_r["rev"] as num?)?.toInt() ?? _rev; // 记住新版本，下个动作为基准
        _staleWarn = false; // 本弹层已成功操作=已见最新，红条撤下
      });
      widget.toast("操作成功：${_r["statusText"]}", err: false);
      // ㉖v235 服务器软警示（接单时"同一需求更早单在处理中，建议取消本单免空转"等）
      final _w = (res["warn"] ?? "").toString();
      if (_w.isNotEmpty) widget.toast(_w);
      // ㉖v209 提交后即时拉一次：接单/叫车等动作正改变AGV显示内容，等下一轮定时(默认8秒)太慢；
      // 不 await 不拖操作回执，重入锁自动合并并发轮
      unawaited(_loadAgvStat());
    } else if (res["_status"] == 409 && res["code"] == "stale") {
      // ㉖v208 硬拦模式（reqConcOn=1）：他人先改过本单，本条未落库——刷新最新+头部红条点名
      setState(() {
        if (res["req"] is Map) _r = Map.from(res["req"] as Map);
        _rev = (_r["rev"] as num?)?.toInt() ?? _rev;
        _staleWarn = true;
      });
      widget.toast("⚡${res["msg"] ?? "单据已被他人修改"}——本条未生效，请核对后重新操作");
    } else {
      widget.toast((res["msg"] ?? "操作失败").toString());
    }
  }

  /// ㉖v208 红条文案：把服务器回带的 lastAct（谁/何时/哪个动作码）翻成中文点名句
  String _staleWhoText() {
    final la = _r["lastAct"];
    final who = la is Map
        ? "${la["name"] ?? la["by"] ?? "他人"} · ${_actCn[la["act"]?.toString() ?? ""] ?? "操作"} · ${reqTimeLocal(la["at"])}"
        : "他人刚刚操作过";
    return "⚡这张单刚被 $who 改过，下方已是最新，请核对后再操作";
  }

  /// ㉖v98 关闭订单：已扫未转的框全部退回货架（服务器复用撤扫回滚+返架联动），未处理行自动跳过，单转"已关闭"
  Future<void> _closeOrder() async {
    final items = List<Map>.from(_r["items"] ?? []);
    final backBoxes =
        items.fold<int>(0, (s, i) => s + List.from(i["issued"] ?? []).length);
    final backQty = items.fold<double>(0, (s, i) => s + _issuedQtyOf(i));
    final yes = await showDialog<bool>(
        context: context,
        builder: (dctx) => AlertDialog(
              icon: const Icon(Icons.factory_outlined,
                  color: Color(0xFF6D4C41), size: 34),
              title: const Text("关闭订单"),
              content: Text(backBoxes > 0
                  ? "本单已扫 $backBoxes 框（${_fmtInvNum(backQty)} 件）尚未转 MES。\n\n关闭后这些框将：\n① 账面退回原货位（在架可再领）\n② 实物若已搬到站台，自动发起返架叫车送回货架\n\n未发的零件行自动记为跳过，整单转「已关闭」。确认？"
                  : "本单没有已扫未转的框。关闭后未处理的零件行将记为跳过，整单转「已关闭」。确认？"),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dctx, false),
                    child: const Text("取消")),
                FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF6D4C41)),
                    onPressed: () => Navigator.pop(dctx, true),
                    child: const Text("确认关闭"))
              ],
            ));
    if (yes == true) await _act("close");
  }

  /// 已发件数（兼容旧格式：纯字符串标签按0件计，仅提示不再自动满）
  double _issuedQtyOf(Map item) {
    double s = 0;
    for (final x in List.from(item["issued"] ?? [])) {
      if (x is Map) s += (x["q"] as num?)?.toDouble() ?? 0;
    }
    return s;
  }

  List<String> _issuedCodesOf(Map item) {
    return List.from(item["issued"] ?? [])
        .map((x) => x is Map ? (x["c"]?.toString() ?? "") : x.toString())
        .toList();
  }

  /// 建议框点击：有车辆控制权限且NB02货架位 → 弹叫AGV出库窗；无权限/地面/其他 → 复制标签去扫码
  void _onSuggestTap(
      String code, String loc, String ftype, String partNo) async {
    if (loc.startsWith('NB02-') &&
        !loc.contains('-CK-') &&
        Auth.can("agv_control")) {
      final stn = await showDialog<String>(
          context: context,
          builder: (_) => AgvCallDialog(
              fromLoc: loc,
              containerType: ftype,
              label: code,
              toast: widget.toast));
      if (stn == null || !mounted) return;
      final res = await AuthApi.reqAction(_r["id"].toString(), "agv", {
        "partNo": partNo,
        "barcode": code,
        "station": stn,
        "baseRev": _rev
      }); // ㉖v208 带版本：他人刚改过→409不盖单
      if (!mounted) return;
      if (res["ok"] == true) {
        setState(() {
          _r = Map.from(res["req"]);
          _rev = (_r["rev"] as num?)?.toInt() ?? _rev;
        });
        unawaited(_loadAgvStat()); // ㉖v209 叫车后即时拉：新入队框马上进队列条/芯片，不等定时轮
      } else if (res["_status"] == 409 && res["code"] == "stale") {
        // ㉖v208 他人并发修改：登记未生效——刷新+红条点名，核对后重新叫车
        setState(() {
          if (res["req"] is Map) _r = Map.from(res["req"] as Map);
          _rev = (_r["rev"] as num?)?.toInt() ?? _rev;
          _staleWarn = true;
        });
        widget.toast("⚡${res["msg"]}——叫车登记未生效，请核对后重新叫车");
      } else
        widget.toast("已叫车，但登记失败：${res["msg"]}"); // 不影响AGV任务本身
      return;
    }
    Clipboard.setData(ClipboardData(text: code));
    widget.toast("已复制 $code，拿去扫码发料", err: false);
  }

  /// ㉖v98 建议区空态自助排障：强制与电脑账本对齐（绕 20 秒节流）→ 重取本单刷新建议
  Future<void> _resyncLedger() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final pr = await ledgerPullMerge(force: true);
      // ㉖v98 改用单张全量接口（reqList 已 lite 化无 suggest，用它刷新会让建议区变空）
      final r = await AuthApi.reqOne(_r["id"].toString());
      Map? hit;
      if (r["ok"] == true && r["req"] is Map) hit = Map.from(r["req"] as Map);
      if (!mounted) return;
      final h = hit;
      if (h != null)
        setState(() {
          _r = Map.from(h);
          _rev =
              (_r["rev"] as num?)?.toInt() ?? _rev; // ㉖v208 手动重同步=见到最新，版本基准随之更新
        });
      widget.toast(
          pr["ok"] == true
              ? "账本已重新同步（${pr["total"] ?? "?"} 行），建议已刷新"
              : "同步失败：${pr["msg"] ?? "网络异常"}",
          err: pr["ok"] != true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 取货建议（服务器 reqView 每行附 suggest：boxes=框级[同托多码合并]，flatBoxes=标签级供逐码复制）
  Widget _buildSuggest(Map item, bool finished) {
    if (finished) return const SizedBox.shrink();
    final sg = item["suggest"];
    if (sg is! Map) return const SizedBox.shrink();
    final boxes = List<Map>.from(sg["boxes"] ?? []);
    final flat = List<Map>.from(
        sg["flatBoxes"] ?? sg["boxes"] ?? []); // 兼容旧服务器：无 flatBoxes 时退回标签级
    final total = (sg["total"] as num?)?.toDouble() ?? 0;
    final over =
        (sg["over"] as num?)?.toDouble() ?? 0; // ㉖v69 整框发料超发件数（多备件，剩余可返架）
    final inStock = (sg["inStock"] as num?)?.toInt() ?? 0;
    final noInfo = (sg["noInfoQty"] as num?)?.toInt() ?? 0;
    // ㉖v79c 发齐（剩余需求≤0）：服务器返回done标记，显示完成态不再列框（旧版发满还挂着建议框，照着叫就超发）
    if (sg["done"] == true) {
      // ㉖v92b 已发齐但"已叫车未扫码"的框继续显示可扫：框已应本单叫车在途/到站，藏码会逼仓管走直调拆单（10/24复盘）
      final pend = List<Map>.from(sg["calledPending"] ?? []);
      // ㉖v98 剩余未拣框不再隐藏（用户拍板：扫了大框后，早批框要可见可扫，仓管决定是否超发一起拣）
      final left = List<Map>.from(sg["leftBoxes"] ?? []);
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              // ㉖v82 修显示bug：done时total/need均=0，原样打出"已发齐 0 件"——应显示真实已发件数
              pend.isEmpty
                  ? (left.isEmpty
                      ? "✅ 该行已发齐 ${_fmtInvNum(_issuedQtyOf(item))} 件——无需再叫车，点「转MES出库」收尾"
                      : "✅ 该行已发齐 ${_fmtInvNum(_issuedQtyOf(item))} 件 · 还有 ${left.length} 个建议框未扫（如下：可继续扫=连这框一起发，弹确认；不扫则留待下次）")
                  : "✅ 该行已发齐 ${_fmtInvNum(_issuedQtyOf(item))} 件，但还有 ${pend.length} 个已叫车标签未扫码",
              style: TextStyle(
                  fontSize: 11,
                  color: pend.isEmpty
                      ? const Color(0xFF2E7D32)
                      : const Color(0xFFE65100),
                  fontWeight: FontWeight.w600)),
          if (pend.isNotEmpty) ...[
            const Padding(
                padding: EdgeInsets.only(top: 2, bottom: 3),
                child: Text(
                    "🚗 框已在途/到站：点标签选中本行并复制去扫码（计入本单，多发部分转单确认窗可取消勾选→自动撤扫返架）",
                    style:
                        TextStyle(fontSize: 10.5, color: Color(0xFFE65100)))),
            Wrap(
                spacing: 6,
                runSpacing: 4,
                children: pend.map<Widget>((b) {
                  final c0 = b["c"]?.toString().toUpperCase() ?? "";
                  if (c0.isEmpty) return const SizedBox.shrink();
                  return InkWell(
                      onTap: () {
                        setState(() => _issuePart = item["partNo"].toString());
                        Clipboard.setData(ClipboardData(text: c0));
                        widget.toast("已选中本行并复制 ${c0}，扫码枪直接扫标签也行", err: false);
                      },
                      child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                              color: const Color(0xFFFFF3E0),
                              borderRadius: BorderRadius.circular(6),
                              border:
                                  Border.all(color: const Color(0xFFFFB74D))),
                          child: Text(
                              "${c0}×${_fmtInvNum((b["q"] as num?)?.toDouble() ?? 0)} ${(b["l"] ?? "").toString().replaceAll('NB02-', '')}",
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontFamily: "monospace",
                                  color: Color(0xFFE65100),
                                  fontWeight: FontWeight.w700))));
                }).toList()),
          ],
          // ㉖v98 剩余未拣框不再隐藏（用户拍板：扫了大框后，早批框要可见可扫，仓管决定是否超发一起拣）
          if (left
              .where((b) => !pend.any((p2) =>
                  (p2["c"]?.toString().toUpperCase() ?? "") ==
                  (b["c"]?.toString().toUpperCase() ?? "")))
              .isNotEmpty) ...[
            const Padding(
                padding: EdgeInsets.only(top: 4, bottom: 3),
                child: Text("📦 本行建议框未扫（可继续扫发=超发一起出，弹确认；不扫则留待下次领用）",
                    style:
                        TextStyle(fontSize: 10.5, color: Color(0xFF607D8B)))),
            Wrap(
                spacing: 6,
                runSpacing: 4,
                children: left
                    .where((b) => !pend.any((p2) =>
                        (p2["c"]?.toString().toUpperCase() ?? "") ==
                        (b["c"]?.toString().toUpperCase() ?? "")))
                    .map<Widget>((b) {
                  final c0 = b["c"]?.toString().toUpperCase() ?? "";
                  if (c0.isEmpty) return const SizedBox.shrink();
                  final lot = (b["b"]?.toString() ?? "").split(" ").first;
                  return InkWell(
                      onTap: () {
                        setState(() => _issuePart = item["partNo"].toString());
                        Clipboard.setData(ClipboardData(text: c0));
                        widget.toast("已选中本行并复制 $c0（扫码后按提示确认超发）", err: false);
                      },
                      child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                              color: const Color(0xFFECEFF1),
                              borderRadius: BorderRadius.circular(6),
                              border:
                                  Border.all(color: const Color(0xFFB0BEC5))),
                          child: Text(
                              "${c0}×${_fmtInvNum((b["q"] as num?)?.toDouble() ?? 0)} ${(b["l"] ?? "").toString().replaceAll('NB02-', '')}${lot.isNotEmpty ? " 批$lot" : ""}",
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontFamily: "monospace",
                                  color: Color(0xFF546E7A),
                                  fontWeight: FontWeight.w600))));
                }).toList()),
          ],
        ]),
      );
    }
    if (flat.isEmpty) {
      // ㉖v98 文案修复（10/29 用户反馈）：刚扫出的框已被拣下账本，inStock=0 时旧文案"可能未同步或无货"
      // 让仓管误以为"系统把刚 FIFO 建议扫掉的框弄丢了"——区分"已扫出后清空"与"从未有货"两种场景
      final got = _issuedQtyOf(item);
      final need = (item["qty"] as num?)?.toDouble() ?? 0;
      final afterScan = got > 0 && need - got > 1e-9;
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              inStock == 0
                  ? (noInfo > 0
                      ? "⚠ 账本有 $noInfo 框但缺物料信息，PDA「位置登记」批量补齐后可出建议"
                      : (afterScan
                          ? "⚠ 已扫出 ${_fmtInvNum(got)} 件（所扫框已正常拣下账本），账本里该零件没有其他在架框了，还差 ${_fmtInvNum(need - got)} 件——实物未入账的框不能扫发（严格先进先出：只能扫本单建议框），请走「位置登记」入账或点「转单短装」/「无货跳过」收尾"
                          : "⚠ 同步账本中没有该零件的在架框（可能未同步或无货，可跳过）"))
                  : "⚠ 账本有 ${inStock + noInfo} 框但都缺件数信息，建议先补齐",
              style: const TextStyle(fontSize: 11, color: Colors.deepOrange)),
          if (inStock == 0 && noInfo == 0)
            TextButton.icon(
                style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF00897B)),
                onPressed: _busy ? null : _resyncLedger,
                icon: const Icon(Icons.sync, size: 15),
                label:
                    const Text("重新同步账本再查一次", style: TextStyle(fontSize: 11))),
        ]),
      );
    }
    final canCtl = Auth.can("agv_control"); // 叫车是车辆控制权限：物料员只见建议不露叫车按钮
    // ㉖v98c 建议框展示序=先进先出（10/29 用户拍板：新批在前只是动线参考，清单仍按批次早→晚排；
    // 重点是发齐后剩余建议框继续显示可扫，由服务器盖章集保障）；黄窗豁免建议集内框保留=先扫新框不被打扰
    // ㉖v82 严重超发警告：整筐最小方案也超发过需求本身（如补109件却要叫2400大筐）——红字劝退，建议改小批凑单或留待下次
    final severeOver = sg["severeOver"] == true;
    // 同货位标签总数（>1 即同托多码），用于 chip 上标注"同托多码"
    final perBoxCodes = <String, int>{};
    for (final b in boxes) {
      final lk = b["l"]?.toString() ?? "";
      perBoxCodes[lk] =
          (perBoxCodes[lk] ?? 0) + ((b["codes"] as List?)?.length ?? 1);
    }
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
          color: const Color(0xFFF0F4FF),
          borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text(
                  "💡 取货建议（FIFO）：在架 $inStock 框，还差 ${_fmtInvNum((sg["left"] as num?)?.toDouble() ?? (sg["need"] as num?)?.toDouble() ?? 0)} 件，本轮建议 ${boxes.length} 框 ≈ ${_fmtInvNum(total)} 件${over > 0 ? "（含超发 ${_fmtInvNum(over)} 件，整框发料余料可返架）" : ""} · ${canCtl ? '点标签单独叫车' : '点标签复制'}",
                  style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF3949AB),
                      fontWeight: FontWeight.w600))),
          if (canCtl &&
              boxes.any((b) =>
                  (b["l"]?.toString().startsWith('NB02-') ?? false) &&
                  (b["l"]?.toString().contains('-CK-') ?? true) == false))
            TextButton(
                style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact),
                onPressed: _busy ? null : () => _queueAll(item, boxes),
                child: const Text("一键叫车",
                    style:
                        TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
        ]),
        // ㉖v269 货在一楼来料区：讲清"现状 + 下一步找谁"，物料员不再对着建议干等。
        // 三态（取证抓出首版文案与 v118 兜底自相矛盾）：①建议里就是楼下框=全厂只有楼下有货，
        //   走人工直拣兜底，此时不能说"暂无可发框"；②建议有二楼框=这批楼下的不在其中；③建议空=催转入。
        if (((sg["recvHold"] as Map?)?["boxes"] as num? ?? 0) > 0)
          Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                  "🏜 该零件有 ${(sg["recvHold"] as Map)["boxes"]} 框（${_fmtInvNum(((sg["recvHold"] as Map)["qty"] as num?)?.toDouble() ?? 0)} 件）还在一楼来料区"
                  "${((sg["recvHold"] as Map)["slotsTip"] ?? "").toString().isNotEmpty ? "（${(sg["recvHold"] as Map)["slotsTip"]}）" : ""}"
                  "——AGV 货架拣不到它，需仓管扫码转入二楼后才能正常发料。\n"
                  "${boxes.any((x) => (x["l"]?.toString().startsWith('NB04-') ?? false)) ? "二楼暂无此料，上面建议的就是一楼这几框：请仓管到楼下人工直拣发出（不用等转入）。" : boxes.isEmpty ? "本单暂无可发框，请联系仓管优先转入这批货；急用可请仓管从一楼人工直拣。" : "上面建议的框不含这批，转入后可发数量会增加。"}",
                  style: const TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFFE65100),
                      fontWeight: FontWeight.w600))),
        // ㉖v268 被别单叫走的框：事前可见（同框被两单推荐时，仓管点叫车前就知道它已被占用/已到站）
        if (((sg["heldByOthers"] as List?) ?? const []).isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                  "🚚 另有 ${((sg["heldByOthers"] as List?) ?? const []).length} 框已被其他单叫走：" +
                      List<Map>.from(sg["heldByOthers"] as List)
                          .take(3)
                          .map((h) =>
                              "${h["c"]}→${h["byReq"]}${h["onStn"] == true ? "（已到站 ${h["l"]}，该单扫码发料）" : "（在途）"}")
                          .join("、") +
                      "——这些框不在本单建议内，别重复叫车",
                  style: const TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFFEF6C00),
                      fontWeight: FontWeight.w600))),
        // ㉖v82 严重超发警告行：整筐最小方案超发仍大于需求本身（如补109件却只能叫2400大筐）
        if (severeOver)
          Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                  "⛔ 严重超发：只差 ${_fmtInvNum((sg["left"] as num?)?.toDouble() ?? (total - over))} 件，最小整筐却要 ${_fmtInvNum(total)} 件，白搬 ${_fmtInvNum(over)} 件！\n建议：等凑更大单再叫／改叫地面小框／人工拆框发料，别为小尾巴搬大筐",
                  style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFFC62828),
                      fontWeight: FontWeight.w700))),
        // ㉖v96 行内队列条删除：多零件行时每行重复显示同一条统计（10/25 用户"太重复"），改整单顶部常驻一条
        const SizedBox(height: 4),
        // ㉖v209 AGV 芯片局部刷新：只在 _agvTick（AGV数据真变化）时重绘本 Wrap，整页其他重绘不牵动它
        ValueListenableBuilder<int>(
            valueListenable: _agvTick,
            builder: (bc2, _, __) => Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final b in flat)
                    Builder(builder: (bc) {
                      final code = b["c"]?.toString() ?? "";
                      final loc = b["l"]?.toString() ?? "";
                      final lot = (b["b"]?.toString() ?? "").split(" ").first;
                      final qv = (b["q"] as num?)?.toDouble() ?? 0;
                      final multi = (perBoxCodes[loc] ?? 1) > 1;
                      final agv = (b["agv"] ?? "").toString();
                      // ㉖v98 台号实时覆盖：快照"已叫"占位/空时，用队列项分配的真台号（同托兄弟码任一命中即取）
                      String live = _liveStn[code.toUpperCase()] ?? "";
                      if (live.isEmpty) {
                        for (final c2 in List.from(b["allCodes"] ?? const [])) {
                          live = _liveStn[c2.toString().toUpperCase()] ?? "";
                          if (live.isNotEmpty) break;
                        }
                      }
                      final agvReal = agv.isNotEmpty && agv != "已叫"
                          ? agv
                          : (live.isNotEmpty ? live : agv);
                      final stat = agvReal.isEmpty
                          ? ""
                          : (_agvStat[
                                  "${loc.toUpperCase()}|${agvReal.toUpperCase()}"] ??
                              _agvStat["${loc.toUpperCase()}|已叫"] ??
                              "");
                      final arrived = stat.startsWith("已到站");
                      final boxColor = agvReal.isEmpty
                          ? null
                          : (arrived
                              ? const Color(0xFF2E7D32)
                              : const Color(0xFFE65100));
                      return InkWell(
                        onTap: () {
                          // 有活跃AGV任务才拦截重复叫车；无任务在跑的旧标记（失败/取消残留）点击直接重叫
                          if (agvReal.isNotEmpty && stat.isNotEmpty) {
                            widget.toast(
                                "框 $code 已叫AGV → 站台 $agvReal（$stat），请勿重复叉取",
                                err: false);
                            return;
                          }
                          _onSuggestTap(code, loc, (b["f"] ?? "").toString(),
                              item["partNo"]?.toString() ?? "");
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: agvReal.isEmpty
                                ? Colors.white
                                : (arrived
                                    ? const Color(0xFFE8F5E9)
                                    : const Color(0xFFFFF3E0)),
                            border: Border.all(
                                color: boxColor ?? const Color(0xFFC7CDF0)),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                              "${agvReal.isEmpty ? "" : "🚗${stat.isEmpty ? "已叫" : stat} · "}$code @ $loc${agvReal.isEmpty ? "" : "→$agvReal"}${qv > 0 ? " ${_fmtInvNum(qv)}件" : ""}${lot.isNotEmpty ? " 批$lot" : ""}${multi ? " ·同托多码" : ""}", // ㉖v94p 货位后追加站台号；㉖v98 台号取实时覆盖值（旧版显示快照占位/脏台号）
                              style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: "monospace",
                                  color: agvReal.isEmpty
                                      ? const Color(0xFF1A237E)
                                      : boxColor)),
                        ),
                      );
                    }),
                ])),
        if (noInfo > 0)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text("另有 $noInfo 框缺件数/批次（未补齐），建议按货位就近补拣",
                style: const TextStyle(fontSize: 10.5, color: Colors.brown)),
          ),
      ]),
    );
  }

  /// 扫码框提交：查 MES 取该箱件数，按件数计入目标零件行；发满自动切下一行
  /// MES 不可用时可走「应急人工登记」（记件数+原因+留痕），事后转单自动补查 MES 完成补转
  Future<void> _scanIssue() async {
    final code = _scanCtrl.text.trim();
    _scanCtrl.clear();
    if (code.isEmpty) return;
    if (_busy) return;
    final items = List<Map>.from(_r["items"] ?? []);
    var target = items.firstWhere((e) => e["partNo"] == _issuePart,
        orElse: () => const {});
    if (target.isEmpty) {
      widget.toast("请先点击选择要发料的零件行");
      _refocusScan();
      return;
    }
    // ㉖v98 本地扫重升级为弹窗+震动（旧版只 toast，连续扫码节奏下被下一枪覆盖＝无提示；
    // 与服务器判重红窗同规格，10/27 用户追问"重复扫码为什么没弹窗"）；判重范围扩到整单所有行，扫到别行的码当场点名
    final cu = code.toUpperCase();
    final dupLine = items.firstWhere(
        (e) => _issuedCodesOf(e).any((c) => c.toUpperCase() == cu),
        orElse: () => const {});
    if (dupLine.isNotEmpty) {
      final same = dupLine["partNo"] == target["partNo"];
      try {
        if (await Vibration.hasVibrator() ?? false)
          await Vibration.vibrate(duration: 220);
      } catch (_) {}
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
                icon:
                    const Icon(Icons.content_copy, color: Colors.red, size: 36),
                title: Text(same ? "该标签已扫过" : "该标签已扫到别的零件行"),
                content: Text(same
                    ? "标签 $code 已计入零件行 ${target["partNo"]}（已发 ${_fmtInvNum(_issuedQtyOf(target))} 件），重复扫码不会重复计数。\n\n如需撤销这一框，请在行内明细里撤扫后再扫。"
                    : "标签 $code 已计入本单零件行 ${dupLine["partNo"]} ${dupLine["itemName"] ?? ""}，不能重复计入 ${target["partNo"]}。\n\n请核对实物拿的是哪框，或先在那一行撤扫。"),
                actions: [
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text("知道了"))
                ],
              ));
      _refocusScan();
      return;
    }
    // ㉖v217 取货路线开启：目标行自动跟随标签所属路线行——扫哪框记哪行（免手工点行，且防
    // "该箱零件号与所选行不符"红窗）；标签不在路线清单（AGV到站框/手工扫别码）→ 保持当前目标不误切
    if (_pickOn) {
      String? owner;
      for (final r in buildPickRoute(items).rows) {
        for (final b in r.items) {
          if (b.code == code.toUpperCase()) {
            owner = b.partNo;
            break;
          }
        }
        if (owner != null) break;
      }
      if (owner != null && owner != _issuePart) {
        final nt = items.firstWhere((e) => e["partNo"] == owner,
            orElse: () => const {});
        if (nt.isNotEmpty) {
          target = nt;
          _issuePart = owner;
        } // 紧随其后的 setState(_busy) 会带界面刷新
      }
    }
    setState(() => _busy = true);
    String? scanErr;
    bool emEligible = false; // MES取不到数才允许应急；零件号不符等真实冲突仍硬拦
    double boxQty = 0;
    // ㉖v176：原此处取 MES 批次供黄窗比对，通道已删（清单外直接拦），批次不再参与端上判定
    _lastBoxData = null;
    try {
      // 查 MES 拿该箱件数与零件号（复用采集页查询通道：失效自动重登）
      final mes = await mesQueryLabel(code);
      if (mes["ok"] != true) {
        scanErr = "标签 $code MES查询失败：${mes["msg"]}";
        emEligible = true;
      } else {
        final mp = mes["partNo"]?.toString() ?? "";
        if (mp != target["partNo"]) {
          scanErr = "该箱零件号 $mp 与所选行 ${target["partNo"]} 不符";
        }
        boxQty = (mes["qty"] as num?)?.toDouble() ?? 0;
        // ㉖v176：原此处记录 MES 批次供黄窗比对，通道已删（清单外直接拦），批次不再参与端上判定
        // 抓转MES所需完整标签数据（物料ID/编码/名称/UOM）；失败不阻塞发料记账，转单时再补查
        try {
          final d =
              await mesGetData("/api/v1/rawtransfer/GetBarCodeInfoOnHand", {
            "barcode": code,
            "warehouseCode": _to["WAREHOUSE_CODE"] ?? "",
            "districtCode": _to["DISTRICT_CODE"] ?? "",
            "locCode": _to["LOC_CODE"] ?? "",
          });
          if (d != null) _lastBoxData = Map<String, dynamic>.from(d);
        } catch (_) {}
      }
    } catch (e) {
      scanErr = "查询异常：$e";
      emEligible = true;
    }
    final ledOld = await _globalIsar.shelfPlacements
        .filter()
        .goodsCodeEqualTo(code.toUpperCase())
        .findAll();
    final fromLoc = ledOld.isNotEmpty ? ledOld.first.loc : "";
    Map<String, dynamic>? em; // 应急登记结果 {qty, why}；null=走正常流程或放弃
    if (scanErr != null) {
      if (!mounted)
        return; // ㉖v98b 防崩（v97 PDA-34660同款）：上方await后弹层可能已关，守卫必须在setState之前
      setState(() => _busy = false);
      if (!emEligible || !mounted) {
        // 零件号不符等：直接报错，不放开应急（㉖v96 升级为弹窗——toast 在连续扫码节奏下无感知，与 v92c 扫重弹窗同族病）
        if (mounted) {
          await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                    icon: const Icon(Icons.swap_horiz,
                        color: Colors.red, size: 36),
                    title: const Text("扫入标签与本行零件不符"),
                    content: Text(
                        "$scanErr\n\n当前发料行：${target["partNo"]} ${target["itemName"] ?? ""}\n\n请核对实物标签：拿错框了，或该标签属于本单其他零件行（可点击对应行切换后再扫）。"),
                    actions: [
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text("知道了"))
                    ],
                  ));
          _refocusScan();
        }
        return;
      }
      em = await _emergencyIssue(code, fromLoc); // 弹应急人工登记窗
      if (!mounted) return;
      if (em == null) {
        widget.toast(scanErr);
        _refocusScan();
        return;
      } // 用户放弃应急
      boxQty = (em["qty"] as num?)?.toDouble() ?? 0;
    }
    // 🟡 已删除（㉖v176 用户裁定 2026-11-13）：扫入晚批次时弹黄窗、点"确认继续"放行的通道。
    // 裁定原文「不在本单接单锁定建议框，严格拦截，不要弹黄窗，不要人工确认，直接拦截」。
    // 服务端同版本起忽略人工确认标记，清单外码一律 400 —— 端上不再做任何前置询问，
    // 被拦时直接展示服务端红窗（含"该拣哪一批/当前可扫哪些码"）。
    // ㉖v98b 崩溃修复（10-27 PDA-34660 v97 实锤）：上方 MES 查询均为 await，期间弹层被关闭
    if (!mounted) return;
    setState(() => _busy = true);
    // ㉖v276 发料前账本/流水必达（处方③，0254 案 26s 直穿实锤）：扫码入账走 30s 防抖，
    // 若发料/转MES 抢在推送前，服务器从未见过该行出生即见死亡→幽灵出库误报+seenIn 断链。
    // 提交前有挂起变更就先推一把（失败不挡发料：服务端 v263 延迟复核兜底）。
    if (ledgerPushPending) {
      try {
        await ledgerPushNow();
      } catch (_) {}
    }
    try {
      await scanPushNow();
    } catch (_) {}
    Future<Map> doScan({bool overOk = false}) =>
        AuthApi.reqAction(_r["id"].toString(), "scan", {
          "barcode": code,
          "partNo": target["partNo"],
          "qty": boxQty,
          "fromLoc": fromLoc,
          if (em != null) "emergency": true,
          if (em != null) "why": em["why"],
          if (overOk) "overOk": 1,
          "baseRev": _rev, // ㉖v208 带版本：他人刚改过→409不盖单（下方409分支刷新+弹窗点名）
        });
    var res = await doScan();
    if (!mounted) return;
    // ㉖v98 超发确认通道：行已发齐但此框仍在架未扫（如扫了大框、早批小框还没拣）→ 端上弹确认，
    // 仓管决定"连这框一起发"即自动重扫放行（留痕），决定不发则取消、框留在建议区下次再拣
    if (res["ok"] != true && res["code"] == "over-confirm") {
      setState(() => _busy = false);
      final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                icon: const Icon(Icons.add_circle_outline,
                    color: Color(0xFFE65100), size: 36),
                title: const Text("该行已发齐，这框要一起发吗？"),
                content: Text(
                    "行 ${target["partNo"]} 已发齐 ${_fmtInvNum(_issuedQtyOf(target))} 件。\n\n标签 $code（${_fmtInvNum(boxQty)} 件）还在架上未扫。\n\n确认发=超发一起出（余料可返架，留痕）；取消=这框留着下次领用。"),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text("不发了，留下次")),
                  FilledButton(
                      style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFE65100)),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text("确认连这框一起发"))
                ],
              ));
      if (go == true) {
        if (!mounted) return;
        setState(() => _busy = true);
        res = await doScan(overOk: true);
        if (!mounted) return;
      } else {
        widget.toast("已保留 $code 在架，未超发", err: false);
        _refocusScan();
        return;
      }
    }
    setState(() => _busy = false);
    // ㉖v208 他人并发修改（硬拦409）：本框未发——刷新到最新+弹窗点名（连扫节奏下 toast 会被淹没），焦点回扫码框
    if (res["_status"] == 409 && res["code"] == "stale") {
      setState(() {
        if (res["req"] is Map) _r = Map.from(res["req"] as Map);
        _rev = (_r["rev"] as num?)?.toInt() ?? _rev;
        _staleWarn = true;
      });
      if (mounted)
        await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
                  icon: const Icon(Icons.people_alt_outlined,
                      color: Color(0xFFE65100), size: 36),
                  title: const Text("单据刚被他人修改"),
                  content: Text(
                      "${res["msg"] ?? "本单已被他人变更"}\n\n$code 未发料。已自动刷新本单最新状态，请核对后重新扫码。"),
                  actions: [
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text("知道了"))
                  ],
                ));
      _refocusScan();
      return;
    }
    if (res["ok"] != true) {
      final _msg = (res["msg"] ?? "发料失败").toString();
      // ㉖v92c 扫重/扫错/行锁定这类冲突必须弹窗确认——toast 会被连续扫码节奏淹没（10/24 复盘：扫错码无感知）
      if (mounted) {
        await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
                  icon: const Icon(Icons.block, color: Colors.red, size: 36),
                  title: const Text("该标签不能发料"),
                  content: Text("$_msg\n\n请核对实物标签与本单零件行，确认后关闭。"),
                  actions: [
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text("知道了"))
                  ],
                ));
      }
      _refocusScan();
      return;
    }
    setState(() {
      _r = Map.from(res["req"]);
      _rev = (_r["rev"] as num?)?.toInt() ?? _rev; // ㉖v208 版本随单同步（服务端盖的新版）
      _boxData[code] = _lastBoxData ?? {}; // 缓存该箱 MES 数据供转单组报文（应急时为空，转单再补查）
    });
    unawaited(_loadAgvStat()); // ㉖v209 扫掉到站框后即时拉：队列条计数同步更新，不等定时轮
    final items2 = List<Map>.from(_r["items"] ?? []);
    final nowT = items2.firstWhere((e) => e["partNo"] == _issuePart,
        orElse: () => const {});
    final tGot = nowT.isEmpty ? 0.0 : _issuedQtyOf(nowT);
    final tNeed = (nowT["qty"] as num?)?.toDouble() ?? 0.0;
    widget.toast(
        "${em != null ? "⚠️应急已发" : "已发"} $code（$boxQty 件）累计 ${_fmtInvNum(tGot)}/${_fmtInvNum(tNeed)}${fromLoc.isNotEmpty ? " · 原$fromLoc 已拣下" : ""}",
        err: false);
    scanSuccessBuzz(); // ㉖v288 发料成功震动（遵守设置开关；此前领料发料成功无震动，仅扫重异常有长震）
    if (fromLoc.isNotEmpty)
      ledgerRemoveAndPush(
          [code.toUpperCase()]); //㉖v59 方案B：逐码发料→单码拣下（同托兄弟码各自扫各自消，不再整框连坐）
    if (tGot >= tNeed) {
      // ㉖v217 路线开启=自动切目标跟随排路线（本排还剩框→留本排零件；否则跳路线下一排的零件）；
      // 路线已无剩余地面框（如全是 AGV 行）→ 回退旧行序，行为不悬空
      final nx2 = _pickOn ? _pickRouteNextPart(items2) : null;
      if (nx2 != null) {
        setState(() => _issuePart = nx2);
      } else {
        // ㊴v349 排除终态行：已转MES/已跳过的行不可再发，自动切行落上去=诱导扫错行
        // （12-23 N26L200384 实锤：跳过行被自动切中后扫码发走500件却永远转不了MES）
        final next = items2.firstWhere(
            (e) =>
                e["transferred"] != true &&
                e["skipped"] != true &&
                _issuedQtyOf(e) < ((e["qty"] as num?)?.toDouble() ?? 0),
            orElse: () => const {});
        if (!next.isEmpty)
          setState(() => _issuePart = next["partNo"].toString());
      }
    }
    _refocusScan();
  }

  /// ㉖v217 取货路线顺序的下一个待发零件行：按排路线（区→排→位）找第一框所属且未发齐的行；
  /// 路线空（全是AGV/已扫完）返 null，调用方回退旧行序
  String? _pickRouteNextPart(List<Map> items) {
    for (final r in buildPickRoute(items).rows) {
      for (final b in r.items) {
        final row = items.firstWhere((e) => e["partNo"] == b.partNo,
            orElse: () => const {});
        if (row.isEmpty) continue;
        if (row["transferred"] == true || row["skipped"] == true) continue; // ㊴v349 终态行不参与路线切行
        if (_issuedQtyOf(row) < ((row["qty"] as num?)?.toDouble() ?? 0))
          return b.partNo;
      }
    }
    return null;
  }

  /// ㉖v217 地面排取货路线面板：备料中+仓管才出；默认关，开启后按排集中列未扫地面框，
  /// 点击框=切发料目标行+聚焦扫码框（复用现有点零件行同一机制，校验/MES/FIFO 零改动）
  List<Widget> _pickSection(List<Map> items, String st, bool isWh) {
    if (st != 'accepted' || !isWh) return const [];
    final route = buildPickRoute(items);
    if (route.isEmpty && !_pickOn)
      return const []; // 无地面待扫框的单不打扰（开过又扫完仍显示，防"消失悬空"）
    final w = <Widget>[
      InkWell(
          onTap: route.isEmpty
              ? null
              : () => setState(() {
                    _pickOn = !_pickOn;
                    _pickOpen = true;
                  }),
          borderRadius: BorderRadius.circular(8),
          child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                  color: _pickOn
                      ? const Color(0xFFEDF7ED)
                      : const Color(0xFFF1F3F8),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: _pickOn
                          ? const Color(0xFF81C784)
                          : const Color(0xFFD5DBE8))),
              child: Row(children: [
                Icon(Icons.route_outlined,
                    size: 15,
                    color: _pickOn ? const Color(0xFF2E7D32) : Colors.blueGrey),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(
                        route.isEmpty
                            ? "🗺 本单地面框已扫完"
                            : "🗺 按排取货路线（${route.rows.length}排 ${route.totalBoxes}框${route.totalCodes > route.totalBoxes ? "·${route.totalCodes}码待扫" : ""}${route.skippedAgv > 0 ? "｜${route.skippedAgv}框走AGV见队列条" : ""}）",
                        // ㉖v286 框数=物理框（按货位归并，一筐两标签=1框）；同托多码时另标待扫码数，
                        // 现场不再误读"要搬N筐"（用户截图实锤：A16排一筐两标签旧版显示"2框"）
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _pickOn
                                ? const Color(0xFF2E7D32)
                                : Colors.blueGrey))),
                if (route.isEmpty)
                  const SizedBox.shrink()
                else if (_pickOn)
                  InkWell(
                      onTap: () => setState(() => _pickOpen = !_pickOpen),
                      child: Icon(
                          _pickOpen ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: const Color(0xFF2E7D32)))
                else
                  Text("点击开启",
                      style: TextStyle(fontSize: 10.5, color: Colors.grey)),
              ]))),
    ];
    if (!_pickOn || !_pickOpen || route.isEmpty) return w;
    var _stop = 0; // ㉖v217b 站点序号：仓管视角"先去哪站去哪站"，比裸排号更可执行
    for (final r in route.rows) {
      _stop++;
      final hasCur = r.items.any((x) => x.partNo == _issuePart);
      w.add(Container(
          margin: const EdgeInsets.only(top: 5),
          padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
          decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: hasCur
                      ? const Color(0xFF43A047)
                      : const Color(0xFFE3E8F0),
                  width: hasCur ? 1.6 : 1)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // ㉖v217b 两处修：①旧版 "$r.key" 是插值错误→标题整个渲染成 Instance of 'PickRow'.key
            //（用户实拍：根本看不出去哪排取货）；②计数+徽章挤在一行右侧被裁 → 计数进 Expanded
            // 弹性截断，站点大号加粗打头一眼可读（K区01排这种现场叫法）
            Row(children: [
              Text("📍 第$_stop站 ${r.zone}区${r.row}排",
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1A237E))),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(
                      "${r.boxCount}框${r.codeCount > r.boxCount ? "·${r.codeCount}码" : ""}·${_fmtInvNum(r.qtySum)}件·${r.parts.length}种零件",
                      // ㉖v286 框=物理框（同货位归并），同托多码另标码数：一筐两标签显示"1框·2码"而非"2框"
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5, color: Colors.blueGrey))),
              if (hasCur)
                Container(
                    margin: const EdgeInsets.only(left: 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                        color: const Color(0xFFE8F5E9),
                        borderRadius: BorderRadius.circular(4)),
                    child: const Text("当前排",
                        style: TextStyle(
                            fontSize: 9.5,
                            color: Color(0xFF2E7D32),
                            fontWeight: FontWeight.w700))),
            ]),
            for (final it in r.items)
              InkWell(
                  onTap: () {
                    setState(() => _issuePart = it.partNo);
                    _refocusScan();
                    widget.toast("目标已切 ${it.partNo} ${it.itemName}，扫 $it.code",
                        err: false);
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 3, horizontal: 2),
                      child: Row(children: [
                        SizedBox(
                            width: 40,
                            child: Text(
                                "位${it.slot > 0 ? it.slot.toString().padLeft(2, '0') : '--'}",
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontFamily: "monospace",
                                    color: Colors.blueGrey))),
                        Expanded(
                            child: Text(
                                "${it.partNo} ${it.itemName} · ${_fmtInvNum(it.qty)}件",
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5))),
                        Flexible(
                            child: Text(it.code,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 10.5,
                                    fontFamily: "monospace",
                                    color: it.partNo == _issuePart
                                        ? const Color(0xFF1565C0)
                                        : Colors.grey.shade600,
                                    fontWeight: it.partNo == _issuePart
                                        ? FontWeight.w700
                                        : FontWeight.normal))),
                        if (it.partNo == _issuePart)
                          const Icon(Icons.touch_app_outlined,
                              size: 14, color: Color(0xFF1565C0)),
                      ]))),
          ])));
    }
    w.add(Padding(
        padding: const EdgeInsets.only(top: 4, left: 2),
        child: Text("点框=切发料目标（扫哪框记哪行）· 位号顺排走",
            style: TextStyle(fontSize: 9.5, color: Colors.grey))));
    return w;
  }

  Future<Map<String, dynamic>?> _emergencyIssue(
      String code, String fromLoc) async {
    final qtyCtrl = TextEditingController();
    final whyCtrl = TextEditingController();
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text("⚠️ MES 不可用 · 应急发料登记",
                  style: TextStyle(color: Colors.deepOrange)),
              content: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                        "标签 $code 无法向 MES 查询（网络/接口异常）。应急登记会本地记账并${fromLoc.isNotEmpty ? "拣下原货位 $fromLoc，" : ""}事后转单时自动补查 MES 完成转单。"),
                    const SizedBox(height: 8),
                    TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        autofocus: true,
                        decoration: const InputDecoration(
                            labelText: "本箱件数（务必按实物核对）",
                            isDense: true,
                            border: OutlineInputBorder())),
                    const SizedBox(height: 8),
                    TextField(
                        controller: whyCtrl,
                        decoration: const InputDecoration(
                            labelText: "应急原因（必填·入审计留痕）",
                            isDense: true,
                            border: OutlineInputBorder())),
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text("取消")),
                FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: Colors.deepOrange),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text("确认应急登记"))
              ],
            ));
    if (yes != true) return null;
    final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
    final why = whyCtrl.text.trim();
    if (q <= 0) {
      widget.toast("请填写有效的本箱件数");
      return null;
    }
    if (why.isEmpty) {
      widget.toast("请填写应急原因");
      return null;
    }
    LocalLog.op('应急发料', '$code · $why');
    return {"qty": q, "why": why};
  }

  void _refocusScan() {
    _scanFocus.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scanFocus.requestFocus();
    });
  }

  /// 行级转MES：把该行已扫箱真实直调转单（申请600实扫500也照转500），成功后回写服务器+落出库台账
  Future<void> _transferRow(Map item) async {
    if (_busy) return;
    final partNo = item["partNo"].toString();
    var codes = _issuedCodesOf(item);
    if (codes.isEmpty) {
      widget.toast("该行还没有扫入标签");
      return;
    }
    if (_to.isEmpty) {
      widget.toast("请先扫描转入货位");
      return;
    }
    // ㉖v82b 转单确认窗（用户拍板）：逐框显示 标签/件数/原货位 可勾选——不想发的框取消勾选，
    // 确认后自动撤扫退回在架（货没走就不该记账出库），只转勾选的框；严格FIFO下多叫的筐在这人工裁决
    var item2 = Map.from(item);
    final issuedRows =
        List.from(item2["issued"] ?? []).whereType<Map>().toList();
    // ㉖v92b 转单前最后一道提醒：行转单后锁定，已叫未扫的框就再也记不进本单（只能直调/返架）——先扫再转
    final cpPend =
        (((item2["suggest"] as Map?)?["calledPending"]) as List?) ?? const [];
    final sel = <String, bool>{
      for (final x in issuedRows) (x["c"]?.toString().toUpperCase() ?? ""): true
    };
    sel.remove("");
    double selQty() => issuedRows
        .where((x) => sel[(x["c"]?.toString().toUpperCase() ?? "")] == true)
        .fold(0.0, (s, x) => s + ((x["q"] as num?)?.toDouble() ?? 0));
    if (!mounted) return;
    // ㉖v103 撤扫改在【弹窗内】执行并显示进度（11/3 事故根因：旧版弹窗先关、撤扫在后台跑，
    // 服务器撤扫响应慢（曾同步等返架叫车 8.6 秒）期间页面毫无反馈→用户以为没生效重扫/重复点转单→
    // 撤扫与发料竞态，账面记 400 而 MES 实转 200。现撤扫未完成弹窗不关、按钮禁用、逐框显示进度；
    // 超时放宽 30 秒；服务器侧物理联动已改异步，正常 1 秒内应答）。
    bool unscanning = false;
    String unscanMsg = "";
    List<String> uncheckedNow() => issuedRows
        .map((x) => (x["c"]?.toString().toUpperCase() ?? ""))
        .where((c) => c.isNotEmpty && sel[c] != true)
        .toList();
    final ok0 = await showDialog<bool>(
        context: context,
        builder: (dctx) => StatefulBuilder(
            builder: (bctx, setSt) => AlertDialog(
                  title: Text("确认发出框 · $partNo",
                      style: const TextStyle(fontSize: 15)),
                  content: SingleChildScrollView(
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(
                            "需求 ${_fmtInvNum((item2["qty"] as num?)?.toDouble() ?? 0)} 件 · 已扫 ${issuedRows.length} 框 ${_fmtInvNum(_issuedQtyOf(item2))} 件"),
                        if (cpPend.isNotEmpty)
                          Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                  "⛔ 还有已叫车未扫标签：${cpPend.map((e) => e["c"]).join(' / ')}——转单后本行锁定，这些框只能走直调或返架！建议先扫码再转",
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFFC62828),
                                      fontWeight: FontWeight.w700))),
                        const Text("取消勾选 = 该框不发，自动退回在架（下次可再叫）",
                            style: TextStyle(fontSize: 11, color: Colors.grey)),
                        const SizedBox(height: 6),
                        ...issuedRows.map((x) {
                          final c0 = x["c"]?.toString().toUpperCase() ?? "";
                          if (c0.isEmpty) return const SizedBox.shrink();
                          return CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: sel[c0] == true,
                              onChanged: unscanning
                                  ? null
                                  : (v) => setSt(() => sel[c0] = v == true),
                              title: Text(
                                  "$c0  ${_fmtInvNum((x["q"] as num?)?.toDouble() ?? 0)} 件${sel[c0] == true ? "" : "（将退回）"}",
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontFamily: "monospace",
                                      decoration: sel[c0] == true
                                          ? null
                                          : TextDecoration.lineThrough,
                                      color: sel[c0] == true
                                          ? null
                                          : Colors.grey)),
                              subtitle: Text(
                                  "原货位 ${(x["l"]?.toString().isNotEmpty ?? false) ? x["l"] : "—"}${x["e"] == 1 ? " · 应急发料" : ""}",
                                  style: const TextStyle(fontSize: 11)));
                        }),
                        const SizedBox(height: 4),
                        if (unscanMsg.isNotEmpty)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(unscanMsg,
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: unscanMsg.startsWith("❌")
                                          ? const Color(0xFFC62828)
                                          : const Color(0xFF2E7D32))))
                        else
                          Text(
                              "将转 ${issuedRows.length - uncheckedNow().length} 框 ${_fmtInvNum(selQty())} 件 → ${_to["LOC_NAME"]}\n转单即 MES 移库，不可撤销（退回需反向再转）${uncheckedNow().isNotEmpty ? "\n\n🔙 确认后先退回 ${uncheckedNow().length} 框（${uncheckedNow().join(' / ')}），再转剩余勾选框" : ""}",
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF3949AB),
                                  fontWeight: FontWeight.w600)),
                      ])),
                  actions: [
                    if (!unscanning)
                      TextButton(
                          onPressed: () => Navigator.pop(dctx, false),
                          child: const Text("取消")),
                    FilledButton(
                        onPressed: unscanning
                            ? null
                            : () async {
                                final un = uncheckedNow();
                                if (un.isEmpty) {
                                  Navigator.pop(dctx, true);
                                  return;
                                }
                                setSt(() {
                                  unscanning = true;
                                  unscanMsg = "正在退回 ${un.length} 框，请稍候…";
                                });
                                for (int i = 0; i < un.length; i++) {
                                  final c0 = un[i];
                                  setSt(() => unscanMsg =
                                      "退回第 ${i + 1}/${un.length} 框 $c0 …");
                                  final ur = await AuthApi.reqAction(
                                      _r["id"].toString(),
                                      "unscan",
                                      {
                                        "partNo": partNo,
                                        "barcode": c0,
                                        "baseRev": _rev
                                      },
                                      30); // ㉖v208 带版本
                                  if (!dctx.mounted) return;
                                  if (ur["req"] is Map)
                                    _rev = ((ur["req"] as Map)["rev"] as num?)
                                            ?.toInt() ??
                                        _rev; // ㉖v208 成败都同步版本（409也带最新单→重试不被同一冲突再拦）
                                  if (ur["ok"] != true) {
                                    setSt(() {
                                      unscanning = false;
                                      unscanMsg =
                                          "❌ 撤扫 $c0 失败：${ur["msg"]}\n可重试确认，或改回勾选后只转勾选框";
                                    });
                                    return;
                                  }
                                  if (ur["req"] is Map) {
                                    final its = List<Map>.from(
                                        (ur["req"] as Map)["items"] ?? []);
                                    final t2 = its.where((e) =>
                                        e["partNo"]?.toString() == partNo);
                                    if (t2.isNotEmpty) {
                                      _r = Map.from(ur["req"]);
                                      item2 = Map.from(t2.first);
                                    }
                                  }
                                  setSt(() => unscanMsg =
                                      "✓ $c0 已退回在架（${i + 1}/${un.length}）");
                                }
                                if (dctx.mounted) Navigator.pop(dctx, true);
                              },
                        child: unscanning
                            ? const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                    SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white)),
                                    SizedBox(width: 8),
                                    Text("退回中…",
                                        style: TextStyle(fontSize: 13)),
                                  ])
                            : const Text("确认发出并转单")),
                  ],
                )));
    if (ok0 != true || !mounted) return;
    // ㉖v103 撤扫已在弹窗内逐框完成（含最新 item2/_r 回写），此处不再重复执行
    codes = _issuedCodesOf(item2);
    if (codes.isEmpty) {
      widget.toast("至少保留一框发出（已全部撤扫）");
      setState(() {});
      return;
    }
    item = item2;
    // ㉖v79c SYS 补录框（源表无标签号、MES 从未建过码）：转MES必"查不到在库信息"死路——
    // 货实际已发走，走本地转单：不回传 MES，只回写行 transferred + 落出库台账，仓库账闭环
    if (codes.every((c) => c.toUpperCase().startsWith('SYS'))) {
      final yes = await showDialog<bool>(
          context: context,
          builder: (dctx) => AlertDialog(
                icon: const Icon(Icons.inventory_2_outlined,
                    color: Colors.teal, size: 32),
                title: const Text("本地转单（补录框 · 不回传 MES）"),
                content: Text(
                    "零件号 $partNo\n已扫 ${codes.length} 箱（${_fmtInvNum(_issuedQtyOf(item))} 件）为账本补录标签（SYS 号），MES 无此码。\n\n本操作仅在本系统闭环出库账（转单+出库台账），不同步 MES。产线对账如需 MES 记录，请让计划按实补打标签。确认？"),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, false),
                      child: const Text("取消")),
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, true),
                      child: const Text("确认本地转单"))
                ],
              ));
      if (yes != true || !mounted) return;
      setState(() => _busy = true);
      try {
        final res = await AuthApi.reqAction(_r["id"].toString(), "transfer", {
          "partNo": partNo,
          "codes": codes,
          "baseRev": _rev
        }); // ㉖v103 实传框集合：服务器按此记账，竞态加回的框自动回滚；㉖v208 带版本号（他人刚改过→409不落库，防蒙眼盖单）
        if (res["req"] is Map)
          _rev = ((res["req"] as Map)["rev"] as num?)?.toInt() ??
              _rev; // ㉖v208 成败都同步版本
        if (res["ok"] != true)
          throw Exception(res["_status"] == 409 && res["code"] == "stale"
              ? "并发冲突：${res["msg"]}（本行回写未生效，已刷新本单，请重试转单，MES侧勿重复转）"
              : "服务器回写失败：${res["msg"]}");
        final fromLocs = <String, String>{};
        final bars = <Map<String, dynamic>>[];
        for (final x in List.from(item["issued"] ?? [])) {
          if (x is! Map) continue;
          final c0 = x["c"]?.toString().toUpperCase() ?? "";
          final l0 = x["l"]?.toString() ?? "";
          if (c0.isEmpty) continue;
          if (l0.isNotEmpty) fromLocs[c0] = l0;
          bars.add({
            "SCAN_BARCODE": c0,
            "MITEM_CODE": partNo,
            "QTY": (x["q"] as num?)?.toDouble() ?? 0,
          });
        }
        final rows = [
          {
            "PART_NO": partNo,
            "MITEM_CODE": partNo,
            "MITEM_NAME": item["itemName"]?.toString() ?? "",
            "REQ_QTY": _issuedQtyOf(item),
            "Barcodes": bars,
          }
        ];
        final ob = await createOutboundOrder(rows, _to,
            linkReqNo: _r["no"].toString(), fromLocs: fromLocs);
        LocalLog.op('本地转单', '$partNo ${ob.orderNo}（SYS补录框）');
        widget.toast(
            "已本地转单（${_fmtInvNum(_issuedQtyOf(item))}件），出库单 ${ob.orderNo}",
            err: false);
        if (!mounted) return; // ㉖v98b createOutboundOrder 为 await，期间弹层可能已关
        setState(() {
          _r = Map.from(res["req"]);
          _issuePart = null;
        });
      } catch (e) {
        widget.toast("本地转单失败：${e.toString().replaceFirst("Exception: ", "")}");
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    // ㉖v105 B：转单前 MES 仓位预检（11/4 现场 LL2026110409555589：上次转单 MES 侧实际已成功、
    // 本地回写中断，重试永远撞"已在…不能重复调拨"，单据卡死备料中）。
    // 已在目标仓的框判定为此前已转，剔出实传集合、走对账入账；预检查询失败不阻塞（回退旧路径，A 兜底）。
    final toDisp =
        "${_to["WAREHOUSE_NAME"] ?? ""}/${_to["DISTRICT_NAME"] ?? ""}/${_to["LOC_NAME"] ?? ""}";
    final onHand =
        <String, Map<String, dynamic>>{}; // 码→MES 当前仓位信息（预检查询，兼作对账框台账行数据源）
    int preErr = 0,
        preNull = 0; // 预检失败计数：兜底时区分"MES查询失败"与"查到但不在目标仓"，不再统一误导"未检测到"
    Future<void> mesPreCheck() async {
      onHand.clear();
      preErr = 0;
      preNull = 0;
      final cs = codes.take(60).toList(); // 上限60框防大单长尾拖慢（超出部分回退旧路径）
      for (var s = 0; s < cs.length; s += 5) {
        await Future.wait(cs
            .sublist(s, (s + 5) > cs.length ? cs.length : s + 5)
            .map((c) async {
          Map<String, dynamic>? got;
          bool threw = false;
          // 双形态查询（㉖v106b，11/4 现场实锤）：先仅 barcode（出库页"去向核对"同款），查不到再带目标仓参数
          // （发料扫码同款）——单参形态在部分 MES 组织上下文下返回空，旧版只走单参致预检双双漏判
          try {
            final d = await mesGetData(
                "/api/v1/rawtransfer/GetBarCodeInfoOnHand", {"barcode": c});
            if (d != null) got = Map<String, dynamic>.from(d);
          } catch (_) {}
          if (got == null) {
            try {
              final d =
                  await mesGetData("/api/v1/rawtransfer/GetBarCodeInfoOnHand", {
                "barcode": c,
                "warehouseCode": _to["WAREHOUSE_CODE"] ?? "",
                "districtCode": _to["DISTRICT_CODE"] ?? "",
                "locCode": _to["LOC_CODE"] ?? "",
              });
              if (d != null) got = Map<String, dynamic>.from(d);
            } catch (_) {
              threw = true;
            }
          }
          if (got != null) {
            onHand[c] = got;
          } else if (threw) {
            preErr++;
          }
        }));
      }
      preNull =
          codes.take(60).length - onHand.length - preErr; // 未命中且未抛错=MES查无该标数据
      if (preNull < 0) preNull = 0;
    }

    // 已在目标仓判定（㉖v106b 修正）：按【仓库级】比对——MES 拒绝语义"条码X已在焊·宁波-线边仓"
    // 就是仓库级；框转入后落在目标仓内哪个区/位可能与本次转入位不同，旧版"仓/区/位"全串相等会漏判。
    // MES 未回仓库名时回退全串比对；"·"与"-"写法归一。
    bool atTarget(Map<String, dynamic> d) {
      String norm(String s) => s.trim().replaceAll("·", "-");
      final w = norm(d["WAREHOUSE_NAME"]?.toString() ?? ""),
          tw = norm(_to["WAREHOUSE_NAME"] ?? "");
      if (w.isNotEmpty && tw.isNotEmpty) return w == tw;
      return "${d["WAREHOUSE_NAME"] ?? ""}/${d["DISTRICT_NAME"] ?? ""}/${d["LOC_NAME"] ?? ""}" ==
          toDisp;
    }

    List<String> inTargetNow() => codes.where((c) {
          final d = onHand[c];
          return d != null && atTarget(d);
        }).toList();
    // MES 拒绝文案即权威指令：解析"条码X已在<仓名>，不能重复调拨"的仓名与本次目标仓比对
    bool mesSaysAtTarget(String msg) {
      final m =
          RegExp(r'已在(.{1,40}?)，?不能重复调拨').firstMatch(msg.replaceAll("。", ""));
      if (m == null) return false;
      final norm = (String s) => s.trim().replaceAll("·", "-");
      final claimed = norm(m.group(1) ?? ""),
          tw = norm(_to["WAREHOUSE_NAME"] ?? "");
      return claimed.isNotEmpty &&
          tw.isNotEmpty &&
          (claimed == tw || tw.contains(claimed) || claimed.contains(tw));
    }

    String mesLocDesc(String c) {
      final d = onHand[c];
      if (d == null) return "$c：MES查询无果";
      // ㉖v108 三态实况（11/4 截图 N26J250226→?/?/? 实锤）：查到条码但仓/区/位全空=框已调拨出原料仓
      // 在库体系（线边仓等消耗仓不在 GetBarCodeInfoOnHand 覆盖内），属"此前已转"的正面佐证，不是查询失败。
      final w = d["WAREHOUSE_NAME"]?.toString() ?? "",
          q = d["DISTRICT_NAME"]?.toString() ?? "",
          l = d["LOC_NAME"]?.toString() ?? "";
      if (w.isEmpty && q.isEmpty && l.isEmpty)
        return "$c→已出原料仓在库体系（无在库仓位·与拒绝文案吻合）";
      return "$c→$w/$q/$l";
    }

    setState(() => _busy = true);
    await mesPreCheck();
    if (!mounted) return;
    setState(() => _busy = false);
    var recon = inTargetNow();
    var tCodes = codes.where((c) => !recon.contains(c)).toList();
    if (recon.isNotEmpty) {
      if (!mounted) return;
      final yes0 = await showDialog<bool>(
          context: context,
          builder: (dctx) => AlertDialog(
                icon: const Icon(Icons.fact_check_outlined,
                    color: Colors.teal, size: 32),
                title: Text("检测到 ${recon.length} 框已在目标仓"),
                content: SingleChildScrollView(
                    child: Text(
                        "MES 显示这些框当前位于目标仓（$toDisp）：\n${recon.join('\n')}\n\n"
                        "判定为「此前转单已成功、本地回写中断」——确认后将直接按已转单入账（不再重复调拨 MES）。\n\n"
                        "${tCodes.isEmpty ? "全部框都已在目标仓，确认后仅需回写与落台账。" : "其余 ${tCodes.length} 框仍在源仓，将真实转 MES。"}")),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, false),
                      child: const Text("取消（不入账）")),
                  FilledButton(
                      onPressed: () => Navigator.pop(dctx, true),
                      child: const Text("确认对账并转单")),
                ],
              ));
      if (yes0 != true || !mounted) return;
    }
    // ㉖v105 A：实转+回写+落台账共用通道；MES 拒"不能重复调拨"时自动重跑预检、
    // 切对账口径重试一次，杜绝单据被永久卡死
    var retriedRecon = false;
    Future<void> runTransfer(List<String> tC, List<String> rc) async {
      if (!mounted) return;
      final yes = await showDialog<bool>(
          context: context,
          builder: (dctx) => AlertDialog(
                title: const Text("转 MES 出库"),
                content: Text(
                    "零件号 $partNo\n将把已扫的 ${tC.length} 箱${rc.isEmpty ? "" : " + ${rc.length} 框对账入账（已在目标仓，不再重复调拨）"}（合计 ${_fmtInvNum(_issuedQtyOf(item))} 件）转到：\n${_to["WAREHOUSE_NAME"]}/${_to["DISTRICT_NAME"]}/${_to["LOC_NAME"]}\n\n转单即 MES 移库，不可撤销（退回需反向再转）。确认提交？"),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, false),
                      child: const Text("取消")),
                  TextButton(
                      onPressed: () => Navigator.pop(dctx, true),
                      child: const Text("确认转单"))
                ],
              ));
      if (yes != true || !mounted) return;
      setState(() => _busy = true);
      try {
        // 1. 组报文：逐箱补齐 MES 数据（缓存缺失的现场补查一次）；对账框不进 MES 报文
        final boxes = <Map<String, dynamic>>[];
        for (final c in tC) {
          var d = _boxData[c];
          if (d == null || (d["MITEM_ID"] ?? "").toString().isEmpty) {
            final fresh =
                await mesGetData("/api/v1/rawtransfer/GetBarCodeInfoOnHand", {
              "barcode": c,
              "warehouseCode": _to["WAREHOUSE_CODE"] ?? "",
              "districtCode": _to["DISTRICT_CODE"] ?? "",
              "locCode": _to["LOC_CODE"] ?? "",
            });
            if (fresh == null) throw Exception("标签 $c 查不到 MES 在库信息，无法转单");
            d = Map<String, dynamic>.from(fresh);
            _boxData[c] = d;
          }
          d["SCAN_BARCODE"] = d["SCAN_BARCODE"] ?? c; // 兜底：台账条码=扫入标签号
          boxes.add(d);
        }
        // 2. 按零件号聚合成 SaveTRBarcodes 明细（与直调页同口径）；纯对账（无实传框）跳过 MES 调用
        final rows = <Map<String, dynamic>>[];
        for (final d in boxes) {
          final idx =
              rows.indexWhere((r) => r["MITEM_CODE"] == d["MITEM_CODE"]);
          final q = (d["QTY"] as num?)?.toDouble() ?? 0;
          if (idx >= 0) {
            rows[idx]["REQ_QTY"] = (rows[idx]["REQ_QTY"] as double) + q;
            (rows[idx]["Barcodes"] as List).add(d);
          } else {
            rows.add({
              "MITEM_ID": d["MITEM_ID"],
              "MITEM_CODE": d["MITEM_CODE"],
              "MITEM_NAME": d["MITEM_DESC"] ?? d["MITEM_NAME"] ?? "",
              "UOM": d["UOM"] ?? "",
              "REQ_QTY": q,
              "Barcodes": [d],
            });
          }
        }
        if (boxes.isNotEmpty) {
          final details = rows.map((r) {
            final m = Map<String, dynamic>.from(r);
            m["TO_WAREHOUSE_CODE"] = _to["WAREHOUSE_CODE"];
            m["TO_DISTRICT_CODE"] = _to["DISTRICT_CODE"];
            m["TO_LOC_CODE"] = _to["LOC_CODE"];
            m["isCheckSap"] = _checkSap;
            return m;
          }).toList();
          await mesReq("POST", "/api/v1/rawtransfer/SaveTRBarcodes",
              body: {"details": details});
        }
        // 3. 回写服务器行级 transferred（幂等），并落出库台账关联领料单号
        // ㉖v103 带实传框集合；㉖v105 对账框一并入账（codes=全部勾选框=tC∪rc），recon 供服务器留痕
        // ㉖v127 逐框证据：reconEv 每框标 at=MES 是否实证在目标仓、loc=仓位实况；人工整批确认（路径C）的框 at=false，服务器据此分级留痕不夸大"经MES确认"
        final reconEv = rc.map((c) {
          final d = onHand[c];
          return {"c": c, "at": d != null && atTarget(d), "loc": mesLocDesc(c)};
        }).toList();
        final res = await AuthApi.reqAction(_r["id"].toString(), "transfer", {
          "partNo": partNo,
          "codes": List.from(item["issued"] ?? []),
          if (rc.isNotEmpty) "recon": rc,
          if (rc.isNotEmpty) "reconEv": reconEv,
          "baseRev": _rev
        }); // ㉖v208 带版本
        if (res["req"] is Map)
          _rev = ((res["req"] as Map)["rev"] as num?)?.toInt() ??
              _rev; // ㉖v208 409也带最新单→重开/重试不被同一冲突再拦
        if (res["ok"] != true)
          throw Exception(
              "MES已转单，但服务器回写${res["_status"] == 409 ? "遇并发冲突" : "失败"}：${res["msg"]}（${res["_status"] == 409 ? "本单已刷新为最新，" : ""}请重开该单重试，MES侧勿重复转）");
        try {
          final fromLocs = <String, String>{};
          for (final x in List.from(item["issued"] ?? [])) {
            if (x is Map) {
              final c0 = x["c"]?.toString().toUpperCase() ?? "";
              final l0 = x["l"]?.toString() ?? "";
              if (c0.isNotEmpty && l0.isNotEmpty) fromLocs[c0] = l0;
            }
          }
          // 叫过AGV的框→展开同托兄弟码：扫其中任一码该框都算"AGV叉来"
          final agvCodes = <String>{};
          for (final e in List<Map>.from(item["agvCalled"] ?? [])) {
            final c1 = e["c"]?.toString().toUpperCase() ?? "";
            if (c1.isEmpty) continue;
            agvCodes.add(c1);
            try {
              final ex = await _globalIsar.recordExtras
                  .filter()
                  .goodsCodeEqualTo(c1)
                  .findFirst();
              final pid = ex?.palletId ?? "";
              if (pid.isNotEmpty) {
                final mates = await _globalIsar.recordExtras
                    .filter()
                    .palletIdEqualTo(pid)
                    .findAll();
                agvCodes.addAll(mates.map((m) => m.goodsCode.toUpperCase()));
              }
            } catch (_) {}
          }
          // 台账行=实传框（MES 报文口径）+对账框（预检缓存口径；数据缺失的跳过不硬造）
          final ledgerRows =
              rows.map((r) => {...r, "PART_NO": partNo}).toList();
          for (final c in rc) {
            final cached = _boxData[c];
            final d = (cached != null &&
                    (cached["MITEM_ID"] ?? "").toString().isNotEmpty)
                ? cached
                : onHand[c];
            if (d == null) continue;
            final bd = Map<String, dynamic>.from(d)
              ..["SCAN_BARCODE"] = d["SCAN_BARCODE"] ?? c;
            final q = (d["QTY"] as num?)?.toDouble() ?? 0;
            final idx = ledgerRows
                .indexWhere((r) => r["MITEM_CODE"] == d["MITEM_CODE"]);
            if (idx >= 0) {
              ledgerRows[idx]["REQ_QTY"] =
                  (ledgerRows[idx]["REQ_QTY"] as double) + q;
              (ledgerRows[idx]["Barcodes"] as List).add(bd);
            } else {
              ledgerRows.add({
                "MITEM_ID": d["MITEM_ID"],
                "MITEM_CODE": d["MITEM_CODE"],
                "MITEM_NAME": d["MITEM_DESC"] ?? d["MITEM_NAME"] ?? "",
                "UOM": d["UOM"] ?? "",
                "REQ_QTY": q,
                "Barcodes": [bd],
                "PART_NO": partNo,
              });
            }
          }
          final ob = await createOutboundOrder(ledgerRows, _to,
              linkReqNo: _r["no"].toString(),
              fromLocs: fromLocs,
              agvCodes: agvCodes);
          LocalLog.op('转MES',
              '${item["partNo"]} ${ob.orderNo}${rc.isEmpty ? "" : "（含对账${rc.length}框）"}');
          widget.toast(
              "已转MES（${_fmtInvNum(_issuedQtyOf(item))}件${rc.isNotEmpty ? "，其中 ${rc.length} 框为对账入账" : ""}），出库单 ${ob.orderNo}",
              err: false);
        } catch (_) {
          widget.toast("已转MES，出库台账落库失败（不影响转单）", err: false);
        }
        setState(() {
          _r = Map.from(res["req"]);
          _issuePart = null;
        });
      } catch (e) {
        final msg = e.toString().replaceFirst("Exception: ", "");
        // ㉖v105 A：MES 拒"不能重复调拨"兜底——重跑预检，发现已在目标仓的框即切对账口径重试一次
        if (msg.contains("重复调拨") && !retriedRecon) {
          retriedRecon = true;
          // 保持 _busy=true：兜底重预检+递归重试全程禁按钮，防用户趁窗口再点出并行流程
          await mesPreCheck();
          if (!mounted) return;
          final it2 = inTargetNow();
          if (it2.isNotEmpty) {
            recon = it2;
            widget.toast("MES 显示 ${it2.length} 框此前已转过，自动转对账入账", err: false);
            await runTransfer(
                codes.where((c) => !it2.contains(c)).toList(), it2);
            return;
          }
          // ㉖v106b 现场死局（11/4 LL2026110409555589 实锤）：预检双形态都拿不到仓位数据（MES 组织上下文
          // 或接口口径差异），但 MES 拒绝文案本身已断言"条码X已在<目标仓>"——文案即权威证据。
          // 此前只回"请先在 MES 核对"，用户重开再点仍撞同一堵墙、单据永久卡死。
          // 现改为：文案确认在目标仓 → 人工确认窗（列每框 MES 查询实况）→ 确认后全部按已转单对账入账。
          if (mesSaysAtTarget(msg)) {
            final diag = codes.take(12).map(mesLocDesc).join('\n');
            if (!mounted) return;
            final yesRc = await showDialog<bool>(
                context: context,
                builder: (dctx) => AlertDialog(
                      icon: const Icon(Icons.fact_check_outlined,
                          color: Colors.deepOrange, size: 32),
                      title: const Text("MES 称条码已在目标仓"),
                      content: SingleChildScrollView(
                          child: Text("MES 拒绝本次调拨，原话：\n$msg\n\n"
                              "本系统预检未能自动判定这些框的当前仓位，逐框查询实况：\n$diag${codes.length > 12 ? "\n…共 ${codes.length} 框" : ""}\n\n"
                              "（实况说明：「已出原料仓在库体系」= MES 能查到条码但已无在库仓位——框此前已调拨进线边仓等消耗仓，"
                              "与拒绝文案互相印证，属此前已转的正面证据；「查询无果」= MES 完全查不到该条码，需实物核对。）\n\n"
                              "若确认这些框此前已转入目标仓（实物已在线边仓、只是本地回写中断），"
                              "点「按已转单入账」将直接记账出库并让单据转待签收，不再重复调拨 MES。\n"
                              "若不确定，请点「取消」后到 MES 实物核对再处理。")),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dctx, false),
                            child: const Text("取消（不入账）")),
                        FilledButton(
                            style: FilledButton.styleFrom(
                                backgroundColor: Colors.deepOrange),
                            onPressed: () => Navigator.pop(dctx, true),
                            child: const Text("按已转单入账")),
                      ],
                    ));
            if (yesRc == true && mounted) {
              recon = codes;
              await runTransfer([], codes);
              return;
            }
            if (mounted) widget.toast("已取消：未入账，单据保持备料中（可稍后重试或走直调）");
            return;
          }
          widget.toast("转单失败：不能重复调拨，且预检显示各框并不在目标仓——\n"
              "${codes.take(6).map(mesLocDesc).join('\n')}\n请核对实物与 MES 仓位后重试");
          return;
        }
        widget.toast("转单失败：$msg");
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }

    await runTransfer(tCodes, recon);
  }

  /// 行级跳过：仓库无货，0件转单
  Future<void> _skipRow(Map item) async {
    if (_busy) return;
    final reason = await _askReason("跳过原因（如：无库存，待补货另开单）");
    if (reason == null) return;
    await _act("skip", {"partNo": item["partNo"].toString(), "reason": reason});
  }

  /// 扫转入货位（复用直调同款接口）
  /// ㉖v79c 独立 _locBusy：旧版与发料/叫车共用 _busy，且入口先 clear 再查忙——
  /// 上一笔处理中扫货位，码被清空后直接 return，无提示丢失（"扫完货位有时消失"根因之一）
  bool _locBusy = false;
  Future<void> _scanLoc() async {
    final code = _locCtrl.text.trim().toUpperCase(); // 扫码枪/手输可能小写，MES货位码为大写→归一
    _locCtrl.clear();
    if (code.isEmpty) {
      _refocusLoc();
      return;
    }
    if (_locBusy) {
      widget.toast("上一笔货位还在处理，稍候自动完成", err: false);
      return; // 前一笔成功后 _to 会落地，无需重复
    }
    _locBusy = true;
    setState(() => _busy = true);
    try {
      final d = await mesLocInfo(code); // ㉖ 与直调同款共用助手：MES 主档大小写不一，查不到自动互换大小写重试
      if (d == null) {
        widget.toast("货位查询无信息：$code");
        return;
      }
      final to = {
        "WAREHOUSE_CODE": d["WAREHOUSE_CODE"]?.toString() ?? "",
        "WAREHOUSE_NAME": d["WAREHOUSE_NAME"]?.toString() ?? "",
        "DISTRICT_CODE": d["DISTRICT_CODE"]?.toString() ?? "",
        "DISTRICT_NAME": d["DISTRICT_NAME"]?.toString() ?? "",
        "LOC_CODE": d["LOC_CODE"]?.toString() ?? "",
        "LOC_NAME": d["LOC_NAME"]?.toString() ?? "",
      };
      final res = await AuthApi.reqSetLoc(_r["id"].toString(), to,
          baseRev: _rev); // ㉖v208 带版本
      if (res["ok"] != true) {
        if (res["_status"] == 409 && res["code"] == "stale") {
          // ㉖v208 他人并发修改：刷新+红条点名，货位未设置
          if (!mounted) return;
          setState(() {
            if (res["req"] is Map) _r = Map.from(res["req"] as Map);
            _rev = (_r["rev"] as num?)?.toInt() ?? _rev;
            _staleWarn = true;
          });
          widget.toast("⚡${res["msg"]}（货位未设置，请核对后重试）");
        } else
          widget.toast("货位设置失败：${res["msg"]}");
        return;
      }
      if (!mounted) return; // ㉖v98b reqSetLoc 为 await，期间弹层可能已关
      setState(() {
        _to = to;
        _r = Map.from(res["req"]);
        _rev = (_r["rev"] as num?)?.toInt() ?? _rev;
      });
      widget.toast("转入货位已设置：${to["LOC_NAME"]}", err: false);
      _refocusScan(); // 修复：货位设好后光标交给发料框，扫码枪可直接连续发料
    } catch (e) {
      widget.toast("货位查询失败：${e.toString().replaceFirst("Exception: ", "")}");
      _refocusLoc(); // 失败后光标回到货位框，可直接重扫
    } finally {
      _locBusy = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  void _refocusLoc() {
    _locFocus.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _locFocus.requestFocus();
    });
  }

  /// 备料向导步骤条（纯展示，状态全部从单据现有字段推导，不发任何请求）
  Widget _buildWizard(List<Map> items, String st) {
    if (st == 'pending' || st == 'rejected' || st == 'cancelled')
      return const SizedBox.shrink();
    final n = items.length;
    final trans = items
        .where((i) => i["transferred"] == true || i["skipped"] == true)
        .length;
    final scanned =
        items.where((i) => (i["issued"] as List?)?.isNotEmpty == true).length;
    final called = items.fold<int>(
        0, (s, i) => s + ((i["agvCalled"] as List?)?.length ?? 0));
    final hasShelf = items.any((i) =>
        ((i["suggest"] as Map?)?["boxes"] as List?)?.any(
            (b) => (b["l"]?.toString().startsWith('NB02-') ?? false) == true) ==
        true);
    final steps = <List<Object>>[
      ["接单", true],
      ["转入货位", _to.isNotEmpty],
      [
        "叫AGV",
        !hasShelf || called > 0 || scanned > 0
      ], // ㉖v92c 有扫码发料=框已到位(叫车或人工)，转单清agvCalled后不误挡
      ["扫码发料", scanned > 0],
      ["转MES", trans >= n && n > 0],
    ];
    int cur = steps.indexWhere((s) => s[1] != true);
    if (cur < 0) cur = steps.length;
    // ㉖v239 压扁（用户实锤发料屏信息密度过低需反复翻）：竖排圆点150px → 单行 chip 34px，
    // 完成✓绿、当前靛底加粗、未开始灰字；语义不变（状态全部从单据字段推导，零请求）
    return Container(
        margin: const EdgeInsets.only(top: 6, bottom: 2),
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
        decoration: BoxDecoration(
            color: const Color(0xFFF2F3FA),
            borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          for (var i = 0; i < steps.length; i++) ...[
            Expanded(
                child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    decoration: BoxDecoration(
                        color: i == cur
                            ? const Color(0xFF515BD4)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(6)),
                    child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (i < cur)
                            const Icon(Icons.check_circle,
                                size: 12, color: Color(0xFF2E7D32))
                          else
                            Text('${i + 1}',
                                style: TextStyle(
                                    fontSize: 10,
                                    height: 1.1,
                                    fontWeight: FontWeight.bold,
                                    color: i == cur
                                        ? Colors.white
                                        : const Color(0xFF8890B8))),
                          const SizedBox(width: 2),
                          Flexible(
                              child: Text(steps[i][0].toString(),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 10.5,
                                      height: 1.2,
                                      fontWeight: i == cur
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                      color: i == cur
                                          ? Colors.white
                                          : i < cur
                                              ? const Color(0xFF2E7D32)
                                              : Colors.grey))),
                        ]))),
            if (i < steps.length - 1)
              Text('›',
                  style: TextStyle(
                      fontSize: 11,
                      color: i < cur
                          ? const Color(0xFF2E7D32)
                          : const Color(0xFFB7BEDD))),
          ],
        ]));
  }

  /// 管理员转派/指定：选择目标仓管员（服务器会重置30分钟窗口）
  Future<void> _reassign() async {
    final curId = _r["assigneeId"]?.toString() ?? "";
    final r = await AuthApi.reqWarehouseUsers();
    if (!mounted) return;
    if (r["ok"] != true) {
      widget.toast("获取仓管员列表失败：${r["msg"]}");
      return;
    }
    final users = List<Map>.from(r["users"] ?? [])
        .where((w) => w["id"] != curId)
        .toList();
    if (users.isEmpty) {
      widget.toast(curId.isEmpty ? "没有可指定的仓管员" : "没有其他可转派的仓管员");
      return;
    }
    final picked = await showModalBottomSheet<String>(
        context: context,
        builder: (mctx) => SafeArea(
                child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                      child: Text(curId.isEmpty ? "指定仓管员备料" : "转派给其他仓管员",
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.bold))),
                  ...users.map((w) => ListTile(
                        leading: CircleAvatar(
                            radius: 15,
                            child: Text(
                                (w["name"] ?? "?").toString().substring(0, 1),
                                style: const TextStyle(fontSize: 13))),
                        title: Text(w["name"]?.toString() ?? ""),
                        onTap: () => Navigator.pop(mctx, w["id"].toString()),
                      )),
                ])));
    if (picked == null || !mounted) return;
    await _act("reassign", {"assigneeId": picked});
  }

  @override
  Widget build(BuildContext context) {
    final st = _r["status"].toString();
    final isWh = Auth.user?.role == 'warehouse' || Auth.user?.role == 'admin';
    final isOwner = _r["by"] == Auth.user?.id;
    // 指定仓管员：pending 且锁定期内、非指定人非管理员 → 接单/拒单锁定
    final aId = _r["assigneeId"]?.toString() ?? "";
    final aName = _r["assigneeName"]?.toString() ?? "";
    final aOpenStr = _r["assignOpenAt"]?.toString() ?? "";
    final aLocked = aId.isNotEmpty &&
        aOpenStr.isNotEmpty &&
        DateTime.tryParse(aOpenStr)?.isAfter(DateTime.now()) == true;
    final assignBlocked = st == 'pending' &&
        isWh &&
        aLocked &&
        Auth.user?.id != aId &&
        !Auth.isAdmin;
    final items = List<Map>.from(_r["items"] ?? []);
    final history = List<Map>.from(_r["history"] ?? []);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          14, 10, 14, MediaQuery.of(context).viewInsets.bottom + 14),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.92,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text("${_r["no"]}  ${_r["byName"]}",
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold))),
            if (_r["rush"] == true)
              Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                          color: Colors.red.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                              color: Colors.redAccent.withOpacity(0.6))),
                      child: const Text("🔥急料",
                          style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.red,
                              fontWeight: FontWeight.bold)))),
            if (isWh && (st == 'pending' || st == 'accepted'))
              TextButton(
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                      foregroundColor: _r["rush"] == true
                          ? Colors.grey
                          : Colors.red.shade700),
                  onPressed: _busy
                      ? null
                      : () => _act("rush", {"rush": _r["rush"] != true}),
                  child: Text(_r["rush"] == true ? "取消急料" : "标为急料",
                      style: const TextStyle(fontSize: 12))),
            Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                    color: widget.statusColor(st).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(6)),
                child: Text(_r["statusText"]?.toString() ?? st,
                    style: TextStyle(
                        fontSize: 12, color: widget.statusColor(st)))),
          ]),
          // ㉖v208 并发冲突红条：刚被他人改过（409）→ 常驻点名"谁在何时做了什么"，
          // 下方内容已自动刷新为最新；本弹层下一次成功操作后自动撤下（=我见过的最新事实）
          if (_staleWarn)
            Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                    color: const Color(0xFFFDECEA),
                    border: Border.all(color: const Color(0xFFE57373)),
                    borderRadius: BorderRadius.circular(8)),
                child: Row(children: [
                  const Icon(Icons.people_alt_outlined,
                      size: 16, color: Color(0xFFC62828)),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text(_staleWhoText(),
                          style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFFB71C1C),
                              fontWeight: FontWeight.w600))),
                ])),
          _buildWizard(items, st),
          // ㉖v96 整单常驻AGV队列条（采集页同款样式）：旧版每个零件行重复一条文字链，多行单刷屏（10/25 用户）
          // ㉖v209 队列条局部刷新：只在 _agvTick（AGV数据真变化）时重绘本条，单据其他部分不跟着重绘
          ValueListenableBuilder<int>(
              valueListenable: _agvTick,
              builder: (qb, _, __) => InkWell(
                  onTap: _showQueueSheet,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 7),
                      decoration: BoxDecoration(
                          color: const Color(0xFFE8F0FE),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFB3C7F0))),
                      child: Row(children: [
                        const Text("🚛", style: TextStyle(fontSize: 14)),
                        const SizedBox(width: 6),
                        Expanded(
                            child: Text(
                                _queueItems.isEmpty
                                    ? "AGV 无排队（行内「一键叫车」入队）"
                                    : "AGV：${_queueCnt("排队")}排 · ${_queueCnt("在途")}在途 · ${_queueCnt("已到站")}到站${_queueCnt("失败") > 0 ? " · ${_queueCnt("失败")}失败" : ""}",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF1A237E)))),
                        Text(_queueMode == "live" ? "真实下发" : "演算模式",
                            style: TextStyle(
                                fontSize: 10.5,
                                color: _queueMode == "live"
                                    ? Colors.green.shade700
                                    : Colors.grey)),
                        const Icon(Icons.chevron_right,
                            size: 18, color: Color(0xFF1A237E)),
                      ])))),
          // ㉖v217 地面排取货路线（仅备料中+有地面框才出；默认关，开启后按排集中列未扫地面框）
          ..._pickSection(items, st, isWh),
          if ((_r["remark"]?.toString().isNotEmpty ?? false))
            Text("备注：${_r["remark"]}",
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
          if ((_r["shortInfo"]?.toString().isNotEmpty ?? false))
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                  color: Colors.deepOrange.shade50,
                  borderRadius: BorderRadius.circular(6)),
              child: Text("⚠ 短装：${_r["shortInfo"]}",
                  style:
                      const TextStyle(fontSize: 12, color: Colors.deepOrange)),
            ),
          // ㉖v98 打印领料单入口按用户要求移除（省空间；打印页链接仍可从网页控制台/打印门户使用）
          const SizedBox(height: 8),
          // 发料扫码框（备料中且是仓管）
          if (st == 'accepted' && isWh) ...[
            if (_to.isEmpty)
              Row(children: [
                Expanded(
                    child: TextField(
                  controller: _locCtrl,
                  focusNode: _locFocus,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                      hintText: (_r["autoLoc"]?.toString().isNotEmpty ?? false)
                          ? "建议转入位已预填，核对后点设定"
                          : "先扫转入货位（产线/接驳位）",
                      isDense: true,
                      prefixIcon: Icon(Icons.place_outlined, size: 20),
                      border: OutlineInputBorder()),
                  onSubmitted: (_) => _scanLoc(),
                )),
                const SizedBox(width: 8),
                SizedBox(
                    width: 72,
                    child: ElevatedButton(
                        onPressed: _busy ? null : _scanLoc,
                        child: const Text("设定"))),
              ])
            else
              Row(children: [
                Expanded(
                  child: Tooltip(
                    // ㉖v239 主屏只显末级货位（三级全路径"焊-宁波-线边仓/…/A109-1"重复三遍占两行），
                    // 长按看全路径；改货位入口不变
                    message:
                        "转入：${_to["WAREHOUSE_NAME"]}/${_to["DISTRICT_NAME"]}/${_to["LOC_NAME"]}（${_to["LOC_CODE"]}）",
                    child: Text('📍 ${_to["LOC_NAME"]}（${_to["LOC_CODE"]}）',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF3F51B5))),
                  ),
                ),
                TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            setState(() => _to = {});
                            _refocusLoc();
                          },
                    child: const Text("改货位", style: TextStyle(fontSize: 12))),
                // ㉖v239 SAP库存校验：独立 SwitchListTile（整行~100px）→ 折进本行右侧小开关
                const Text("SAP",
                    style: TextStyle(fontSize: 11, color: Colors.blueGrey)),
                Switch(
                  value: _checkSap,
                  onChanged: (v) => setState(() => _checkSap = v),
                ),
              ]),
            TextField(
              controller: _scanCtrl, focusNode: _scanFocus,
              // 修复：删除 autofocus，避免打开详情时抢走转入货位框的焦点导致扫货位无反应
              decoration: InputDecoration(
                hintText: _issuePart == null
                    ? "📷 先点下方零件行选目标，再扫码"
                    : "连续扫码发料中：$_issuePart",
                isDense: true,
                prefixIcon: const Icon(Icons.qr_code_scanner, size: 20),
                border: OutlineInputBorder(
                    borderSide: BorderSide(
                        color: _issuePart == null
                            ? Colors.grey.shade300
                            : Colors.teal)),
              ),
              onSubmitted: (_) => _scanIssue(),
            ),
            const SizedBox(height: 6),
          ],
          Expanded(
              child: ListView(children: [
            ...items.map((item) {
              final codes = _issuedCodesOf(item);
              final got = _issuedQtyOf(item);
              final qty = (item["qty"] as num?)?.toDouble() ?? 0;
              final done = got >= qty && qty > 0;
              final transferred = item["transferred"] == true;
              final skipped = item["skipped"] == true;
              final selected = _issuePart == item["partNo"].toString();
              final boxQs = Map<String, double>.fromEntries(
                  List.from(item["issued"] ?? []).whereType<Map>().map((x) =>
                      MapEntry(x["c"]?.toString() ?? "",
                          (x["q"] as num?)?.toDouble() ?? 0)));
              return Card(
                shape: selected
                    ? RoundedRectangleBorder(
                        side: const BorderSide(color: Colors.teal, width: 2),
                        borderRadius: BorderRadius.circular(12))
                    : null,
                child: InkWell(
                  onTap: (st == 'accepted' &&
                          isWh &&
                          !done &&
                          !transferred &&
                          !skipped)
                      ? () {
                          setState(
                              () => _issuePart = item["partNo"].toString());
                          _refocusScan();
                        }
                      : null,
                  child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                  child: Text(
                                      "${item["partNo"]}  ${item["itemName"] ?? ""}",
                                      style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600))),
                              if (transferred)
                                Text(
                                    "已转 ${_fmtInvNum((item["transferQty"] as num?)?.toDouble() ?? got)} 件",
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.green))
                              else if (skipped)
                                const Text("已跳过",
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.grey))
                              else
                                Text(
                                    "已发 ${_fmtInvNum(got)}/${_fmtInvNum(qty)} 件",
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: done
                                            ? Colors.green
                                            : Colors.orange)),
                              if (selected)
                                const Padding(
                                    padding: EdgeInsets.only(left: 6),
                                    child: Icon(Icons.my_location,
                                        size: 16, color: Colors.teal)),
                            ]),
                            if (item["qtyUnconv"] == true) // ㊶v361 零在架且无出库史：框数被当件数落账，红字点破防"发1件即发齐"丢需求
                              const Padding(
                                  padding: EdgeInsets.only(top: 2),
                                  child: Text(
                                      "⚠ 件数未折算：该零件无在架且无出库史，申请数按框数计——请核对真实需求件数（可让下单人改数或撤单重下）",
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.redAccent,
                                          fontWeight: FontWeight.w600))),
                            const SizedBox(height: 4),
                            Wrap(spacing: 4, runSpacing: 4, children: [
                              ...codes.map((c) {
                                final isEm = List.from(item["issued"] ?? [])
                                    .any((x) =>
                                        x is Map &&
                                        (x["c"]?.toString() ?? "") == c &&
                                        x["e"] == 1);
                                // ㊴v349 长按标签=撤扫（备料中+仓管+未转MES）：此前撤扫唯一入口藏在
                                // 转单确认窗里，跳过行的转单按钮又被藏掉→已扫框无任何撤销出路（死锁实锤）
                                return GestureDetector(
                                    onLongPress: (st == 'accepted' &&
                                            isWh &&
                                            !transferred &&
                                            !_busy)
                                        ? () async {
                                            final yes = await showDialog<bool>(
                                                context: context,
                                                builder: (dc) => AlertDialog(
                                                        title: Text("撤扫 $c？"),
                                                        content: const Text(
                                                            "该框将退回货架账本（原货位复挂），叫车任务联动撤销/返架。"),
                                                        actions: [
                                                          TextButton(
                                                              onPressed: () =>
                                                                  Navigator.pop(
                                                                      dc, false),
                                                              child: const Text(
                                                                  "取消")),
                                                          TextButton(
                                                              onPressed: () =>
                                                                  Navigator.pop(
                                                                      dc, true),
                                                              child: const Text(
                                                                  "撤扫",
                                                                  style: TextStyle(
                                                                      color: Colors
                                                                          .redAccent)))
                                                        ]));
                                            if (yes == true)
                                              await _act("unscan", {
                                                "partNo": item["partNo"],
                                                "barcode": c,
                                                "rowIdx": items.indexOf(item)
                                              });
                                          }
                                        : null,
                                    child: Chip(
                                        label: Text(
                                            "${isEm ? "⚠" : ""}${boxQs[c] != null && boxQs[c]! > 0 ? "$c·${_fmtInvNum(boxQs[c]!)}" : c}",
                                            style: const TextStyle(
                                                fontSize: 10,
                                                color: Colors.white)),
                                        backgroundColor: isEm
                                            ? Colors.deepOrange
                                            : (transferred
                                                ? Colors.green.shade700
                                                : Colors.green),
                                        padding: EdgeInsets.zero,
                                        labelPadding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical:
                                                2), // ㉖v247 Chip默认labelPadding水平各8是变宽主凶(v209加·件数后3列挤成2列),收到5;件数信息保留不砍
                                        visualDensity: VisualDensity.compact));
                              }),
                            ]),
                            // ㊴v349 跳过行复活出口：货真到了→恢复备料清标记，重新开放扫码（服务端 unskip）
                            if (st == 'accepted' && isWh && skipped && !transferred)
                              Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                              foregroundColor: Colors.teal,
                                              minimumSize: const Size(0, 32),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10)),
                                          onPressed: _busy
                                              ? null
                                              : () async {
                                                  final yes =
                                                      await showDialog<bool>(
                                                          context: context,
                                                          builder: (dc) =>
                                                              AlertDialog(
                                                                  title: const Text(
                                                                      "恢复备料？"),
                                                                  content: Text(
                                                                      "行 ${item["partNo"]} 已标记无货跳过。恢复后重新开放扫码发料。"),
                                                                  actions: [
                                                                    TextButton(
                                                                        onPressed: () =>
                                                                            Navigator.pop(
                                                                                dc,
                                                                                false),
                                                                        child: const Text(
                                                                            "取消")),
                                                                    TextButton(
                                                                        onPressed: () =>
                                                                            Navigator.pop(
                                                                                dc,
                                                                                true),
                                                                        child: const Text(
                                                                            "恢复"))
                                                                  ]));
                                                  if (yes == true)
                                                    await _act("unskip", {
                                                      "partNo": item["partNo"],
                                                      "rowIdx":
                                                          items.indexOf(item)
                                                    });
                                                },
                                          icon: const Icon(Icons.restore,
                                              size: 15),
                                          label: const Text("恢复备料",
                                              style:
                                                  TextStyle(fontSize: 12))))),
                            if (st == 'pending' &&
                                isOwner &&
                                List<Map>.from(_r["items"] ?? []).length > 1)
                              Align(
                                  alignment: Alignment.centerRight,
                                  child: IconButton(
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.delete_outline,
                                          size: 18, color: Colors.redAccent),
                                      tooltip: "删除本行",
                                      onPressed: _busy
                                          ? null
                                          : () async {
                                              final yes = await showDialog<
                                                      bool>(
                                                  context: context,
                                                  builder: (dc) => AlertDialog(
                                                          title: const Text(
                                                              "删除该行？"),
                                                          content: Text(
                                                              "删除零件 ${item["partNo"]}×${item["qty"]}"),
                                                          actions: [
                                                            TextButton(
                                                                onPressed: () =>
                                                                    Navigator.pop(
                                                                        dc,
                                                                        false),
                                                                child:
                                                                    const Text(
                                                                        "取消")),
                                                            TextButton(
                                                                onPressed: () =>
                                                                    Navigator.pop(
                                                                        dc,
                                                                        true),
                                                                child: const Text(
                                                                    "删除",
                                                                    style: TextStyle(
                                                                        color: Colors
                                                                            .red)))
                                                          ]));
                                              if (yes == true)
                                                await _act("delitem",
                                                    {"partNo": item["partNo"]});
                                            })),
                            _buildSuggest(item, transferred || skipped),
                            if (st == 'accepted' &&
                                isWh &&
                                !transferred &&
                                !skipped)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Row(children: [
                                  Expanded(
                                      child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.teal,
                                        foregroundColor: Colors.white,
                                        disabledBackgroundColor:
                                            Colors.grey.shade300,
                                        minimumSize: const Size(0, 36),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8)),
                                    onPressed:
                                        (_busy || got <= 0 || _to.isEmpty)
                                            ? null
                                            : () => _transferRow(item),
                                    icon: const Icon(Icons.sync, size: 16),
                                    label: Text(
                                        got <= 0
                                            ? "转MES出库"
                                            : (got < qty
                                                ? "转 ${_fmtInvNum(got)} 件(短装)"
                                                : "转MES出库"),
                                        style: const TextStyle(fontSize: 12)),
                                  )),
                                  const SizedBox(width: 8),
                                  Expanded(
                                      child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.grey.shade700,
                                        minimumSize: const Size(0, 36),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8)),
                                    onPressed:
                                        _busy ? null : () => _skipRow(item),
                                    icon: const Icon(Icons.skip_next, size: 16),
                                    label: const Text("无货跳过",
                                        style: TextStyle(fontSize: 12)),
                                  )),
                                ]),
                              ),
                            // ㊴v349 签收后补账出口：done/closed 单上「未转MES却挂着已扫框」的异常行
                            // （跳过闸上线前的历史脏数据）——实物已走→补转回写；实物没走→补退回
                            if ((st == 'done' || st == 'closed') &&
                                isWh &&
                                !transferred &&
                                got > 0)
                              Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Row(children: [
                                    Expanded(
                                        child: ElevatedButton.icon(
                                            style: ElevatedButton.styleFrom(
                                                backgroundColor:
                                                    Colors.orange.shade700,
                                                foregroundColor: Colors.white,
                                                minimumSize: const Size(0, 34),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8)),
                                            onPressed: _busy
                                                ? null
                                                : () => _postTransferRow(
                                                    item,
                                                    items.indexOf(item)),
                                            icon: const Icon(
                                                Icons.playlist_add_check,
                                                size: 15),
                                            label: const Text("补转回写",
                                                style:
                                                    TextStyle(fontSize: 12)))),
                                    const SizedBox(width: 8),
                                    Expanded(
                                        child: OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                                foregroundColor:
                                                    Colors.redAccent,
                                                minimumSize: const Size(0, 34),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8)),
                                            onPressed: _busy
                                                ? null
                                                : () => _postReturnRow(
                                                    item,
                                                    items.indexOf(item),
                                                    codes),
                                            icon: const Icon(
                                                Icons.undo,
                                                size: 15),
                                            label: const Text("补退回",
                                                style:
                                                    TextStyle(fontSize: 12)))),
                                  ])),
                          ])),
                ),
              );
            }),
            if (history.isNotEmpty) ...[
              const SizedBox(height: 4),
              const Text("流转记录",
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
              ...history.map((h) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                        "${reqTimeLocal(h["time"])}  ${h["by"]}：${h["text"]}",
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey)),
                  )),
            ],
          ])),
          const SizedBox(height: 8),
          // 底部动作条
          if (st == 'pending' && aLocked && aName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                  "📌 本单已指定 $aName 备料${Auth.user?.id == aId ? "（就是你，请尽快接单）" : "，超时未接将放开给全部仓管"}",
                  style: TextStyle(
                      fontSize: 12,
                      color: Auth.user?.id == aId
                          ? Colors.deepOrange
                          : const Color(0xFF3949AB))),
            ),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (st == 'pending' && Auth.isAdmin) ...[
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 92),
                  child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF3949AB)),
                      onPressed: _busy ? null : _reassign,
                      icon: const Icon(Icons.swap_horiz, size: 16),
                      label: Text(aName.isEmpty ? "指定" : "转派"))),
            ],
            if (st == 'pending' && isWh) ...[
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 92),
                  child: OutlinedButton.icon(
                      style:
                          OutlinedButton.styleFrom(foregroundColor: Colors.red),
                      onPressed: (_busy || assignBlocked)
                          ? null
                          : () async {
                              final reason = await _askReason("拒单原因");
                              if (reason != null)
                                await _act("reject", {"reason": reason});
                            },
                      icon: const Icon(Icons.block, size: 16),
                      label: const Text("拒单"))),
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 150),
                  child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF515BD4),
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: Colors.grey.shade300),
                      onPressed: (_busy || assignBlocked)
                          ? null
                          : () => _act("accept"),
                      icon: const Icon(Icons.how_to_reg),
                      label: Text(assignBlocked ? "已指定 $aName" : "接单备料"))),
            ],
            if ((st == 'pending' || st == 'accepted') &&
                (isOwner || Auth.isAdmin))
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 92),
                  child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.deepOrange),
                      onPressed: _busy
                          ? null
                          : () async {
                              final note = await _askReason(st == 'accepted'
                                  ? "催备料（可写哪个零件急用）"
                                  : "催接单（可补充说明）");
                              if (note == null || !mounted)
                                return; // ㉖v98b 同款守卫：弹窗关闭后 setState 防崩
                              setState(() => _busy = true);
                              final res = await AuthApi.reqAction(
                                  _r["id"].toString(), "urge", {"note": note});
                              if (!mounted) return;
                              setState(() => _busy = false);
                              widget.toast(
                                  res["ok"] == true
                                      ? "已催，仓管会收到通知"
                                      : (res["msg"] ?? "催单失败").toString(),
                                  err: res["ok"] != true);
                              if (res["ok"] == true && res["req"] is Map)
                                setState(() {
                                  _r = Map.from(res["req"] as Map);
                                  _rev = (_r["rev"] as num?)?.toInt() ??
                                      _rev; // ㉖v208 版本基准同步
                                });
                            },
                      icon: const Icon(Icons.alarm, size: 16),
                      label: Text(st == 'accepted' ? "催备料" : "催接单"))),
            // ㊴v349 取消新规（用户 12-23 拍板）：已接单且有已扫框的单，物料员只能「申请取消」，
            // 仓管/管理员审批同意才执行回滚；未接单/零扫码单照旧直接取消。有在途 AGV 时服务端全员硬拦。
            if (_r["cancelReq"] is Map) ...[
              // 审批中徽标 + 角色分流按钮
              Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.orange.shade200)),
                  child: Text(
                      "⏳ 取消申请审批中：${(_r["cancelReq"] as Map)["name"] ?? ""}${((_r["cancelReq"] as Map)["reason"] ?? "").toString().isNotEmpty ? "（${(_r["cancelReq"] as Map)["reason"]}）" : ""}",
                      style: TextStyle(
                          fontSize: 12, color: Colors.orange.shade900))),
              if (isOwner || Auth.isAdmin)
                ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 92),
                    child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.grey.shade700),
                        onPressed: _busy
                            ? null
                            : () => _act("cancelwithdraw"),
                        icon: const Icon(Icons.undo, size: 16),
                        label: const Text("撤回申请"))),
              if (isWh || Auth.isAdmin) ...[
                ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 92),
                    child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red,
                            foregroundColor: Colors.white),
                        onPressed: _busy
                            ? null
                            : () async {
                                final yes = await showDialog<bool>(
                                    context: context,
                                    builder: (dc) => AlertDialog(
                                            title: const Text("同意取消？"),
                                            content: const Text(
                                                "批准后已扫框自动退回货架账本，单据作废。"),
                                            actions: [
                                              TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(dc, false),
                                                  child: const Text("再想想")),
                                              TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(dc, true),
                                                  child: const Text("同意取消",
                                                      style: TextStyle(
                                                          color: Colors.red)))
                                            ]));
                                if (yes == true)
                                  await _act("cancel",
                                      {"reason": "审批同意取消申请"});
                              },
                        icon: const Icon(Icons.check, size: 16),
                        label: const Text("同意取消"))),
                ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 92),
                    child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.teal),
                        onPressed: _busy
                            ? null
                            : () async {
                                final why =
                                    await _askReason("驳回取消申请（可写原因）");
                                if (why == null || !mounted) return;
                                await _act(
                                    "cancelreject", {"reason": why});
                              },
                        icon: const Icon(Icons.block, size: 16),
                        label: const Text("驳回"))),
              ],
            ] else if ((st == 'pending' || st == 'accepted') &&
                (isOwner || Auth.isAdmin || isWh))
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 92),
                  child: OutlinedButton.icon(
                      style:
                          OutlinedButton.styleFrom(foregroundColor: Colors.red),
                      onPressed: _busy
                          ? null
                          : () async {
                              // 物料员对「已接单+有已扫框」的单=申请制（服务端同判据兜底）
                              final needApply = st == 'accepted' &&
                                  isOwner &&
                                  !isWh &&
                                  !Auth.isAdmin &&
                                  List<Map>.from(_r["items"] ?? [])
                                      .any((i) => _issuedQtyOf(i) > 0);
                              if (needApply) {
                                final why = await _askReason(
                                    "申请取消（仓管审批后执行，可写原因）");
                                if (why == null || !mounted) return;
                                await _act("cancel", {"reason": why});
                              } else {
                                await _act("cancel");
                              }
                            },
                      icon: const Icon(Icons.close, size: 16),
                      label: Text(st == 'accepted' &&
                              isOwner &&
                              !isWh &&
                              !Auth.isAdmin &&
                              List<Map>.from(_r["items"] ?? [])
                                  .any((i) => _issuedQtyOf(i) > 0)
                          ? "申请取消"
                          : "取消"))), // ㊶v356 按钮短文案省宽度（12-24 用户：两按钮占位太大）
            // ㉖v98 关闭订单：备料中且已扫了框但决定不发（货将自动退回货架+返架联动），给单子一个体面出口
            // ㊶v356 与「取消」语义不同不合并：取消=整单作废（物料员申请制，未发行走"取消"留痕）；
            // 关闭=仓管已拣部分货决定不发的体面出口（未处理行自动跳过）。两按钮并排曾让用户以为重复（12-24）。
            if (st == 'accepted' &&
                isWh &&
                List<Map>.from(_r["items"] ?? []).any(
                    (i) => _issuedQtyOf(i) > 0 && i["transferred"] != true))
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 84),
                  child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF6D4C41)),
                      onPressed: _busy ? null : _closeOrder,
                      icon: const Icon(Icons.factory_outlined, size: 16),
                      label: const Text("关闭"))), // ㊶v356 短文案省宽度，确认窗内仍有完整语义说明
            if (st == 'ready' && (isOwner || Auth.can("receive_confirm")))
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 150),
                  child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          foregroundColor: Colors.white),
                      onPressed: _busy
                          ? null
                          : () async {
                              final yes = await showDialog<bool>(
                                  context: context,
                                  builder: (dctx) => AlertDialog(
                                          title: const Text("确认收货"),
                                          content:
                                              Text("确认已收到 ${_r["no"]} 的全部物料？"),
                                          actions: [
                                            TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(dctx, false),
                                                child: const Text("取消")),
                                            TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(dctx, true),
                                                child: const Text("确认收到"))
                                          ]));
                              if (yes == true) await _act("confirm");
                            },
                      icon: const Icon(Icons.done_all),
                      label: const Text("确认收到货物"))),
            if (widget.onAgain != null &&
                Auth.can(
                    "requisition") && // ㉖v98c 再来一单=下单动作：无领料下单权限（仓管/检验员）不显示（10/29 用户拍板）
                List<Map>.from(_r["items"] ?? []).isNotEmpty)
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 110),
                  child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF00897B)),
                      onPressed: () {
                        final rq = _r;
                        Navigator.pop(context, false);
                        widget.onAgain!.call(rq); // 先关详情再开预填新建，避免双层弹层
                      },
                      icon: const Icon(Icons.replay, size: 16),
                      label: const Text("再来一单"))),
            // ㉖v137 短装追补：已签收单存在缺口行（实发<申请）→ 只按各行"缺多少"预填新建，
            // 区别于再来一单（整单原量）——防把已发够的部分重复领（9% 短装行此前无人追补）
            if (widget.onAgain != null &&
                Auth.can("requisition") &&
                st == 'done' &&
                List<Map>.from(_r["items"] ?? []).any((e) {
                  final need = (e["qty"] as num?)?.toDouble() ?? 0;
                  return need > 0 && _issuedQtyOf(e) + 1e-6 < need;
                }))
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 110),
                  child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFE65100)),
                      onPressed: () {
                        final gap = <Map>[];
                        for (final e in List<Map>.from(_r["items"] ?? [])) {
                          final need = (e["qty"] as num?)?.toDouble() ?? 0;
                          final got = _issuedQtyOf(e);
                          final left = need - got;
                          if (need > 0 && left > 1e-6)
                            gap.add(
                                {"partNo": e["partNo"], "qty": left.round()});
                        }
                        final rq = {"items": gap};
                        Navigator.pop(context, false);
                        widget.onAgain!
                            .call(rq); // 缺口行走预填通道（件数→框数换算复用 _again 既有逻辑）
                      },
                      icon: const Icon(Icons.add_task, size: 16),
                      label: const Text("补齐缺口"))),
            ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 92),
                child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, st != _r["status"]),
                    child: const Text("关闭"))),
          ]),
        ]),
      ),
    );
  }

  Future<String?> _askReason(String title) async {
    final ctrl = TextEditingController();
    final v = await showDialog<String>(
        context: context,
        builder: (dctx) => AlertDialog(
              title: Text(title),
              content: SizedBox(
                  width: 280,
                  child: TextField(
                      controller: ctrl,
                      autofocus: true,
                      decoration:
                          const InputDecoration(border: OutlineInputBorder()))),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dctx),
                    child: const Text("取消")),
                ElevatedButton(
                    onPressed: () => Navigator.pop(dctx, ctrl.text.trim()),
                    child: const Text("确定"))
              ],
            ));
    ctrl.dispose();
    return v;
  }

  /// ㊴v349 签收后补转回写：填 MES 手工调拨单号→服务端逐码核验→补记三处账。
  /// MES 不可达时管理员可「人工确认」兜底（留痕）；普通仓管被拒则提示先恢复 MES。
  Future<void> _postTransferRow(Map item, int rowIdx) async {
    final mesNo = await _askReason("补转回写：填写 MES 调拨单号");
    if (mesNo == null || mesNo.isEmpty) return;
    final body = {
      "partNo": item["partNo"],
      "rowIdx": rowIdx,
      "mesNo": mesNo
    };
    final res = await AuthApi.reqAction(
        _r["id"].toString(), "posttransfer", {...body, "baseRev": _rev});
    if (!mounted) return;
    if (res["ok"] == true) {
      await _act("posttransfer", body); // 幂等重放只为走统一刷新/toast 通道（服务端重复补转直接200）
      return;
    }
    if (res["_status"] == 409 && res["code"] == "stale") {
      await _act("posttransfer", body); // 让 _act 统一处理 409 红条
      return;
    }
    final msg = (res["msg"] ?? "操作失败").toString();
    if (Auth.isAdmin && msg.contains("人工确认")) {
      final yes = await showDialog<bool>(
          context: context,
          builder: (dc) => AlertDialog(
                  title: const Text("MES 核验不可达"),
                  content: Text("$msg\n\n确认实物已调拨、以管理员身份人工确认补转？（留痕「人工确认·MES未核实」）"),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dc, false),
                        child: const Text("取消")),
                    TextButton(
                        onPressed: () => Navigator.pop(dc, true),
                        child: const Text("人工确认补转",
                            style: TextStyle(color: Colors.redAccent)))
                  ]));
      if (yes == true)
        await _act("posttransfer", {...body, "manualConfirm": true});
      return;
    }
    widget.toast(msg);
  }

  /// ㊴v349 签收后补退回：选一个已扫标签退回货架账本（实物其实没发出的框）
  Future<void> _postReturnRow(Map item, int rowIdx, List<String> codes) async {
    if (codes.isEmpty) {
      widget.toast("该行没有已发标签");
      return;
    }
    String? pick = codes.length == 1 ? codes.first : null;
    if (pick == null) {
      pick = await showDialog<String>(
          context: context,
          builder: (dc) => SimpleDialog(
                  title: const Text("选择要退回的标签"),
                  children: codes
                      .map((c) => SimpleDialogOption(
                          onPressed: () => Navigator.pop(dc, c),
                          child: Text(c)))
                      .toList()));
    }
    if (pick == null || !mounted) return;
    final yes = await showDialog<bool>(
        context: context,
        builder: (dc) => AlertDialog(
                title: Text("补退回 $pick？"),
                content: const Text("该框将退回货架账本（原货位复挂），行保持已跳过状态。仅适用于实物未发出的框。"),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dc, false),
                      child: const Text("取消")),
                  TextButton(
                      onPressed: () => Navigator.pop(dc, true),
                      child: const Text("退回",
                          style: TextStyle(color: Colors.redAccent)))
                ]));
    if (yes == true)
      await _act("postreturn", {
        "partNo": item["partNo"],
        "rowIdx": rowIdx,
        "barcode": pick
      });
  }
}

// ---------- 消息中心：本人最近历史通知（只读，不影响未读横幅） ----------
class MsgCenterPage extends StatefulWidget {
  const MsgCenterPage({super.key});
  @override
  State<MsgCenterPage> createState() => _MsgCenterPageState();
}

class _MsgCenterPageState extends State<MsgCenterPage> {
  List<Map> _msgs = [];
  bool _loading = true;
  String _err = "";

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = "";
    });
    final r = await AuthApi.notificationsHistory(limit: 50);
    if (!mounted) return;
    if (r["ok"] == true) {
      // ㉖v50 三级排序：未处理车辆告警 > 未读 > 普通已读；组内时间倒序
      final list = List<Map>.from(r["notifications"] ?? []);
      int rank(Map m) {
        final t = m["type"]?.toString() ?? "";
        final txt = m["text"]?.toString() ?? "";
        final resolved =
            txt.startsWith("✅") || txt.contains("已恢复") || txt.contains("已认领");
        if (t == "car_alarm" && !resolved) return 0;
        return m["read"] != true ? 1 : 2;
      }

      list.sort((a, b) {
        final ra = rank(a), rb = rank(b);
        if (ra != rb) return ra - rb;
        return (b["time"] ?? "")
            .toString()
            .compareTo((a["time"] ?? "").toString());
      });
      setState(() {
        _msgs = list;
        _loading = false;
      });
    } else
      setState(() {
        _loading = false;
        _err = (r["msg"] ?? "加载失败").toString();
      });
  }

  static const _typeIcon = {
    "req_new": Icons.assignment_add,
    "req_accept": Icons.how_to_reg,
    "req_reject": Icons.block,
    "req_ready": Icons.inventory_2,
    "req_ready_wh": Icons.inventory,
    "req_done": Icons.check_circle,
    "req_cancel": Icons.cancel,
    "req_timeout": Icons.hourglass_empty,
    "req_reassign": Icons.swap_horiz,
    "req_arrive": Icons.local_shipping,
    "req_urge": Icons.alarm,
    "car_alarm": Icons.error,
  };

  String _dayOf(String t) {
    final d = DateTime.tryParse(t);
    if (d == null) return "";
    final now = DateTime.now();
    final day0 = DateTime(now.year, now.month, now.day);
    final dd = DateTime(d.year, d.month, d.day);
    final diff = day0.difference(dd).inDays;
    if (diff <= 0) return "今天";
    if (diff == 1) return "昨天";
    if (diff < 7) return "${diff}天前";
    return "${d.month}月${d.day}日";
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7FA),
      appBar: AppBar(
          title: const Text("消息中心", style: TextStyle(fontSize: 16)),
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _load)
          ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Text(_err, style: const TextStyle(color: Colors.red)))
              : _msgs.isEmpty
                  ? const Center(
                      child: Text("暂无消息", style: TextStyle(color: Colors.grey)))
                  : ListView.builder(
                      padding: const EdgeInsets.all(10),
                      itemCount: _msgs.length,
                      itemBuilder: (_, i) {
                        final m = _msgs[i];
                        final tp = m["type"]?.toString() ?? "";
                        final t = (m["time"] ?? "").toString();
                        final urgent = i == 0 &&
                            tp == 'car_alarm' &&
                            !(m["text"]?.toString() ?? "").startsWith("✅");
                        final unread = m["read"] != true;
                        String dayHdr = "";
                        if (i == 0 ||
                            _dayOf(t) !=
                                _dayOf(
                                    (_msgs[i - 1]["time"] ?? "").toString())) {
                          dayHdr = _dayOf(t);
                        }
                        return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (dayHdr.isNotEmpty)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(4, 10, 4, 2),
                                  child: Text(dayHdr,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.blueGrey)),
                                ),
                              Card(
                                  margin:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  color:
                                      urgent ? const Color(0xFFFFEBEE) : null,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      side: urgent
                                          ? const BorderSide(
                                              color: Color(0xFFD32F2F),
                                              width: 1.2)
                                          : BorderSide.none),
                                  child: ListTile(
                                    leading: CircleAvatar(
                                        backgroundColor: urgent
                                            ? const Color(0xFFD32F2F)
                                                .withOpacity(0.15)
                                            : tp == 'req_arrive'
                                                ? Colors.orange.shade100
                                                : const Color(0xFFE8EAF6),
                                        child: Icon(
                                            _typeIcon[tp] ??
                                                Icons.notifications_none,
                                            size: 20,
                                            color: urgent
                                                ? const Color(0xFFD32F2F)
                                                : tp == 'req_arrive'
                                                    ? Colors.deepOrange
                                                    : const Color(0xFF3949AB))),
                                    title: Text(m["text"]?.toString() ?? "",
                                        style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: unread
                                                ? FontWeight.w600
                                                : FontWeight.normal,
                                            color: unread
                                                ? Colors.black87
                                                : Colors.black54)),
                                    subtitle: Text(reqTimeLocal(t),
                                        style: const TextStyle(
                                            fontSize: 11, color: Colors.grey)),
                                    trailing: unread
                                        ? Container(
                                            width: 8,
                                            height: 8,
                                            decoration: BoxDecoration(
                                                color: urgent
                                                    ? const Color(0xFFD32F2F)
                                                    : Colors.blueAccent,
                                                borderRadius:
                                                    BorderRadius.circular(4)))
                                        : null,
                                    isThreeLine: false,
                                    dense: true,
                                  )),
                            ]);
                      }),
    );
  }
}

// ---------- ㉖v52 备料排队看板：物料员"我排第几、谁在备料、前面还有谁"一屏看清 ----------
class _QueueBoardSheet extends StatefulWidget {
  final String myId; // 本人某未完单号；空=仓管/管理员全景视角
  const _QueueBoardSheet({required this.myId});
  @override
  State<_QueueBoardSheet> createState() => _QueueBoardSheetState();
}

class _QueueBoardSheetState extends State<_QueueBoardSheet> {
  Map? _q;
  bool _loading = true;
  String _err = "";
  bool _expandAll = false; // ㉖v52 长队列默认折叠（前3+我的附近），点头部芯片展开
  bool _boardOpen = false; // ㉖v238 安灯卡默认只看主行一句话，点整行展开详情（热区大，戴手套好点）

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = "";
    });
    final r = await AuthApi.reqQueue(my: widget.myId);
    if (!mounted) return;
    if (r["ok"] == true) {
      setState(() {
        _q = r["board"] as Map?;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _err = (r["msg"] ?? "加载失败").toString();
      });
    }
  }

  String _dur(dynamic min) {
    final m = (min as num?)?.toInt();
    if (m == null) return "—";
    if (m < 1) return "刚刚";
    if (m < 60) return "$m 分钟";
    if (m < 1440) {
      final h = (m / 60).floor(), mm = m % 60;
      return mm == 0 ? "$h 小时" : "$h 小时 $mm 分";
    }
    final d = (m / 1440).floor(), h = ((m % 1440) / 60).floor();
    return h == 0 ? "$d 天" : "$d 天 $h 小时"; // ㉖v52 超一天按"天 小时"，不再显示 405 小时
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.of(context).viewInsets.top),
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.94),
        decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()))
            : _err.isNotEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child:
                        Text(_err, style: const TextStyle(color: Colors.red)))
                : Column(children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                      child: Row(children: [
                        const Text("备料排队看板",
                            style: TextStyle(
                                fontSize: 17, fontWeight: FontWeight.bold)),
                        const Spacer(),
                        TextButton.icon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text("刷新")),
                        IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close)),
                      ]),
                    ),
                    _head(),
                    Expanded(
                        child: ListView(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                            children: _rows())),
                  ]),
      ),
    );
  }

  Widget _head() {
    final q = _q ?? const {};
    final rank = (q["rank"] as num?)?.toInt();
    final total = (q["total"] as num?)?.toInt() ?? 0;
    final agv = (q["agvActive"] as num?)?.toInt() ?? 0;
    final agvBlocked = (q["agvBlocked"] as num?)?.toInt() ?? 0; // ㉖v202 车队被挡任务数
    final agvBlockedMaxMin =
        (q["agvBlockedMaxMin"] as num?)?.toInt() ?? 0; // 最长被挡分钟
    final agvWorstRsn = (q["agvWorstRsn"] ?? "").toString(); // 最堵原因
    // ㉖v226 失败上卡：头部此前只报"在跑 N 个"，失败只在带单号的卡片上——无单号叫车失败全静默。
    // 服务端已并入头部（含无单号项，24小时窗），此处如实展示"错误信息+持续影响时间"。
    final agvFail = (q["agvFail"] as num?)?.toInt() ?? 0;
    final agvFailMaxMin = (q["agvFailMaxMin"] as num?)?.toInt() ?? 0;
    final agvWorstFailRsn = (q["agvWorstFailRsn"] ?? "").toString();
    final eta = (q["etaMin"] as num?)?.toInt();
    final serving = List<Map>.from(q["servingNow"] ?? []);
    final isMine = rank != null;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: const Color(0xFFF0F4FF),
          borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isMine)
            Row(children: [
              Text("你排在第 ",
                  style:
                      const TextStyle(fontSize: 15, color: Color(0xFF3F51B5))),
              Text("$rank",
                  style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF3F51B5))),
              Text(" 号 · 共 $total 单在队",
                  style:
                      const TextStyle(fontSize: 15, color: Color(0xFF3F51B5))),
            ])
          else
            Row(children: [
              const Text("当前在队 ",
                  style: TextStyle(fontSize: 15, color: Color(0xFF3F51B5))),
              Text("$total",
                  style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF3F51B5))),
              const Text(" 单（全景视角）",
                  style: TextStyle(fontSize: 15, color: Color(0xFF3F51B5))),
            ]),
          if (eta != null && eta > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text("⏳ 预计 ${_dur(eta)} 后轮到你（按近期备料实测均时估算）",
                  style: const TextStyle(
                      fontSize: 12.5, color: Color(0xFF5C6BC0))),
            ),
          if (serving.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _servingLine(serving),
            )
          else if (total > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: const Text("🕐 暂无仓管接单，稍候或催单提醒",
                  style: TextStyle(fontSize: 13.5, color: Color(0xFFE65100))),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
                // ㉖v226 有失败时底行直接带失败数（旧版只报"在跑N"，失败在暗处）
                agvFail > 0
                    ? "🤖 仓库在跑 $agv 个 AGV 搬运任务 · $agvFail 个失败"
                    : "🤖 仓库在跑 $agv 个 AGV 搬运任务",
                style: TextStyle(
                    fontSize: 12,
                    color:
                        agvFail > 0 ? const Color(0xFFC62828) : Colors.grey)),
          ),
          // ㉖v226 失败告警行：错误信息+持续时长上头部（含无领料单号的采集/返架/检验搬运失败），
          // 与"被挡"分开：被挡=排队等车，失败=下发被拒需要人处置（重叫或人工搬）。
          if (agvFail > 0)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                  "🚧 $agvFail 个搬运任务下发失败"
                  "${agvWorstFailRsn.isNotEmpty ? "（最久 ${_dur(agvFailMaxMin)}·$agvWorstFailRsn）" : "（最久 ${_dur(agvFailMaxMin)}）"}",
                  style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFC62828),
                      fontWeight: FontWeight.w600)),
            ),
          // ㉖v237 安灯化被挡卡（顶尖工厂看板三问：为何挡/挡哪些/好转没）——替换 v202 单行告警
          if (agvBlocked > 0)
            _andonCard(q, agvBlocked, agvBlockedMaxMin, agvWorstRsn),
        ],
      ),
    );
  }

  // ㉖v238 安灯被挡卡·定稿"一句话 + 一次点开"（用户：简单易懂、布局合理、人性化）：
  //   主行=信号灯+一句话（含车队根因，2秒读完该不该管），整行可点开；点开=四小块：
  //   卡点(一行文本)、车队实况(红=故障中实时增长/灰=刚修好定格不吵/有人处理中)、
  //   等车清单(一行一框)、近6h趋势(带人话说明)。
  //   死规矩：一台车一行、红前灰后、主行只留"最长X分"一个数字、车故障但没挡活不进主行、
  //   无故障时安抚性显示"车都在忙"（区分"活多车少"与"车队出事"，免仓管白查设备）。
  //   数据= q["agvBoard"]（服务端纯读取 alarm→recover 配对，旧端无字段降级旧单行不崩）。
  Widget _andonCard(Map q, int blocked, int maxMin, String worstRsn) {
    final ab = (q["agvBoard"] as Map?) ?? const {};
    final light = (ab["light"] ?? "").toString();
    final byRsn = List<Map>.from(ab["byRsn"] ?? []);
    final detail = List<Map>.from(ab["detail"] ?? []);
    final trend = List<Map>.from(ab["trend"] ?? []);
    final dir = (ab["trendDir"] ?? "").toString();
    final delta = (ab["trendDeltaMin"] as num?)?.toInt() ?? 0;
    final liveMin = (ab["liveMin"] as num?)?.toInt() ?? 0; // ㉖v290 当前正在被挡的实时分钟合计
    final cp = (ab["carPool"] as Map?) ?? const {};
    final act = List<Map>.from(cp["act"] ?? []);
    final rec = List<Map>.from(cp["rec"] ?? []);
    final hint = (cp["hint"] ?? "ok").toString();
    final lc = light == 'red'
        ? const Color(0xFFC62828)
        : light == 'yellow'
            ? const Color(0xFFEF6C00)
            : const Color(0xFF2E7D32);
    // —— 主行一句话：状态 + 挡了多少 + 为什么（车队根因进主行是"该不该去查车"的决策关键）——
    final lead = light == 'red'
        ? '🔴'
        : light == 'yellow'
            ? '🟡'
            : '🟢';
    final why = act.isNotEmpty
        ? (hint == 'car_fault'
            ? '${act.length} 台车出故障（${act[0]["car"]} ${act[0]["rsn"]} ${_dur((act[0]["min"] as num?)?.toInt() ?? 0)}）'
            : '${act.length} 台车故障但没挡着活')
        : (blocked > 0 ? '车都在忙' : '');
    final mainLine = '$lead $blocked 单等车 · 最长 ${_dur(maxMin)}'
        '${why.isNotEmpty ? " · $why" : ""}';
    final maxT = trend
        .map((t) => (t["min"] as num?)?.toInt() ?? 0)
        .fold<int>(1, (a, b) => a > b ? a : b);
    // 卡点一行文本（保留"为什么挡"的分类，压成一行不占版面）
    final whyOne = byRsn.map((r) {
      final mm = (r["maxMin"] as num?)?.toInt() ?? 0;
      return '${r["rsn"]}×${(r["n"] as num?)?.toInt() ?? 0}${mm > 0 ? "(最久${_dur(mm)})" : ""}';
    }).join('  ·  ');
    return Container(
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: lc.withOpacity(0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: lc.withOpacity(0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 主行整行可点=展开/收起（热区大，车间戴手套也好点）
          InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _boardOpen = !_boardOpen),
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(children: [
                    Expanded(
                        child: Text(mainLine,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: lc,
                                height: 1.3))),
                    Icon(_boardOpen ? Icons.expand_less : Icons.expand_more,
                        size: 18, color: lc),
                  ]))),
          if (_boardOpen)
            Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 9),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // —— 块① 卡点：一行文本说清"为什么挡"（区分等车/通道堵/指定台占用）——
                      if (whyOne.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Text('🧩 卡点：$whyOne',
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.blueGrey,
                                    height: 1.3))),
                      // —— 块② 车队实况（只在有故障时出现；红=故障中，灰=刚修好）——
                      if (act.isNotEmpty || rec.isNotEmpty) ...[
                        const Text('🚗 车队',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.blueGrey)),
                        ...act.take(3).map((c) => Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                                '🚨 ${c["car"]} ${(c["rsn"] ?? "").toString()} · ${c["open"] == true ? "故障中 ${_dur((c["min"] as num?)?.toInt() ?? 0)}${c["acked"] == true ? "（有人处理中）" : ""}" : "已恢复 ${_dur((c["min"] as num?)?.toInt() ?? 0)}"}${c["flap"] == true && (c["segN"] as num? ?? 0) >= 2 ? " · 反复抖动×${c["segN"]}·累计${_dur((c["totMin"] as num?)?.toInt() ?? 0)}" : ""}',
                                style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFFC62828),
                                    fontWeight: FontWeight.w600,
                                    height: 1.35)))),
                        if (act.length > 3)
                          Text('…另有 ${act.length - 3} 台（详见消息中心）',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Colors.black45)),
                        ...rec.map((c) => Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                                '✅ ${c["car"]} 已恢复 · 停了 ${_dur((c["min"] as num?)?.toInt() ?? 0)}（${c["since"]}→${c["recAt"]}）',
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.black45,
                                    height: 1.35)))),
                      ],
                      // —— 块③ 等车清单：一行一框，标签/格位用等宽字体便于核对 ——
                      if (detail.isNotEmpty) ...[
                        const SizedBox(height: 7),
                        const Text('📦 等车清单',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.blueGrey)),
                        ...detail.take(8).map((d) => Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                                '· ${d["code"]} → ${d["dest"].toString().isEmpty ? "待分配" : d["dest"]} · 等 ${_dur((d["min"] as num?)?.toInt() ?? 0)}${(d["by"] ?? "").toString().isNotEmpty ? " · ${d["by"]}" : ""}',
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontFamily: "monospace",
                                    color: Colors.black87,
                                    height: 1.35)))),
                        if (detail.length > 8)
                          Text('…另有 ${detail.length - 8} 框',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Colors.black45)),
                      ],
                      // —— 块④ 近6h 趋势：柱 + 一句人话（不是裸数字）——
                      if (trend.isNotEmpty) ...[
                        const SizedBox(height: 7),
                        Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              const Text('📈 近6h ',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.blueGrey)),
                              ...trend.map((t) {
                                final m = (t["min"] as num?)?.toInt() ?? 0;
                                final h = maxT > 0 ? (m / maxT * 16) : 0.0;
                                return Padding(
                                    padding: const EdgeInsets.only(right: 2.5),
                                    child: Container(
                                        width: 7,
                                        height: (h < 2 ? 2 : h).toDouble(),
                                        color: lc.withOpacity(0.5)));
                              }),
                              const SizedBox(width: 5),
                              Expanded(
                                  child: Text(
                                      // ㉖v290 口径修正（现场截图实锤"比上小时少179分"误导）：
                                      // 方向=上一完整小时 vs 上上完整小时（服务端同口径改）；
                                      // "当前正在被挡X分"是实时未消化量，与小时趋势分开说，不再用不完整小时猜好坏。
                                      '${dir == 'improving' ? '↓ 上一小时比上上小时少 ${delta.abs()} 分' : dir == 'worsening' ? '↑ 上一小时比上上小时多 $delta 分' : '→ 小时环比平稳'}${liveMin > 0 ? ' · 当前正被挡 $liveMin 分' : ''}',
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: dir == 'improving'
                                              ? const Color(0xFF2E7D32)
                                              : dir == 'worsening'
                                                  ? const Color(0xFFC62828)
                                                  : Colors.blueGrey))),
                            ]),
                      ],
                    ])),
        ],
      ),
    );
  }

  // ㉖v52 一句话摘要：我的单正在被备料时优先播报，否则只报"几人几单在备"，不再罗列全队列
  Widget _servingLine(List<Map> serving) {
    final mine =
        serving.firstWhere((s) => s["mine"] == true, orElse: () => const {});
    if (mine.isNotEmpty) {
      return Text(
          "🔧 好消息：你的单正在备料！${mine["acceptedBy"]} 已备 ${_dur(mine["acceptedMin"])}",
          style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2E7D32)));
    }
    final who = serving
        .map((s) => (s["acceptedBy"] ?? "?").toString())
        .toSet()
        .toList();
    final head = who.take(2).join("、");
    return Text(
        "🔧 ${who.length} 位仓管在备料 · 共 ${serving.length} 单进行中"
        "${head.isEmpty ? "" : "（$head${who.length > 2 ? " 等" : ""}）"}",
        style: const TextStyle(fontSize: 13.5, color: Color(0xFF2E7D32)));
  }

  List<Widget> _rows() {
    final items = List<Map>.from((_q?["items"] as List?) ?? []);
    if (items.isEmpty)
      return [
        const Padding(
            padding: EdgeInsets.all(30),
            child: Center(
                child: Text("队列为空，没有待接单/备料中的单",
                    style: TextStyle(color: Colors.grey))))
      ];
    final rank = (_q?["rank"] as num?)?.toInt();
    final myPos = rank ?? (_q?["total"] as num?)?.toInt() ?? 0;
    // ㉖v52 默认折叠：前 3 单 + 我的单附近（±2）+ 备料中/下一个 永远可见
    final show = <int>{};
    for (final x in items) {
      final pos = (x["pos"] as num).toInt();
      if (!_expandAll &&
          pos > 3 &&
          (rank == null || (pos - myPos).abs() > 2) &&
          x["status"] != "accepted" &&
          x["mine"] != true &&
          !(rank != null && pos == rank + 1 && x["status"] == "pending"))
        continue;
      show.add(pos);
    }
    final hidden = items.length - show.length;
    final out = <Widget>[
      Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
          child: Row(children: [
            Text(_expandAll ? "完整排队序列（按下单先后）" : "关键队列（前3 + 我的附近）",
                style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: Colors.blueGrey)),
            const Spacer(),
            if (hidden > 0 || _expandAll)
              InkWell(
                  onTap: () => setState(() => _expandAll = !_expandAll),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      child: Text(
                          _expandAll ? "收起 ▴" : "展开全部 ${items.length} 单 ▾",
                          style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF1565C0),
                              fontWeight: FontWeight.bold))))
          ]))
    ];
    for (final x in items) {
      final pos = (x["pos"] as num).toInt();
      if (!show.contains(pos)) continue;
      final me = x["mine"] == true;
      final isNext =
          rank != null && x["pos"] == rank + 1 && x["status"] == "pending";
      final serving = x["status"] == "accepted";
      out.add(Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: me ? const Color(0xFFE8EAF6) : null,
        child: ListTile(
          dense: true,
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: serving
                ? const Color(0xFF2E7D32)
                : (x["rush"] == true
                    ? const Color(0xFFE65100)
                    : Colors.blueGrey),
            child: Text("${x["pos"]}",
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white)),
          ),
          title: Row(children: [
            Flexible(
              child: Text("${x["byName"]}${me ? "（我）" : ""} · ${x["no"]}",
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: me ? FontWeight.bold : FontWeight.normal)),
            ),
            if (x["rush"] == true)
              const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Text("🔥急",
                      style:
                          TextStyle(fontSize: 12, color: Color(0xFFE65100)))),
            // ㉖v316 排队老化已被调度器自动按急料处理（服务端组级口径判定）
            if (x["aged"] == true)
              const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Text("⏳升急",
                      style:
                          TextStyle(fontSize: 12, color: Color(0xFF8E24AA)))),
            if (isNext)
              const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Text("← 下一个",
                      style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF1565C0),
                          fontWeight: FontWeight.bold))),
          ]),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                serving
                    ? "🔧 ${x["acceptedBy"]} 备料中 · 已 ${_dur(x["acceptedMin"])}"
                    : "🕐 等待接单 ${_dur(x["waitMin"])}",
                style: const TextStyle(fontSize: 13),
              ),
              // ㉖v202 本单叫车卡点：这单派了 AGV 但车被挡(无空闲台等)/下发失败 → 仓管据此知"卡住是
              // 车队没腾车, 不是我方问题", 免误催/知找谁。仅本单确有异常叫车时显示。
              if (x["agvIssue"] is Map)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Builder(builder: (_) {
                    final ai = x["agvIssue"] as Map;
                    final rsn = (ai["rsn"] ?? "").toString();
                    final mm = (ai["min"] as num?)?.toInt() ?? 0;
                    final isFail = ai["kind"] == "fail";
                    return Text(
                        isFail
                            ? "🚧 叫车下发失败${rsn.isNotEmpty ? "·$rsn" : ""} · ${_dur(mm)}前"
                            : "🚧 叫车被挡${rsn.isNotEmpty ? "·$rsn" : ""} · 已 ${_dur(mm)}",
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: isFail
                                ? const Color(0xFFC62828)
                                : const Color(0xFFEF6C00)));
                  }),
                ),
            ],
          ),
          trailing: Text(serving ? "备料中" : (x["rush"] == true ? "急料待接" : "待接单"),
              style: TextStyle(
                  fontSize: 12.5,
                  color: serving ? const Color(0xFF2E7D32) : Colors.orange)),
        ),
      ));
    }
    return out;
  }
}
