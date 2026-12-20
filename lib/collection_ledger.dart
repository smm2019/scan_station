part of 'main.dart';

// ===================== 采集页顺手登记扩展：货位主档 / AGV自动分配 / 货位picker / WMAS任务参数 =====================
// 主档不建表：NB02 由编码规则生成（8区×16架×4层=512），空位 = 主档 − 账本占用；
// NB03 按"每排12格位"规划渲染，A-11/C-11 两排带手动加的第13格位。
final Set<String> _colCalled = {}; // 本会话已叫车的货位（防重复叫车）
final ValueNotifier<int> kAgvQueueTick = ValueNotifier(0); // ㉖ 叫车成功后广播刷新采集页队列

extension CollectionLedgerExt on _MainPageState {
  static const List<String> _lz = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];
  static Map<String, int> _gSlots = {}; // ⑮地面排格数覆盖（服务器拉取，缺省12）
  // ㉖v163 默认每排格数改取服务器 gndCols 参数（/api/ground-slots 的 def.cols）。旧版硬编码 12
  // 兜底，与现场"每排格数"配置参数不同源：B-13 配 18 格时，配置未拉到的竞态窗内只按 1~12 找位
  //（v122 注释记录的同一起事故：截图"空 -1/12"只画 12 格、13 号在账框不可见）。分配已收归服务端
  // 原子分格后本机算法仅兜底，仍须同源，否则服务器不可达时会少分格、把框挤到已有框的格上。
  static int _gndDefCols = 12;
  static int _lowTier = 3; // ㉖v80 入库常用层上限（服务器"调度策略"参数，1~4；AUTO分配硬约束层圈）
  static int nb03SlotMax(String prefix) => _gSlots[prefix] ?? _gndDefCols;

  ///NB02 全主档 512 格位（区→架→层顺序，兜底分配即按此"集满靠前排"）
  List<String> nb02MasterAll() {
    final out = <String>[];
    for (final z in _lz) {
      for (var r = 1; r <= 16; r++) {
        final rr = r.toString().padLeft(2, '0');
        for (var f = 1; f <= 4; f++) {
          out.add('NB02-$z-$rr-$f' + 'F');
        }
      }
    }
    return out;
  }

  Future<Map<String, List<String>>> _ledgerByLoc() async {
    final rows = await _isar.shelfPlacements.where().findAll();
    final map = <String, List<String>>{};
    for (final p in rows) {
      map.putIfAbsent(p.loc.toUpperCase(), () => []).add(p.goodsCode);
    }
    return map;
  }

  /// ㉖v99 选位弹层实时占用视图：服务器权威（账本 ∪ 他机预占），本机缓存仅作降级底。
  /// 旧版弹层只读本机 shelfPlacements（20 秒节流拉取），别机刚登记的格位显示为空可点，
  /// 点完推送才被服务器货位互斥闸拒——"看着空、点不动、过会儿才刷新"的困惑根因即此。
  Future<Map<String, List<String>>> _liveLocs() async {
    final byLoc = await _ledgerByLoc();
    try {
      final lv = await AuthApi.ledgerLocs(all: true);
      if (lv["ok"] == true && lv["byLoc"] is Map) {
        (lv["byLoc"] as Map).forEach((k, v) {
          final codes = (v as List).map((e) => e.toString()).toList();
          byLoc.update(k.toString(),
              (l) => [...l, ...codes.where((c) => !l.contains(c))],
              ifAbsent: () => codes);
        });
      }
    } catch (e) {
      LocalLog.err('选位实时占用·服务器不可达降级本机', e); // 离线：退回本机口径，弹层仍可用
    }
    return byLoc;
  }

  /// 常用层优先（层数上限=服务器参数 _lowTier）：候选里先取层号≤N的，层圈全占才退高层
  String? _preferLow3(List<String> cands) {
    for (final l in cands) {
      if (l.length >= 2) {
        final f = int.tryParse(l[l.length - 2]) ?? 9; // 编码末位是F，倒数第二位是层号
        if (f <= _lowTier) return l;
      }
    }
    return cands.isEmpty ? null : cands.first;
  }

  ///AGV 目标货位自动分配：①同零件已占的架内空位（同件同架，AGV整架取放最优）
  ///②同零件所在区的空架空位 ③全局顺序兜底（A-01-1F 起集满靠前）。无可分配返回 null。
  ///㉖v54 首选服务器原子预占（多PDA并发拿不同格，根治5~15秒撞位窗口）；仅网络不通降级本机口径
  Future<String?> nb02AutoAssign(String partNo,
      {String code = '', bool reShelf = false}) async {
    if (code.isNotEmpty) {
      try {
        final rv = await AuthApi.ledgerReserve(code, partNo, reShelf: reShelf);
        if (rv["ok"] == true && (rv["loc"] as String?)?.isNotEmpty == true) {
          return (rv["loc"] as String).toUpperCase();
        }
        if (rv["_status"] == 200)
          return null; // 服务器明确说没空位：如实返回（404老服务器/异常继续走本机旧口径）
      } catch (e) {
        LocalLog.err('自动分配·服务器预占不可达降级本机', e); // 网络异常：降级旧口径
      }
    }
    final byLoc = await _ledgerByLoc();
    try {
      final lv = await AuthApi.ledgerLocs();
      if (lv["ok"] == true && lv["byLoc"] is Map) {
        (lv["byLoc"] as Map).forEach((k, v) {
          final codes = (v as List).map((e) => e.toString()).toList();
          byLoc.update(k.toString(), (l) => [...l, ...codes],
              ifAbsent: () => codes);
        });
      }
    } catch (e) {
      LocalLog.err('自动分配空位·服务器不可达降级本机', e); // ㉖ 降级留痕
    } // 服务器不可达：降级本机口径
    var free = nb02MasterAll().where((l) => !byLoc.containsKey(l)).toList();
    if (free.isEmpty) return null;
    // v80 常用层硬约束（与服务器同款）：同架/同区集中也只在层圈内挑，圈满才上高层
    final fl = free
        .where((l) => ((int.tryParse(l[l.length - 2]) ?? 9) <= _lowTier))
        .toList();
    if (fl.isNotEmpty) free = fl;
    if (partNo.isNotEmpty) {
      final recs =
          await _isar.scanRecords.filter().mesPartNoEqualTo(partNo).findAll();
      final codes = recs
          .where((r) => !r.isCancel)
          .map((r) => r.goodsCode.toUpperCase())
          .toSet();
      final shelves = <String>{};
      for (final e in byLoc.entries) {
        if (e.key.startsWith('NB02-') &&
            e.key.length >= 9 &&
            e.value.any((c) => codes.contains(c))) {
          shelves.add(e.key.substring(0, 9)); //NB02-A-08
        }
      }
      if (shelves.isNotEmpty) {
        final sorted = shelves.toList()..sort();
        for (final sh in sorted) {
          final cand = free.where((l) => l.startsWith(sh)).toList();
          if (cand.isNotEmpty) return _preferLow3(cand);
        }
        //同件所在区优先（集中堆放）
        final zones = shelves.map((s) => s[5]).toSet();
        final sameZone =
            free.where((l) => l.length > 5 && zones.contains(l[5])).toList();
        if (sameZone.isNotEmpty) return _preferLow3(sameZone);
      }
    }
    return _preferLow3(free);
  }

  ///货位账本登记区 UI（采集页"选择货位"下方）：编码框 +  picker + 自动 + 容器编码 + WMAS任务卡
  Widget _buildLedgerExtras() {
    final isAgv = _workType == 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            const Text("货位账本登记",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
            const SizedBox(width: 6),
            Text(isAgv ? "选填 · 点选/输入/AUTO" : "选填 · 点选空位生成",
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
        const SizedBox(height: 4),
        TextField(
          controller: _ledgerLocCtrl,
          textCapitalization: TextCapitalization.characters,
          enabled: !_palletMode || _currentPalletId != null,
          decoration: InputDecoration(
            hintText: _palletMode && _currentPalletId == null
                ? "整托：先扫首件，再点选/填（如 NB02-A-08-2F）"
                : (isAgv ? "货位编码 / 输AUTO自动分配" : "点「选位」挑空位（如 NB03-B-13-07）"),
            isDense: true,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            if (isAgv)
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF8B93E0),
                    foregroundColor: Colors.white),
                onPressed: () => setState(() => _ledgerLocCtrl.text =
                    _ledgerLocCtrl.text.trim().toUpperCase() == 'AUTO'
                        ? ''
                        : 'AUTO'),
                child: const Text("自动"),
              ),
            const SizedBox(width: 6),
            Expanded(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF515BD4),
                    foregroundColor: Colors.white),
                onPressed: isAgv ? _pickNb02 : _pickNb03,
                child: const Text("选位"),
              ),
            ),
            if (isAgv) ...[
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00897B),
                      foregroundColor: Colors.white),
                  onPressed: () => _showWmasCard(),
                  child: const Text("提交任务"),
                ),
              ),
            ],
          ],
        ),
        // ㉖v153 叫车失败独立红条：账本已记"在架"但任务未建（货实际还在站台），持续到该框出现在服务器队列
        // 或人工点关闭——普通 tip 会被下一框叫车结果顶掉，丢单提示绝不能被顶掉
        if (_callFailTip.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                    color: const Color(0xFFFFEBEE),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.red.shade300)),
                child: Row(children: [
                  Expanded(
                      child: Text(_callFailTip,
                          style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.red.shade900,
                              fontWeight: FontWeight.w600))),
                  InkWell(
                      onTap: () => setState(() {
                            _callFailTip = "";
                            _callFailCode = "";
                          }),
                      child: Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Icon(Icons.close,
                              size: 16, color: Colors.red.shade600))),
                ]),
              )),
        if (_autoCallTip.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                    color: (_autoCallTip.startsWith("🚗") ||
                            _autoCallTip.startsWith("✅"))
                        ? const Color(0xFFE8F5E9)
                        : (_autoCallTip.startsWith("⚠️")
                            ? const Color(0xFFFFF3E0)
                            : const Color(0xFFECEFF1)),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                        color: (_autoCallTip.startsWith("🚗") ||
                                _autoCallTip.startsWith("✅"))
                            ? Colors.green.shade200
                            : (_autoCallTip.startsWith("⚠️")
                                ? Colors.orange.shade200
                                : Colors.blueGrey.shade200))),
                child: Text(_autoCallTip,
                    style: TextStyle(
                        fontSize: 11.5,
                        color: (_autoCallTip.startsWith("🚗") ||
                                _autoCallTip.startsWith("✅"))
                            ? Colors.green.shade800
                            : (_autoCallTip.startsWith("⚠️")
                                ? Colors.orange.shade900
                                : Colors.blueGrey))),
              )),
        // ㉖ 我的AGV任务统计行（AGV模式常驻：有任务看进度，没任务也留入口随时查叫车结果；与领料页同交互）
        if (isAgv)
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: InkWell(
                  onTap: _showMyQueueSheet,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                      width: double.infinity,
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
                                _myQueue.isEmpty
                                    ? "我的AGV任务：暂无活跃任务（叫车后排队/在途/到站实时显示在这）"
                                    : "我的AGV任务：${_qSeg("排队")}排 · ${_qSeg("下发中") + _qSeg("已下发")}在途 · ${_qSeg("到站")}到站${_qSeg("失败") > 0 ? " · ${_qSeg("失败")}失败" : ""}",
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
      ],
    );
  }

  int _qSeg(String st) => _myQueueCnt[st] ?? 0;

  /// ㉖ 拉取本账号活跃AGV任务（叫车结果与在途位置在采集页可见）
  Future<void> _loadMyQueue() async {
    final me = Auth.user?.name ?? "";
    if (me.isEmpty) return;
    try {
      final r = await AuthApi.rcsStations();
      if (!mounted || r["ok"] != true) return;
      final mine = List<Map>.from(r["queue"] ?? [])
          .where((q) => q["by"]?.toString() == me)
          .toList();
      final cnt = <String, int>{};
      for (final q in mine) {
        final s = q["state"]?.toString() ?? "?";
        cnt[s] = (cnt[s] ?? 0) + 1;
      }
      final allQ = List<Map>.from(
          r["queue"] ?? []); // 全量队列（不限本人）：他人重叫也算丢单已处置（11-11 即宋明明重扫闭环）
      // ㉖v153 失败红条自动撤销：该框已在服务器队列出现（任意状态，含本人手动提交/他人重叫）→ 丢单已处置
      if (_callFailTip.isNotEmpty &&
          _callFailCode.isNotEmpty &&
          allQ.any((q) =>
              (q["code"] ?? "").toString().toUpperCase() == _callFailCode)) {
        _callFailTip = "";
        _callFailCode = "";
      }
      // ㉖v103 防重复名单活跃性清理：货位是复用资源——前框叫车送达、出库拉走后，同位进新框必须能再叫车。
      // 旧版 _colCalled 只增不减（仅杀 App 才清空），11/3 现场 C-02-3F：17:51 叫车→18:07 该框出库→18:22 新框入同位，
      // 自动叫车被"本会话已叫过车"挡死且不发请求无成功提示（用户作废重扫3次耗12分钟；同位 18:25 刘向轩设备正常）。
      // 判据=服务器活跃队列（排队/下发中/已下发/到站；失败项需人工重叫，视同不活跃）中该货位已无本人任务→释放。
      // 整托防重复不受影响：任务在途期间货位保留在名单；服务器按框码防重闸（carry）仍是最后兜底。
      // 复核修正（11/4）：_colCalled 存的是入库【落位货位】，而队列项 station=AGV 站台（未下发时是空串）、
      // stationManual=任务目标（入库=货架位、出库=站台）。旧写法 station ?? stationManual 有两重错：
      // ①入库任务下发后取到的是站台码，与货架位永不相等 → 任务还在途就把货位释放，防重复被架空；
      // ②Dart 的 ?? 只对 null 生效、空串不回退 → 排队未下发（station=''）同样立即释放。
      // 正确口径：优先 stationManual（入库目标=货架位），空则退 station。
      final _actLocs = mine
          .where((q) => q["state"] != "失败")
          .map((q) {
            final sm =
                (q["stationManual"] ?? "").toString().trim().toUpperCase();
            if (sm.isNotEmpty) return sm;
            return (q["station"] ?? "").toString().trim().toUpperCase();
          })
          .where((s) => s.isNotEmpty)
          .toSet();
      _colCalled.removeWhere((loc) => !_actLocs.contains(loc));
      // ㉖v69 提示条存活校验：叫车成功提示对应的货物，其队列项已被删除/已完成 → 提示自动撤销（防"任务没了还显示叫车成功"）
      if (_autoCallTip.startsWith("🚗") && _autoCallCode.isNotEmpty) {
        final alive = mine.any((q) =>
            (q["code"] ?? "").toString().toUpperCase() == _autoCallCode &&
            q["state"] != "完成");
        if (!alive) {
          _autoCallTip = "";
          _autoCallCode = "";
        }
      }
      setState(() {
        _myQueue = mine;
        _myQueueCnt = cnt;
        _queueMode = r["mode"]?.toString() ?? "dry";
      });
    } catch (e) {
      LocalLog.err('队列状态刷新', e); // ㉖ 静默失败留痕：自动上报控制后台"设备异常"
    }
  }

  /// ㉖ 我的AGV任务面板：每框 起点→目的地/状态/等待时长/失败原因，排队与失败可取消
  void _showMyQueueSheet() {
    _loadMyQueue();
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (mctx) => StatefulBuilder(
            builder: (mctx2, setSt) => SafeArea(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 4, 0),
                      child: Row(children: [
                        const Expanded(
                            child: Text("我的 AGV 任务",
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15))),
                        Text(_queueMode == "live" ? "真实下发" : "演算模式（不发车）",
                            style: TextStyle(
                                fontSize: 11.5,
                                color: _queueMode == "live"
                                    ? Colors.green.shade700
                                    : Colors.orange.shade800)),
                        TextButton(
                            onPressed: () async {
                              await _loadMyQueue();
                              // ㉖v103 崩溃修复（10/31+11/3 宋明明设备两次上报，堆栈=本行 setSt）：
                              // 刷新请求在途时用户关掉弹层 → StatefulBuilder 已卸载，setSt 踩空引用
                              if (!mctx2.mounted) return;
                              setSt(() {});
                            },
                            child: const Text("刷新")),
                      ])),
                  Flexible(
                    child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        children: [
                          for (final q in _myQueue)
                            ListTile(
                              dense: true,
                              leading: CircleAvatar(
                                  radius: 15,
                                  backgroundColor: switch (
                                      q["state"]?.toString()) {
                                    "排队" => const Color(0xFFE3F2FD),
                                    "下发中" || "已下发" => const Color(0xFFFFF3E0),
                                    "到站" => const Color(0xFFE8F5E9),
                                    "完成" => const Color(0xFFE8F5E9),
                                    "失败" => const Color(0xFFFFEBEE),
                                    _ => const Color(0xFFFAFAFA)
                                  },
                                  child: Text(
                                      switch (q["state"]?.toString()) {
                                        "排队" => "排",
                                        "下发中" || "已下发" => "途",
                                        "到站" => "站",
                                        "完成" => "✔",
                                        "失败" => "✕",
                                        _ => "·"
                                      },
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold))),
                              title: Text(
                                  "${q["code"] ?? "?"}  ${q["fromLoc"] ?? q["from"] ?? "?"} → ${(() {
                                    final s0 = (q["station"] ?? "").toString();
                                    final s1 =
                                        (q["stationManual"] ?? "").toString();
                                    final t = s0.isNotEmpty ? s0 : s1;
                                    return t.isEmpty
                                        ? "待分配"
                                        : (t.contains("-CK-")
                                            ? t.split("-").last + "号台"
                                            : t);
                                  })()}",
                                  style: const TextStyle(
                                      fontSize: 13, fontFamily: "monospace")),
                              subtitle: Text(
                                  "${q["state"] ?? ""} · 等 ${_qWaitOf(q)}${(q["err"] ?? "").toString().isNotEmpty ? " · ${q["err"]}" : ""}${(q["reqNo"] ?? "").toString().isNotEmpty ? " · 单${q["reqNo"]}" : ""}",
                                  style: TextStyle(
                                      fontSize: 11,
                                      color:
                                          (q["err"] ?? "").toString().isNotEmpty
                                              ? Colors.red.shade600
                                              : Colors.grey)),
                              trailing: (q["state"] == "排队" ||
                                      q["state"] == "失败")
                                  ? TextButton(
                                      onPressed: () async {
                                        final r = await AuthApi.agvQueueCancel(
                                            [(q["code"] ?? "").toString()]);
                                        if (!mctx2.mounted) return;
                                        ScaffoldMessenger.of(mctx2)
                                            .showSnackBar(SnackBar(
                                                content: Text(r["ok"] == true
                                                    ? "已取消排队 ${q["code"]}"
                                                    : "取消失败：${r["msg"]}")));
                                        await _loadMyQueue();
                                        if (!mctx2.mounted)
                                          return; // ㉖v103 同上：二次 await 后弹层可能已关，setSt 前再守
                                        setSt(() {});
                                      },
                                      child: const Text("取消",
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.redAccent)))
                                  : null,
                            ),
                          if (_myQueue.isEmpty)
                            const Padding(
                                padding: EdgeInsets.all(24),
                                child: Center(
                                    child: Text(
                                        "暂无进行中的AGV任务\n叫车后这里实时显示排队/在途/到站",
                                        textAlign: TextAlign.center,
                                        style: TextStyle(color: Colors.grey)))),
                        ]),
                  ),
                  TextButton(
                      onPressed: () => Navigator.pop(mctx2),
                      child: const Text("关闭")),
                ]))));
  }

  /// 等待时长人性化（秒→分→时），按每条任务各自的入队时刻
  String _qWaitOf(Map q) {
    final at = q["at"];
    final s = (DateTime.now().millisecondsSinceEpoch -
            (at is num ? at.toInt() : 0)) ~/
        1000;
    if (s < 60) return "${s < 0 ? 0 : s}秒";
    if (s < 3600) return "${(s / 60).round()}分";
    return "${(s / 3600).round()}时";
  }

  /// ㉖v120d 来料区自动放格：服务器 locs?recv=1 权威（占用+预占避让+排格参数同源），
  /// 编码 NB04-A-{排}-{格}，默认 1 排 × 720 格：按 A-01-001→A-01-002→…→A-01-720→（扩排时 A-02-001…）顺序取第一个空格；满/离线回退 null 由调用方提示。
  /// ㉖v122 服务器声明 recvReserve=1 时改走 /api/ledger/reserve(recv=1) 原子占位：
  /// 分配即锁格（预占10分钟），同一条未推送批次连扫多框必得不同格——
  /// 旧版"每次现算第一个空格"在 094 未落账时给 097/084 仍返回 A-01-001，合并才被互斥闸拒回（11-07 18:43 三框同格实锤）。
  Future<String?> nb01AutoSlot(String label) async {
    await ledgerPullMerge(force: true); // 与地面同款：先对齐全厂占用再判空，防撞格
    try {
      final r = await AuthApi.ledgerLocs(recv: true)
          .timeout(const Duration(seconds: 6));
      if (r["ok"] != true) return null;
      _recvOn = (r["receivingOn"] as num?)
          ?.toInt(); // ㉖v120b 顺带同步启用开关（旧版服务器无此字段=null 不改行为）
      if (_recvOn == 0) {
        _recvOffFlag = true;
        return null;
      } // ㉖v120b 服务器已关闭来料区：不放格，保存链据此中止（幽灵流水从源头不发生）
      // ㉖v122 新服务器：原子占位分配（锁格防连扫撞位）；403=未启用（竞态窗口）按开关关处理，ok=false=满格
      if ((r["recvReserve"] as num?)?.toInt() == 1) {
        final rv = await AuthApi.ledgerReserve(label, "", recv: true)
            .timeout(const Duration(seconds: 6));
        if (rv["_status"] == 403 || rv["receivingOn"] == 0) {
          _recvOn = 0;
          _recvOffFlag = true;
          return null;
        }
        if (rv["ok"] == true && rv["loc"].toString().isNotEmpty)
          return rv["loc"].toString().toUpperCase();
        return null; // 满格/异常：调用方提示
      }
      final rows = (r["recvRows"] as num?)?.toInt() ?? 1;
      final cols = (r["recvCols"] as num?)?.toInt() ?? 720;
      final byLoc = (r["byLoc"] as Map?)
              ?.map((k, v) => MapEntry(k.toString().toUpperCase(), v)) ??
          {};
      for (var rr = 1; rr <= rows; rr++) {
        for (var cc = 1; cc <= cols; cc++) {
          final code =
              'NB04-A-${rr.toString().padLeft(2, '0')}-${cc.toString().padLeft(3, '0')}';
          if (!byLoc.containsKey(code)) return code;
        }
      }
      return null; // 全满
    } catch (_) {
      return null; // 离线：来料登记强依赖服务器占用权威（防撞格），离线不放格
    }
  }

  /// 地面区内自动分配格位：zone 形如 "B13"/"C12"。返回 [格位编码, 失败原因]，成功时原因为空。
  /// ㉖v163 分配权收归服务器（同 NB02 v54 预占 / NB04 v122 原子放格）：旧版本机算"第一个空格"，
  /// 而"本机扫码→账本推给服务器"有 5~30 秒防抖延迟，两台 PDA 交替扫同一排时，各自快照里那个格
  /// 都还是空的 → 11-12 13:04~13:12 NB03-C-12 现场：跨零件的 12-05/12-08 被互斥闸拒（未上账），
  /// 同零件的 12-06/12-09 被"同零件=同框"豁免静默放行（两框挤同格、400 件被库存当成一个框）。
  /// v98 的 force pull 治不了这个：它只能缩小窗口，消不掉推送延迟本身。
  /// 失败口径：服务器【明确】说没格/停用 → 如实中止（降级只会拿陈旧快照去挤已有框的格）；
  /// 仅服务器不可达 / 老服务器无此分支时降级本机算法，占用改读 _liveLocs()（服务器权威 + 预占），
  /// 并且【格内已有任何他框即跳格】——降级时无从判准"同零件=同框"（ShelfPlacement 不存零件号，
  /// 别机扫的框本机也无流水），保守跳格最多是分到新格，不会把两个框塞进同一格。
  /// 整托多码共用一格不受影响：那条路径沿用输入框格位，从不调本函数。
  Future<List<String>> nb03AutoSlot(String zone, String label) async {
    if (zone.isEmpty || zone.length < 2) return ['', '地面区排参数异常'];
    final codeU = label.trim().toUpperCase();
    if (codeU.isNotEmpty) {
      try {
        final rec = await _globalIsar.scanRecords
            .filter()
            .goodsCodeEqualTo(codeU)
            .findFirst();
        final rv = await AuthApi.ledgerReserve(codeU, rec?.mesPartNo ?? "",
            zone: zone.toUpperCase());
        if (rv["ok"] == true && (rv["loc"] as String?)?.isNotEmpty == true)
          return [(rv["loc"] as String).toUpperCase(), ''];
        if (rv["_status"] == 200) // 服务器明确答复（满格/停用/格式不符）：如实中止，不降级
          return ['', (rv["msg"] ?? '该排无可分配格位').toString()];
      } catch (e) {
        LocalLog.err('地面分格·服务器预占不可达降级本机', e); // 仅网络类异常才降级
      }
    }
    // ---- 降级路径（服务器不可达 / 老服务器无 zone 分支）----
    await ledgerPullMerge(force: true); // ㉖v98 尽量对齐全厂占用
    await pullGroundSlots(); // ㉖v122 格数覆盖取最新（含 def.cols 默认格数）
    final g = zone.substring(0, 1);
    final nn = zone.substring(1).padLeft(2, '0');
    final prefix = 'NB03-$g-$nn';
    final maxSlot = nb03SlotMax(prefix);
    final byLoc =
        await _liveLocs(); // ㉖v163 实时占用（旧版 _ledgerByLoc 只看本机缓存 → "看着空"）
    for (var s = 1; s <= maxSlot; s++) {
      final code = '$prefix-${s.toString().padLeft(2, '0')}';
      final occ = (byLoc[code] ?? const <String>[])
          .where((c) => c.toUpperCase() != codeU)
          .toList();
      if (occ.isNotEmpty) continue; // 格内已有他框即跳过（保守，见函数头说明）
      return [code, ''];
    }
    return ['', '$prefix 排 $maxSlot 格位已满，请另选区排或手动指定'];
  }

  ///AUTO 解析：按本次 MES 零件号给 NB02 自动分配货位并回填；分配不到保留 AUTO 走格式提示。
  ///㉖v198 reShelf：重新上架模式——服务器跳过"回吐地面现位"，给这个框分配新的货架格。
  Future<void> _handleAutoLedger(String code, {bool reShelf = false}) async {
    final rec = await _isar.scanRecords
        .filter()
        .goodsCodeEqualTo(code.toUpperCase())
        .findFirst();
    final partNo = rec?.mesPartNo ?? "";
    final loc = await nb02AutoAssign(partNo,
        code: code.toUpperCase(), reShelf: reShelf);
    if (!mounted) return;
    if (loc == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("货架已无空位，无法自动分配，请改用选位或手输"),
          backgroundColor: Colors.orange));
      return;
    }
    setState(() => _ledgerLocCtrl.text = loc);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text("自动分配货位：$loc（零件 $partNo）"),
        backgroundColor: const Color(0xFF00897B)));
  }

  ///NB02 picker：选区→16架×4层网格，占用显示标签，点空位回填
  Future<void> _pickNb02() async {
    final byLoc = await _liveLocs(); // ㉖v99 实时占用（含他机预占），不再只读20秒节流的本机缓存
    if (!mounted) return;
    String zone = _ledgerLocCtrl.text.length > 5 ? _ledgerLocCtrl.text[5] : 'A';
    if (!'ABCDEFGH'.contains(zone)) zone = 'A';
    final picked = await showDialog<String>(
        context: context,
        builder: (dctx) {
          return StatefulBuilder(builder: (bctx, setSt) {
            final rows = <Widget>[];
            for (var r = 1; r <= 16; r++) {
              final rr = r.toString().padLeft(2, '0');
              final cells = <Widget>[];
              for (var f = 1; f <= 4; f++) {
                final code = 'NB02-$zone-$rr-$f' + 'F';
                final occ = byLoc[code];
                final full = occ != null && occ.isNotEmpty;
                cells.add(Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            full ? const Color(0xFFE0E0E0) : Colors.white,
                        foregroundColor: full
                            ? Colors.grey.shade600
                            : const Color(0xFF3F51B5),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onPressed: () {
                        if (full) {
                          ScaffoldMessenger.of(bctx).showSnackBar(SnackBar(
                              content: Text("$code 已占用：${occ.join('、')}"),
                              backgroundColor: Colors.orange));
                        } else {
                          Navigator.pop(bctx, code);
                        }
                      },
                      child: Text(full ? "${f}F\n${occ.length}码" : "$f" + "F",
                          style: const TextStyle(fontSize: 12)),
                    ),
                  ),
                ));
              }
              rows.add(Row(children: [
                SizedBox(
                    width: 40,
                    child: Text("$zone-$rr",
                        style: const TextStyle(
                            fontSize: 12, fontFamily: "monospace"))),
                Expanded(child: Row(children: cells)),
              ]));
              rows.add(const SizedBox(height: 3));
            }
            return AlertDialog(
              title: Text("选择 AGV 货架位（$zone 区）"),
              content: SizedBox(
                width: 380,
                height: 420,
                child: Column(children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                        children: _lz
                            .map((z) => Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                      label: Text(z),
                                      selected: z == zone,
                                      onSelected: (_) => setSt(() => zone = z)),
                                ))
                            .toList()),
                  ),
                  const SizedBox(height: 6),
                  Expanded(child: ListView(children: rows)),
                ]),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(bctx),
                    child: const Text("取消"))
              ],
            );
          });
        });
    if (picked != null && mounted) setState(() => _ledgerLocCtrl.text = picked);
  }

  ///NB03 picker：沿用已选地面区排（如 B13），渲染该排 12（+13）格位空位
  Future<void> _pickNb03() async {
    final gl = _selectedGroundLoc; // 形如 B13
    if (gl == null || gl.isEmpty) {
      _toastGroundPickFirst();
      return;
    }
    await pullGroundSlots(); // ㉖v122 打开弹层前同步刷新格数覆盖（旧版仅靠账本拉取里 unawaited 顺带刷新，竞态窗口读到缺省 12）
    final g = gl.substring(0, 1);
    final num = gl.substring(1).padLeft(2, '0');
    final prefix = 'NB03-$g-$num';
    final maxSlot = nb03SlotMax(prefix);
    final byLoc = await _liveLocs(); // ㉖v99 实时占用（含他机预占）
    if (!mounted) return;
    final cells = <Widget>[];
    for (var s = 1; s <= maxSlot; s++) {
      final code = '$prefix-${s.toString().padLeft(2, '0')}';
      final occ = byLoc[code];
      final full = occ != null && occ.isNotEmpty;
      cells.add(SizedBox(
        width: 64,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: full ? const Color(0xFFE0E0E0) : Colors.white,
              foregroundColor:
                  full ? Colors.grey.shade600 : const Color(0xFF3F51B5),
            ),
            onPressed: () {
              if (full) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text("$code 已占用：${occ.join('、')}"),
                    backgroundColor: Colors.orange));
              } else {
                Navigator.pop(context, code);
              }
            },
            child: Text(full ? "$s\n${occ.length}码" : "$s"),
          ),
        ),
      ));
    }
    final picked = await showDialog<String>(
        context: context,
        builder: (dctx) => AlertDialog(
              title: Text(
                  "选格位：$prefix（空 ${maxSlot - byLoc.keys.where((k) => k.startsWith('$prefix-')).length}/$maxSlot）"),
              content: SizedBox(
                  width: 300,
                  height:
                      420, // ㉖v120d 定高+滚动：旧版裸 Wrap 无界，逐排格数覆盖到 60 格时（15 行×~70px≈1050px）
                  child: SingleChildScrollView(
                      child: Wrap(
                          children:
                              cells))), // 底部格位被屏截断点不到（11/07 现场 E-07 排实锤）；同 NB02 picker 420 高度口径
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dctx),
                    child: const Text("取消"))
              ],
            ));
    if (picked != null && mounted) setState(() => _ledgerLocCtrl.text = picked);
  }

  void _toastGroundPickFirst() {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("请先在上方选择地面货位（区+排），再点选格位"),
          backgroundColor: Colors.orange));
  }

  /// 最近一次入账的货位（扫码保存后输入框会清空，叫车时回退取它）
  /// ㉖v92f 按当前工作模式过滤：AGV站台模式只回退 NB02 高位、地面模式只回退 NB03——
  /// 旧版不分模式取全局最新入账，地面模式残留的 NB03 记录会让 AGV 模式「提交任务」回退到地面位，
  /// 触发 v69c 防呆误报"地面货位不在AGV作业区"（10/24 12:56 复盘：选 6 号台却提示 NB03-B-11-07）
  Future<String> _latestRegLoc() async {
    final rows = await _isar.shelfPlacements.where().findAll();
    final agv = _workType == 0;
    final fit = rows.where((r) {
      final l = r.loc.toUpperCase();
      return agv
          ? (l.startsWith('NB02-') && !l.contains('-CK-'))
          : l.startsWith('NB03-');
    }).toList();
    if (fit.isEmpty) return "";
    fit.sort((a, b) => b.assignedAt.compareTo(a.assignedAt));
    return fit.first.loc.toUpperCase();
  }

  /// ⑳扫码自动入库叫车：与手动「提交任务」同校验链（会话防重/容器主档反查）；失败只提示不动账本
  Future<void> _autoCallInbound(String st, String loc, String ctype) async {
    try {
      if (_colCalled.contains(loc)) {
        if (mounted) setState(() => _autoCallTip = "ℹ️ $loc 本会话已叫过车（防重复）");
        return;
      }
      // ㉖v259 叫车前账本必达：登记后账本走 30 秒防抖推送，叫车请求却即刻发出——
      // 服务器位货绑定闸读到旧位（NB04/地面）即报"矛盾拒绝下发"（11-25 N26K250034 实锤）。
      // 有挂起变更就先同步推一把（失败不挡叫车：服务端闸已加 NB04/地面源豁免兜底）。
      if (ledgerPushPending) await ledgerPushNow();
      final cands = await WmasMaster.containerCodesOf(ctype);
      // ㉖v92e 本机主档反查失败不再挡死叫车：PDA 直连 WMAS 查容器清单受网络/token/缓存影响是瞬时的，
      // 而服务器 carry→dispatchOne 本就会自动选容器号（08:09 同款框即服务器选号成功）——
      // 降级为不指定容器交给服务器选号，真正无此类型时服务器会回明确错误，不再误报"主档无容器"逼人工提交
      if (cands.isEmpty) {
        LocalLog.op('自动叫车·主档降级', "$st→$loc 本机查「$ctype」主档无候选，交服务器自动选号");
      }
      String cn = cands.isEmpty ? "" : cands.first;
      if (cands.length > 1) {
        //多候选不猜：弹轻选择（取消则留手动），避免自动模式拿错容器
        if (!mounted) return;
        final picked = await showDialog<String>(
            context: context,
            builder: (dc) => AlertDialog(
                  title: const Text("选择容器编码（自动叫车）"),
                  content: SizedBox(
                      width: 300,
                      height: (cands.length > 8 ? 8 : cands.length) * 44 + 30,
                      child: ListView(
                          children: cands
                              .map((c) => RadioListTile<String>(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(c,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontFamily: "monospace")),
                                  value: c,
                                  groupValue: null,
                                  onChanged: (v) => Navigator.pop(dc, v)))
                              .toList())),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dc),
                        child: const Text("取消（稍后手动提交）"))
                  ],
                ));
        if (picked == null) {
          if (mounted)
            setState(() => _autoCallTip = "ℹ️ 已取消容器选择，未叫车｜可手动「提交任务」");
          return;
        }
        cn = picked;
      }
      final codes0 = (await _ledgerByLoc())[loc] ?? const <String>[];
      final r = await AuthApi.agvCarry(
          from: st,
          to: loc,
          dir: "in",
          code: codes0.isNotEmpty ? codes0.first : "",
          palletType: ctype,
          container: cn); // ㉖⑰ 统一走服务器入队下发：队列/流水线/链路全可见
      if (r["ok"] == true) {
        final _srvCn = ((r["container"] ?? "").toString().isNotEmpty
            ? r["container"].toString()
            : cn); // ㉖v92e 服务器实选容器优先（降级路径 cn 为空）
        _colCalled.add(loc);
        kAgvQueueTick.value++; // ㉖ 叫车成功→采集页队列统计即时刷新
        LocalLog.op('自动入库叫车', "$st→$loc 容器${_srvCn}");
        if (mounted) {
          _autoCallCode = (codes0.isNotEmpty ? codes0.first : "")
              .toUpperCase(); // ㉖v69 记录货物码：任务被删/完成时提示条自动撤销
          setState(() => _autoCallTip =
              "🚗 自动叫车成功：$st → $loc（容器 $_srvCn）"); // ㉖v92e 显示服务器实选容器号
        }
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text("🚗 自动叫车：${r["msg"]}"),
              backgroundColor: const Color(0xFF2E7D32),
              duration: const Duration(seconds: 3)));
      } else if (mounted) {
        // ㉖v94i 超时≠失败：服务器可能已把任务下发完成（WMAS 慢导致 PDA 先掐表），此时盲目重叫会撞在途闸/造成困惑
        final _netFail = r["net"] == true;
        setState(() {
          _autoCallTip = _netFail
              ? "⚠️ 自动叫车请求超时：任务可能已下发，请看下方队列条/AGV 任务确认，勿立即重叫"
              : "⚠️ 自动叫车失败：${r["msg"]}｜可手动「提交任务」";
          // ㉖v153 独立红条：明确失败=账本已记"在架"但任务未建，红字"待搬运"逼面对；超时=橙色引导查队列（不武断判死）
          _callFailCode = (codes0.isNotEmpty ? codes0.first : "")
              .toUpperCase(); // 与成功分支同款取码（本函数无 code 参数）
          _callFailTip = _netFail
              ? "🟠 $loc 叫车请求超时——任务可能已下发，请到下方队列/AGV 任务确认；若无任务请手动「提交任务」"
              : "🔴 ${_callFailCode}（$loc）已入账但叫车失败：${r["msg"]}——账本虽记在架，实物仍在 $st 台上，请手动「提交任务」或到 AGV 页重叫，否则货不会上架";
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(_netFail
                ? "自动叫车超时：任务可能已下发成功，请刷新队列确认后再决定是否重叫"
                : "自动叫车失败：${r["msg"]}（账本已登记，可手动「提交任务」）"),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 5)));
      }
    } catch (e) {
      debugPrint('[auto-call] $e');
      if (mounted)
        setState(() {
          _autoCallTip = "⚠️ 自动叫车异常：$e";
          _callFailTip =
              "🔴 $loc 自动叫车异常：$e——账本已入账但任务未建，实物仍在台上，请手动「提交任务」"; // ㉖v153 异常同样入红条，防静默丢单
        });
    }
  }

  ///WMAS 任务卡：叫车前先强制校验"该货位已扫码入账"，从流程上杜绝"叫了车忘扫码"；本会话已叫过的货位禁止重复叫车
  /// 手动「提交任务」叫车弹窗。㉖v85d 结托复用：可传入清空前捕获的三要素（stPre/locPre/ctypePre），
  /// 并在叫车成功后回调 onDone（结托场景=释放货位），使「结托+叫车」成为原子操作，消除顺序陷阱。
  Future<void> _showWmasCard(
      {String stPre = "",
      String locPre = "",
      String ctypePre = "",
      void Function()? onDone}) async {
    void warn(String m) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(m), backgroundColor: Colors.orange));
    }

    var st = stPre.isNotEmpty
        ? stPre
        : (_selectedStation ??
            _lastScanStation ??
            ""); // ㉖⑬ 扫码后站台选中态已清，回退本框扫码时的站台
    var loc =
        locPre.isNotEmpty ? locPre : _ledgerLocCtrl.text.trim().toUpperCase();
    // ㉖v93e 先取"本框"（最近一次生效扫码）：叫车是为本框叫的，货位回退必须跟着本框走
    final allRecs = await _isar.scanRecords.where().findAll();
    allRecs.sort((a, b) => b.scanTime.compareTo(a.scanTime));
    String expect = "";
    for (final r in allRecs) {
      if (!r.isCancel) {
        expect = r.goodsCode.toUpperCase();
        break;
      }
    }
    if (loc.isEmpty || loc == 'AUTO') {
      // 旧版直接回退"全局最新入账位"——本框入账失败/已作废时会拿到上一单别框的位，
      // 再被 v79c 对象校验拒绝→用户只能作废重扫，死循环（10/24 15:14 N26J230460 五次入账五次作废复盘）
      if (expect.isNotEmpty) {
        final bl = await _ledgerByLoc();
        String _hit = "";
        for (final e in bl.entries) {
          if (e.value.any((c) => c.toUpperCase() == expect)) {
            _hit = e.key;
            break;
          }
        }
        if (_hit.isEmpty)
          return warn("框 $expect 还没入账成功——请先扫标签保存入账（选好货位），再点「提交任务」");
        loc = _hit;
      } else {
        loc = await _latestRegLoc(); // 本机无任何生效扫码：保持旧回退
      }
    }
    var ctype = ctypePre.isNotEmpty
        ? ctypePre
        : (_containerType ?? _lastScanContainer ?? ""); // ㉖⑬ 容器同左回退
    if (st.isEmpty) return warn("请先选择起始站台");
    if (loc.isEmpty) return warn("还没有扫码入账的货位——请先扫描货物标签，再叫车");
    // ㉖v69c 地面货位防呆：AGV 只跑 站台↔NB02高架，NB03地面区不在AGV作业区（WMAS主档无此库位，发了必被弹回）
    if (!loc.startsWith('NB02-')) {
      warn("地面货位 $loc 不在AGV作业区：AGV只跑 站台↔NB02高架。账本已登记，这框请人工摆到地面位即可");
      return;
    }
    if (_colCalled.contains(loc))
      return warn("货位 $loc 本会话已叫过车，请勿重复；如需重叫请先到AGV系统核对该托盘任务");
    final codes = (await _ledgerByLoc())[loc] ?? const <String>[];
    if (codes.isEmpty) return warn("货位 $loc 还没有扫码入账——请先扫描货物标签，再叫车（防止叫车忘扫码）");
    // ㉖v79c 叫车对象校验（expect 已在上方前置计算）：该码必须在目标货位账本里，否则拒绝并提示重选
    // （事故还原：扫N26J220220入账被占失败→点提交→拿残留位D-16-1F首码SYS000254建任务→AGV按错框名义搬运）
    if (expect.isNotEmpty &&
        !codes.map((c) => c.toUpperCase()).contains(expect)) {
      return warn(
          "刚扫的框 $expect 并不在货位 $loc（该位是 ${codes.join('/')}）\n货位框可能残留上一单——请点「选位」重选本次货位，或先扫标签入账再提交");
    }
    if (!mounted) return;
    showDialog(
        context: context,
        builder: (dctx) => _WmasCardDialog(
            startPoint: st,
            endPoint: loc,
            containerType: ctype,
            cargoCodes: codes,
            onCalled: onDone));
  }
}

/// WMAS 任务确认对话框：容器编码反查主档（多候选可选），提交=建任务+下发
class _WmasCardDialog extends StatefulWidget {
  final String startPoint, endPoint, containerType;
  final List<String> cargoCodes;
  final void Function()? onCalled; // ㉖v85d 结托场景：叫车成功后释放货位（原子化）
  const _WmasCardDialog(
      {required this.startPoint,
      required this.endPoint,
      required this.containerType,
      this.cargoCodes = const [],
      this.onCalled});
  @override
  State<_WmasCardDialog> createState() => _WmasCardDialogState();
}

class _WmasCardDialogState extends State<_WmasCardDialog> {
  List<String> _cands = [];
  String? _picked;
  bool _loading = true;
  bool _busy = false;
  String _err = "";

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    try {
      final list = await WmasMaster.containerCodesOf(widget.containerType);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _cands = list;
        _picked = list.length == 1 ? list.first : null;
        if (list.isEmpty)
          _err =
              "本机查容器主档无「${widget.containerType}」编码（网络/主档延迟所致）——可直接提交，服务器会自动选容器号";
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _loading = false;
          _err = "查容器主档失败：$e";
        });
    }
  }

  Future<void> _submit() async {
    final cn = _picked ?? "";
    if (_busy) return; // ㉖v92e cn 空=不指定容器，服务器 dispatchOne 自动选号（旧版空即拒→主档抖动挡死叫车）
    setState(() => _busy = true);
    final r = await AuthApi.agvCarry(
        from: widget.startPoint,
        to: widget.endPoint,
        dir: "in",
        code: widget.cargoCodes.isNotEmpty ? widget.cargoCodes.first : "",
        palletType: widget.containerType,
        container: cn); // ㉖⑰ 手动提交同样入服务器队列（全链路可见+防重）
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(r["ok"] == true ? "AGV任务：${r["msg"]}" : "AGV任务失败：${r["msg"]}"),
        backgroundColor: r["ok"] == true ? const Color(0xFF2E7D32) : Colors.red,
        duration: const Duration(seconds: 4)));
    if (r["ok"] == true) {
      _colCalled.add(widget.endPoint);
      kAgvQueueTick.value++; // ㉖ 叫车成功→采集页队列统计即时刷新
      Navigator.pop(context);
      widget.onCalled?.call(); // ㉖v85d 结托场景：叫车成功才释放货位，一次点击闭环
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = widget.startPoint.isNotEmpty &&
        widget.endPoint.isNotEmpty &&
        widget.endPoint != 'AUTO';
    final cn = _picked ?? "";
    final clip = [widget.startPoint, widget.endPoint, cn]
        .where((s) => s.isNotEmpty && s != 'AUTO')
        .join("\n");
    return AlertDialog(
      title: const Text("AGV 搬运任务（WMAS）"),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                "起始库位：${widget.startPoint.isEmpty ? "（未选站台）" : widget.startPoint}",
                style: const TextStyle(fontSize: 14)),
            Text(
                "目标库位：${!ready ? (widget.endPoint.isEmpty ? "（未定）" : widget.endPoint) : widget.endPoint}",
                style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 4),
            Text(
                "容器类型：${widget.containerType.isEmpty ? "（未选）" : widget.containerType}",
                style: const TextStyle(fontSize: 13, color: Colors.grey)),
            if (widget.cargoCodes.isNotEmpty)
              Text("货物标签：${widget.cargoCodes.join("、")}",
                  style:
                      const TextStyle(fontSize: 13, color: Color(0xFF1A237E))),
            const SizedBox(height: 6),
            if (_loading)
              const Row(children: [
                SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 8),
                Text("查询容器主档…", style: TextStyle(fontSize: 12))
              ])
            else if (_err.isNotEmpty)
              Text(_err,
                  style:
                      const TextStyle(fontSize: 12.5, color: Colors.deepOrange))
            else if (_cands.length == 1)
              Text("容器编码：$cn",
                  style: const TextStyle(
                      fontSize: 14,
                      fontFamily: "monospace",
                      color: Color(0xFF1A237E)))
            else
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                    "容器编码（${widget.containerType} 在主档有 ${_cands.length} 个，选架上这只）：",
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 4),
                SizedBox(
                    height: 96,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _cands.length,
                      itemBuilder: (bc, i) => RadioListTile<String>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: Text(_cands[i],
                            style: const TextStyle(
                                fontSize: 13, fontFamily: "monospace")),
                        value: _cands[i],
                        groupValue: _picked,
                        onChanged: (v) => setState(() => _picked = v),
                      ),
                    )),
              ]),
          ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text("关闭")),
        TextButton(
            onPressed: clip.split("\n").length < 3
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: clip));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text("已复制三要素（每行一项）"),
                        backgroundColor: Color(0xFF2E7D32)));
                  },
            child: const Text("复制手填")),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF00897B),
              foregroundColor: Colors.white,
              disabledBackgroundColor: Colors.grey.shade300),
          onPressed: (ready && !_busy && !_loading)
              ? _submit
              : null, // ㉖v92e 不再要求本机已选容器：空=服务器自动选号
          icon: _busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.send, size: 16),
          label: const Text("提交任务"),
        ),
      ],
    );
  }
}

// ===== 全局推送助手（采集页/领料发料/出库单/登记页共用） =====
Timer? _pushLedgerTimer;
bool _ledgerPushPending = false; // ㉖⑰ 有未推送的账本变更
bool get ledgerPushPending => _ledgerPushPending;
// ===== ㉖v281 推送留痕+守门犬（用户需求："有办法，两处对症"落地；数据安全铁律：不改任何
// 载荷构造/upsert/基线/墓碑路径，只加观察与调度干预）=====
// 病灶复盘（11-26 三连告警）：服务器看到"推送中·重试0次"挂 4~9 分钟——卡点若在"尝试发出之前"
// （安卓冻结定时器/世代前卡住），HTTP 层超时与失败重试都鞭长莫及，且服务器只能瞎猜。
// 从此：①每个排期/真实发起/成败都记环形时间线（随诊断包回服务器，下次复发看全景不猜）
// ②pushSeqAt=最近一次排期或真实发起时刻（服务器降噪三闸之"调度器活着"判据）
// ③守门犬：pending 挂着但推进戳停走>3分钟且无在途请求 → 心跳周期强制拉起一次推送（治"定时器死了"）
// 戳规则（v281 自纠定稿）：新登记排期/守门犬触发/真实发出 ledgerSync 才打戳；
// 30秒重试排期与世代闸失败【不】打戳——世代死循环的特征恰是"排期活着但推不出"，
// 若重试也打戳会把卡死洗成健康误降噪。
final List<String> _lpTrace = [];
bool _lpInflight = false; // 账本 sync 在途标志（单线程安全；守门犬不叠加在途请求）
bool _lpAgain = false; // ㉖v295 在途期间收到新推送请求→收尾补推一轮（连扫不丢行、不无限循环）
bool _autoAlignBusy = false; // ㉖v287 旧缓存自动对齐防重入：并发推送轮次不叠加 force 拉取
void _lpMark(String m) {
  final dt = DateTime.now();
  final s = "${dt.hour.toString().padLeft(2, "0")}:${dt.minute.toString().padLeft(2, "0")}:${dt.second.toString().padLeft(2, "0")}|$m";
  _lpTrace.add(s);
  if (_lpTrace.length > 40) _lpTrace.removeAt(0); // 本地环形留40条
  final _tail = _lpTrace.length > 8 ? _lpTrace.sublist(_lpTrace.length - 8) : _lpTrace; // 入袋只带尾部8条（~240B，服务器截200）
  AuthApi.kDiagPulse["trace"] = _tail.join(";");
}

/// 守门犬（挂 60 秒诊断心跳，零新增定时器）：pending>3分钟 & 推进戳停走 & 无在途 → 强制拉起推送。
/// 世代未对齐时 ledgerPushNow 内部自走对齐分支（不白刷网络）；网络断时与既有30秒重试同节奏，不放大风暴。
void _lpWatchdog() {
  if (!_ledgerPushPending || _lpInflight) return;
  final seq = (AuthApi.kDiagPulse["pushSeqAt"] as num?)?.toInt() ?? 0;
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  if (seq > 0 && nowMs - seq < 180000) return; // 推进戳新鲜=调度器活着，不干预
  _lpMark("守门犬拉起(戳停${seq == 0 ? "?" : ((nowMs - seq) ~/ 1000)}s)");
  AuthApi.kDiagPulse["pushSeqAt"] = nowMs; // 守门犬触发=一次真实尝试计推进
  unawaited(ledgerPushNow());
}
// ㉖v272 增量推送：只推"上次成功推送后变更"的行（基线=成功推送的items指纹），删除仍走显式墓碑(del)。
// 安全前提：服务端 ledger/sync 只 upsert 不删缺失行；scanlog/sync 对账仅针对本批变更行(_chgKeys)。
// 兜底：每5分钟一次全量对账推送（防基线漂移/漏推），首次推送=全量建基线。旧APK仍全量，服务端兼容。
Map<String, String> _ledgerPushBase = {};
Map<String, String> _scanPushBase = {};
DateTime _lastFullLedgerPush = DateTime.fromMillisecondsSinceEpoch(0);
DateTime _lastFullScanPush = DateTime.fromMillisecondsSinceEpoch(0);
const _fullPushEvery = Duration(minutes: 5);
String _rowSig(Map m) => jsonEncode(m);
// ㉖v69 账本世代：服务器整表替换（数据迁移）会盖世代章；本机世代不符先清旧缓存再同步，防旧账本残留本机/推回服务器
const _kLedgerEpoch = "ledger_epoch_v69";
// ㉖v225 拆框声明待推队列（11-23 N26J220047 实锤：整托登记后现场拆框分位被三层焊点锁死）。
// 保存时人工确认"拆为独立框"的标签进此队列；ledgerPushNow 对这些码显式发 pid:""
// （服务器 v225 认显式空串=拆出：不继承旧托号+改位不连坐兄弟）；服务器确认落账后出队。
// 存盘不用内存态：叫车/MES 异步链随时可能触发 push，声明绝不能因切页丢失。
const _kLedgerSplit = "ledger_split_v225";
String? _ledgerEpochSeen; // 本进程已对齐的世代；null=尚未对齐
void scheduleLedgerPush({int seconds = 15}) {
  _ledgerPushPending = true;
  AuthApi.kDiagPulse["pending"] =
      true; // ㉖v199d 登记即写袋：流水通道搭车时服务器立刻见"有积压"，判死计时有锚点
  // ㉖⑰ 节流不重置：原实现每次登记重置定时器，连续扫码账本永远推不出去（网页"查不到新料"根因）
  // ㉖v295 例外：1秒即时档（保存后首推）遇既有长防抖定时器(>2s)在队 → 取消改排1秒，
  // 否则保存即推被旧30秒/15秒定时器压住=白改；长档遇1秒定时器在队仍不重置（连扫合并语义保留）
  if (_pushLedgerTimer?.isActive == true) {
    if (pushShouldPreempt(_pushLedgerWait, seconds)) {
      _pushLedgerTimer?.cancel();
    } else {
      return;
    }
  }
  _lpMark("排期${seconds}s"); // ㉖v281 新登记排期=调度器活着（打戳规则见 _lpMark 头注释）
  AuthApi.kDiagPulse["pushSeqAt"] = DateTime.now().millisecondsSinceEpoch;
  _pushLedgerWait = seconds; // ㉖v295 记录本定时器档位，供即时档抢占判定
  _pushLedgerTimer = Timer(Duration(seconds: seconds), ledgerPushNow);
}

int? _pushLedgerWait; // ㉖v295 当前在队定时器的档位秒数（null=无）

void _ledgerPushRetry() {
  _pushLedgerTimer?.cancel();
  _lpMark("30s重试排期"); // ㉖v281 只留痕不打推进戳：失败循环洗白=降噪误判（v281自纠，规则见上）
  _pushLedgerTimer = Timer(const Duration(seconds: 30), ledgerPushNow);
}

// ===== ㉖v199d 诊断搭车上报：设备体检包生产者 =====
// 服务器只能看到"流水在、账本无"的间接证据，诊断页 106 行纯本地零上报（截图唯一外带方式）。
// 从此推送成败都写进 kDiagPulse（AuthApi 全局袋，两 sync 通道自动搭车），另 60 秒独立心跳
// diagPulseNow——心跳消失=APP被杀/断网，这是账本推送"哑死"（连失败请求都不发）唯一可检测信号。
int _diagRetryN = 0; // 连续失败计数（成功归零；服务器 diagWhyFor 据此说"重试N次"）
int _diagStaticAt = 0; // 静态字段上次刷新毫秒（10分钟一档，心跳60秒只带动态字段）
Future<void> _diagFillStatic() async {
  final now = DateTime.now().millisecondsSinceEpoch;
  if (now - _diagStaticAt < 600000) return;
  _diagStaticAt = now;
  try {
    final sp = await SharedPreferences.getInstance();
    AuthApi.kDiagPulse["epoch"] = sp.getString(_kLedgerEpoch) ?? "";
    // dynamic 调用绕静态检查：shelfPlacements getter 在 Isar 生成码里（CI 生成后存在），
    // 直写会+1条本地 undefined_getter 基线告警；诊断计数值仅参考，异常时保留旧值即可
    try {
      AuthApi.kDiagPulse["ledgerCnt"] =
          await (_globalIsar as dynamic).shelfPlacements.where().count();
    } catch (_) {}
    AuthApi.kDiagPulse["host"] = Platform.localHostname;
    AuthApi.kDiagPulse["app"] =
        "${AppUpdater.localVersion}+${AppUpdater.localBuild}";
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
      AuthApi.kDiagPulse["ip"] =
          ifs.expand((e) => e.addresses.map((a) => a.address)).join(",");
    } catch (_) {}
  } catch (_) {}
}

/// 心跳：静态补齐 + 动态随带 → POST /api/diag/pulse（失败不重试，sync 通道自然覆盖）
Future<void> diagPulseNow() async {
  _lpWatchdog(); // ㉖v281 守门犬搭 60 秒心跳顺风车（零新增定时器）：pending卡+推进戳停走+无在途→强制拉起
  await _diagFillStatic();
  AuthApi.kDiagPulse["pending"] = _ledgerPushPending;
  AuthApi.kDiagPulse["retryN"] = _diagRetryN;
  try {
    await AuthApi.diagPulse(Map.of(AuthApi.kDiagPulse));
  } catch (_) {}
}

Future<Map> ledgerPushNow() async {
  // ㉖v295 在途单飞：保存即推(1s)与既有定时器/强推可能同刻触发，裸并发会在await处交错、
  // 旧载荷先写基线→漏推一行等5分钟全量才收敛。在途时只置pending直接返回，
  // 由在途那次收尾时见pending补推一轮（见成功段），不新增并发路径。
  if (pushInflightBlocks(_lpInflight)) {
    _ledgerPushPending = true;
    _lpAgain = true; // ㉖v295 在途期间的新请求标记（不能用pending判：排期时它本就真，会每轮无限补推）
    return {"ok": true, "msg": "在途合并：本轮推送完成后自动补推"};
  }
  _lpInflight = true;
  try {
    // ㉖v69 世代闸：本机世代与服务器不符（服务器账本被整表替换过）→ 先拉取对齐（拉取侧清旧缓存）再重试推送
    final sp0 = await SharedPreferences.getInstance();
    final ep0 = sp0.getString(_kLedgerEpoch) ?? "";
    if (ep0.isNotEmpty && _ledgerEpochSeen != ep0) {
      final pr = await ledgerPullMerge(force: true);
      if (pr["ok"] == true && (sp0.getString(_kLedgerEpoch) ?? "") == ep0) {
        _ledgerEpochSeen = ep0;
        _lpInflight = false; // ㉖v295 递归重入前复位，否则入口守卫把自家递归判成"在途"直接返回
        return ledgerPushNow();
      }
      _ledgerPushRetry();
      return {"ok": false, "msg": "账本世代不一致，对齐失败，稍后自动重试"};
    }
    final all = await _globalIsar.shelfPlacements.where().findAll();
    final infos = {
      for (final e in await _globalIsar.labelInfos.where().findAll())
        e.goodsCode: e
    };
    final pids = {
      for (final e in await _globalIsar.recordExtras.where().findAll())
        e.goodsCode.toUpperCase(): e.palletId
    }; // 托号：整托多码同框（㉖ 键统一大写：扩展表存扫码原样，账本存大写，此前大小写不一致致托号丢失）
    // ㉖v225 拆框声明集：这些码下方显式发 pid:""（服务器认显式空串=人工确认拆出）
    final _splitSet = <String>{...?(sp0.getStringList(_kLedgerSplit))};
    // 入库搬运方式：采集流水 workType 0=AGV站台(来站=stationNo) 1=人工地面(来源=groundLocation)；无流水=手工登记
    final mvMap = <String, String>{}, srcMap = <String, String>{};
    final pnMap = <String, String>{},
        nmMap = <String, String>{},
        lotMap = <String, String>{},
        qMap = <String, double>{}; // ㉖ 零件信息回退源（LabelInfo 未缓存时用）
    final recs = await _globalIsar.scanRecords.where().findAll();
    recs.sort((a, b) => a.scanTime.compareTo(b.scanTime));
    final exMap = {
      for (final e in await _globalIsar.recordExtras.where().findAll())
        e.goodsCode.toUpperCase(): e
    }; // ㉖ 键统一大写（与 pids 同源同因）
    for (final r in recs) {
      if (r.isCancel) continue;
      final up = r.goodsCode.toUpperCase();
      if (r.workType == 0) {
        mvMap[up] = "AGV";
        srcMap[up] = r.stationNo ?? "";
      } else if (r.workType == 2) {
        mvMap[up] = "登记"; // ㉖v120 来料区登记：搬运方式=登记，来源=来料区
        srcMap[up] = "来料区";
      } else {
        mvMap[up] = "人工";
        srcMap[up] = r.groundLocation ?? "";
      }
      if ((r.mesPartNo ?? "").isNotEmpty) pnMap[up] = r.mesPartNo!;
      if ((r.mesQty ?? 0) > 0) qMap[up] = r.mesQty!;
      final ex = exMap[up];
      if ((ex?.mesItemName ?? "").isNotEmpty) nmMap[up] = ex!.mesItemName;
      // ㉖ 批次口径：优先用本机已存的 MES 标签打印时间派生（存量记录重推即自动改新口径，无需重查MES）
      final _ml = r.mesCreateTime ?? "";
      if (_ml.isNotEmpty || (ex?.mesLotNo ?? "").isNotEmpty) {
        lotMap[up] = lotFromPrintDate(_ml, ex?.mesLotNo ?? "");
      }
    }
    final allItems = all.map((p) {
      final up = p.goodsCode.toUpperCase();
      final i = infos[up];
      final pid = pids[up] ?? "";
      final mv = mvMap[up] ?? "登记";
      final src = srcMap[up] ?? "";
      // ㉖ 零件信息回退：LabelInfo 缓存仅由"服务器拉取合并"填充，本机新扫的框还没有缓存 →
      // 必须回退本机采集流水/扩展表的 MES 结果，否则网页货位账本零件号/物料/数量全空（看似"没显示该货位有货"）
      final _ok = i != null && !i.missing;
      final pn =
          _ok && (i.partNo as String).isNotEmpty ? i.partNo : (pnMap[up] ?? "");
      final nm = _ok && i.itemName.isNotEmpty ? i.itemName : (nmMap[up] ?? "");
      final lot = (lotMap[up] ?? "").isNotEmpty
          ? lotMap[up]!
          : (_ok ? lotFromPrintDate(i.createTime, i.lotNo) : "");
      // ㉖v103 数量取值改为【本机最新有效扫码优先】（11/3 现场 8894153871 虚高 80 件：LabelInfo 缓存存的是
      // 10/23 首扫 MES 值 300，本机 11/3 重扫实测 220 被旧缓存压住推上账本；档案页按流水算 920 反而对）。
      // 缓存只作兜底（本机无有效扫码记录时，如别台扫的框/拉取合并来的行）。
      final qty =
          (qMap[up] ?? 0) > 0 ? qMap[up]! : (_ok && i.qty > 0 ? i.qty : 0);
      return {
        "c": p.goodsCode,
        "l": p.loc,
        "f": p.container,
        "t": p.assignedAt,
        "mv": mv,
        if (src.isNotEmpty) "src": src,
        if (_splitSet.contains(up))
          "pid": "" // ㉖v225 拆框声明：显式空串（服务器认拆出=清托号+不连坐兄弟），非缺字段
        else if (pid.isNotEmpty)
          "pid": pid,
        if (pn.isNotEmpty) "p": pn,
        if (nm.isNotEmpty) "n": nm,
        if (qty > 0) "q": qty,
        if (lot.isNotEmpty) "b": lot,
      };
    }).toList();
    // ㉖v272 增量推送：首次/每5分钟全量对账，其余只推基线后变更行（删除走del墓碑，不受增量影响）。
    final _fullL =
        DateTime.now().difference(_lastFullLedgerPush) >= _fullPushEvery;
    final items = _fullL
        ? allItems
        : allItems.where((m) {
            final c = (m["c"] ?? "").toString();
            return _ledgerPushBase[c] != _rowSig(m);
          }).toList();
    final del = await ledgerTombs();
    if (items.isEmpty && del.isEmpty) {
      if (_fullL) _lastFullLedgerPush = DateTime.now();
      // ㉖v281 空载=无待推变更（items空=全部已在成功基线、del空=无待报墓碑）→ 清 pending：
      // 否则标志永真误导诊断"推送中"+守门犬每3分钟空拉循环（不改数据，纯标志纠正）
      _ledgerPushPending = false;
      AuthApi.kDiagPulse["pending"] = false;
      _lpMark("空载跳过(${_fullL ? "全量" : "增量"})"); // ㉖v281 增量下"无变更"变常见，留痕防误读为卡死
      return {"ok": true, "msg": "无变更"};
    }
    // ㉖v281 真实发起=最强推进证据：打推进戳+留痕（在途标志v295起由入口设置/finally复位，全函数覆盖）
    AuthApi.kDiagPulse["pushSeqAt"] = DateTime.now().millisecondsSinceEpoch;
    _lpMark("发起sync(全量=${_fullL ? "Y" : "N"} ${items.length}行/${del.length}删)");
    final r = await AuthApi.ledgerSync(items,
        del: del,
        epoch: sp0.getString(_kLedgerEpoch) ?? ""); // ㉖v69 带世代：服务器据此拦旧缓存
    {
      final _e = "${r["ok"] == true ? "" : " " + (r["msg"] ?? r["code"] ?? "?")}";
      _lpMark("sync回(ok=${r["ok"] == true ? "Y" : "N"}${_e.length > 25 ? _e.substring(0, 25) : _e})"); // ㉖v281 v281自纠：旧链式substring对短/非串消息有越界崩溃风险
    }
    // ⑲改位冲突提示：推送被他人更新数据压过的标签=本机登记未生效，弹窗提醒重新登记
    final rej = r["rejected"];
    final rejLoc = r["rejectedLoc"]; // ㉖v100 货位格式防线①：病值货位被拒回，与改位冲突分两类提示
    final rejL = rej is List ? rej.whereType<String>().toList() : <String>[];
    final rejLocL =
        rejLoc is List ? rejLoc.whereType<String>().toList() : <String>[];
    if (rejL.isNotEmpty || rejLocL.isNotEmpty) {
      debugPrint('[ledger] 拒回: 压回${rejL.length} 格式不符${rejLocL.length}');
      // ㉖v287 旧缓存拒回自动对齐（用户 11-28 两台 PDA 反复弹"货位登记冲突"实锤：弹窗只提示不处置，
      // 不点拉取就每轮推送重弹）。判据=拒回条目【全部】带"拉取自动清掉/拉取对齐"签名（服务端 5787/5799/5818
      // 三类旧缓存文案）；混入任一条真冲突（占格/回流挡/格式不符/裸键旧规则）→原弹窗照旧，绝不吞需人处置的。
      // 数据安全边界（已核合并规则）：ledgerPullMerge 只读服务器+合并本地缓存，不写服务器不触发推送；
      // 合并裁决"本机行 assignedAt ≥ 服务器行 → 保留本机"，故本机刚登记未推送的行不会被对齐冲掉。
      final allOldCache = rejectAllOldCache(rejL, rejLocL);
      var aligned = false;
      if (allOldCache && !_autoAlignBusy) {
        _autoAlignBusy = true;
        _lpMark('自动对齐起(${rejL.length}条)');
        try {
          final pr = await ledgerPullMerge(force: true);
          aligned = pr['ok'] == true;
          if (!aligned)
            _lpMark('自动对齐败:${(pr['msg'] ?? '').toString().length > 20 ? (pr['msg'] ?? '').toString().substring(0, 20) : (pr['msg'] ?? '')}');
        } catch (e) {
          aligned = false;
          _lpMark('自动对齐异常:${'$e'.length > 20 ? '$e'.substring(0, 20) : '$e'}');
        }
        _autoAlignBusy = false;
        if (aligned) {
          final rc = _globalNavigatorKey.currentContext;
          if (rc != null && rc.mounted)
            ScaffoldMessenger.of(rc).showSnackBar(SnackBar(
                backgroundColor: const Color(0xFF2E7D32),
                duration: const Duration(seconds: 5),
                content: Text(
                    "✅ ${rejL.length} 条旧缓存货位已自动对齐服务器最新登记，无需重新登记",
                    style: const TextStyle(fontSize: 13))));
        }
      }
      final ctx = aligned ? null : _globalNavigatorKey.currentContext;
      if (ctx != null) {
        // ㉖v97b 拒回条目自带原因长文案，多条可超屏——content 包滚动容器；旧文案"请重新登记"
        // 对"已出库旧缓存回推"类是误导（重登会复活幽灵行），改为按条目内原因处置
        unawaited(showDialog(
            context: ctx,
            builder: (dc) => AlertDialog(
                  icon: const Icon(Icons.sync_problem,
                      color: Colors.orange, size: 34),
                  title: Text(rejL.isEmpty
                      ? "货位格式不符"
                      : (rejLocL.isEmpty ? "货位登记冲突" : "部分登记未生效")),
                  content: SingleChildScrollView(
                      child: Text([
                    if (rejLocL.isNotEmpty)
                      "${rejLocL.length} 个标签货位编码格式不符、未上账：\n${rejLocL.take(6).join("\n")}${rejLocL.length > 6 ? " …" : ""}\n\n处理：请到「位置登记」重新选择货位——须是 NB02-A-08-2F 这类货架位或 NB03-B-13-07 这类地面格位；站台码（NB02-CK-xx）与粗区码（H09）不能作为在库货位。\n",
                    if (rejL.isNotEmpty)
                      "${rejLocL.isNotEmpty ? "————————\n" : ""}${rejL.length} 个标签的登记未生效（被其他设备更新的数据压回）：\n${rejL.take(8).join("\n")}${rejL.length > 8 ? " …" : ""}\n\n处理：条目注明已出库/作废的无需登记（本机拉取一次自动清掉）；框确实还在架上的，请到「位置登记」重新登记实际货位（先拉取对齐），并和同事核对现场。",
                  ].join())),
                  actions: [
                    FilledButton(
                        onPressed: () => Navigator.pop(dc),
                        child: const Text("知道了"))
                  ],
                )));
      }
    }
    if (r["ok"] == true) {
      // ㉖v272 更新增量基线=本次成功推送的行（拒回行不记基线→下次仍推，绝不静默丢）
      for (final m in items) {
        final c = (m["c"] ?? "").toString();
        if (!rejL.any((x) => x.contains(c)) &&
            !rejLocL.any((x) => x.contains(c))) _ledgerPushBase[c] = _rowSig(m);
      }
      if (_fullL) _lastFullLedgerPush = DateTime.now();
      await ledgerClearSentTombs(del); // 服务器已合并，本地释放已上报墓碑
      // ㉖v225 拆框声明出队：本次推送被服务器受理（未进拒回名单）的声明码=拆出已落账。
      // 拒回=本轮没进账（货位冲突等），声明保留待下次推送重试，绝不静默丢。
      if (_splitSet.isNotEmpty) {
        final _sp3 = await SharedPreferences.getInstance();
        final _rejTxt = rejL.join('\n');
        final _left = _splitSet
            .where((c) =>
                !items.any((itx) => itx["c"]?.toString().toUpperCase() == c) ||
                _rejTxt.contains(c))
            .toSet();
        if (_left.length != _splitSet.length) {
          if (_left.isEmpty)
            await _sp3.remove(_kLedgerSplit);
          else
            await _sp3.setStringList(_kLedgerSplit, _left.toList());
          // 已落账的拆框码：本机托号缓存同步清掉（否则下次推送又焊回去；
          // 且 v99 拉取自愈"只补空值"不会覆盖非空旧值，必须在此显式清零）
          for (final c in _splitSet.difference(_left)) {
            final ex = await _globalIsar.recordExtras
                .filter()
                .goodsCodeEqualTo(c)
                .findAll();
            for (final e in ex) {
              if (e.palletId.isNotEmpty) {
                e.palletId = "";
                await _globalIsar.recordExtras.put(e);
              }
            }
            final li = await _globalIsar.labelInfos
                .filter()
                .goodsCodeEqualTo(c)
                .findFirst();
            if (li != null && li.palletId.isNotEmpty) {
              li.palletId = "";
              await _globalIsar.labelInfos.put(li);
            }
          }
        }
      }
      _ledgerPushPending = false; // ㉖⑰ 推送成功清 pending
      _ledgerEpochSeen =
          sp0.getString(_kLedgerEpoch) ?? ""; // ㉖v69 推送成功=与当前世代对齐
      _diagRetryN = 0; // ㉖v199d 诊断袋：成功归零计数、记成功时刻与拒回数
      AuthApi.kDiagPulse["lastOkAt"] = DateTime.now().millisecondsSinceEpoch;
      AuthApi.kDiagPulse["lastRejN"] = rejL.length + rejLocL.length;
      if (rejL.isNotEmpty || rejLocL.isNotEmpty)
        AuthApi.kDiagPulse["lastErr"] =
            "拒回${rejL.length}+格式${rejLocL.length}"; // 被拒回=推送通了但条目没进账，与失败分开表述
    } else {
      if (r["code"] == "epochStale") {
        _ledgerEpochSeen = null; // ㉖v69 双保险：被服务器世代闸拦下 → 强制重新对齐清旧缓存
        unawaited(ledgerPullMerge(force: true));
      }
      _diagRetryN++; // ㉖v199d 诊断袋：失败原因与次数随下次搭车上报（服务器 diagWhyFor 直给"末次失败：xxx 重试N次"）
      AuthApi.kDiagPulse["lastErr"] =
          "${r["code"] ?? ""} ${r["msg"] ?? "?"}".trim();
      AuthApi.kDiagPulse["lastErrAt"] = DateTime.now().millisecondsSinceEpoch;
      _ledgerPushRetry(); // 失败30秒后自动重试
    }
    return r;
  } catch (e) {
    _diagRetryN++; // ㉖v199d 异常入袋（断网/超时等，异常对象转字符串截 140 与服务器字段上限一致）
    AuthApi.kDiagPulse["lastErr"] =
        "$e".length > 140 ? "$e".substring(0, 140) : "$e";
    AuthApi.kDiagPulse["lastErrAt"] = DateTime.now().millisecondsSinceEpoch;
    _ledgerPushRetry(); // ㉖⑰ 异常同样自动重试，防断网期间账本滞留本机
    return {"ok": false, "msg": "$e"};
  } finally {
    _lpInflight = false; // ㉖v295 全函数复位（含早退/异常路径），守门犬与并发守卫共用
    // ㉖v295 在途期间又有保存（pending被并发调用置真）→ 收尾补推一轮，1秒档语义不丢；
    // 失败路径已排30秒重试，此处不叠推（_diagRetryN>0=本轮失败）
    if (pushShouldFollowUp(_lpAgain, _diagRetryN)) {
      _lpAgain = false;
      scheduleLedgerPush(seconds: 1);
    }
  }
}

// ===== 账本删除墓碑：本地删除记入并随推送上报，避免"整表替换"误删别台PDA的数据 =====
const _kLedgerTombs = "ledger_tombstones";

Future<Map<String, int>> _loadTombs() async {
  final sp = await SharedPreferences.getInstance();
  final s = sp.getString(_kLedgerTombs) ?? "";
  if (s.isEmpty) return {};
  try {
    final m = jsonDecode(s) as Map<String, dynamic>;
    return m.map((k, v) => MapEntry(k, (v as num).toInt()));
  } catch (_) {
    return {};
  }
}

Future<void> _saveTombs(Map<String, int> m) async {
  final sp = await SharedPreferences.getInstance();
  if (m.length > 8000) {
    // 只留最新8000条，防无限膨胀
    final e = m.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    m = Map.fromEntries(e.take(8000));
  }
  await sp.setString(_kLedgerTombs, jsonEncode(m));
}

/// 记删除墓碑（拣下/整框拣下/导入替换掉的旧标签）
Future<void> ledgerMarkDeleted(Iterable<String> codes) async {
  final m = await _loadTombs();
  final now = DateTime.now().millisecondsSinceEpoch;
  var changed = false;
  for (final c in codes) {
    final up = c.toUpperCase();
    if (up.isNotEmpty) {
      m[up] = now;
      changed = true;
    }
  }
  if (changed) await _saveTombs(m);
}

/// 重新登记某标签 → 撤销其墓碑（服务器端同样"比墓碑新即复活"）
Future<void> ledgerUnmarkDeleted(Iterable<String> codes) async {
  final m = await _loadTombs();
  var changed = false;
  for (final c in codes) {
    if (m.remove(c.toUpperCase()) != null) changed = true;
  }
  if (changed) await _saveTombs(m);
}

Future<List<Map>> ledgerTombs() async {
  final m = await _loadTombs();
  return m.entries.map((e) => {"c": e.key, "t": e.value}).toList();
}

Future<void> ledgerClearSentTombs(List<Map> sent) async {
  if (sent.isEmpty) return;
  final m = await _loadTombs();
  for (final d in sent) {
    final c = d["c"]?.toString() ?? "";
    final t = (d["t"] as num?)?.toInt() ?? 0;
    if ((m[c] ?? 0) <= t) m.remove(c); // 仅清已上报的；期间又删过则保留新墓碑
  }
  await _saveTombs(m);
}

/// 从账本查某标签当前货位（出库单补记原货位用），查不到返回空串
Future<String> ledgerLocOfCode(String code) async {
  try {
    if (code.isEmpty) return "";
    final sp = await _globalIsar.shelfPlacements
        .filter()
        .goodsCodeEqualTo(code.toUpperCase())
        .findAll();
    return sp.isNotEmpty ? sp.first.loc : "";
  } catch (_) {
    return "";
  }
}

/// 从电脑服务器拉取账本并**增量合并**进本机（物料员/新PDA看库存的关键：本机没采集也能有数据）。
/// 规则与服务器一致：标签级"登记时间新者胜"；服务器墓碑比本机新→本机消位并落墓碑。
/// ⑮拉取地面排格数配置（随账本拉取顺带刷新，改动低频）
/// ㉖v122 落 SP 持久化：旧版纯内存 Map，重启即空、唯一填充点是 ledgerPullMerge 里 unawaited 的顺带刷新——
/// 竞态窗口内开选格位弹层读缺省 12（11-07 实锤：B-13 配置 18 格、实占 13 格，截图"空 -1/12"只画 12 格，
/// 13 号在账框在弹层不可见，自动分配也只在 1~12 找位）。
Future<void> pullGroundSlots() async {
  try {
    final r = await AuthApi.groundSlotsGet();
    if (r["ok"] == true) {
      CollectionLedgerExt._gSlots = Map<String, int>.from((r["slots"] as Map)
          .map((k, v) => MapEntry(k.toString(), (v as num).toInt())));
      final lt = r["lowTier"]; // ㉖v80 常用层上限随配置同步
      if (lt is num && lt >= 1 && lt <= 4)
        CollectionLedgerExt._lowTier = lt.toInt();
      // ㉖v163 默认每排格数随配置同步（服务端 def.cols = gndCols 参数），不再写死 12
      final dc = (r["def"] as Map?)?["cols"];
      if (dc is num && dc >= 1 && dc <= 200)
        CollectionLedgerExt._gndDefCols = dc.toInt();
      final sp = await SharedPreferences.getInstance(); // ㉖v122 持久化：下次启动先恢复再等网络
      await sp.setString(
          "gnd_slots_v122", jsonEncode(CollectionLedgerExt._gSlots));
    }
  } catch (e) {
    LocalLog.err('拉取地面排格数', e); // ㉖ 静默失败留痕
  }
}

/// ㉖v122 启动恢复持久格数覆盖（进采集页调用；网络刷新到点会覆盖为最新）
Future<void> gSlotsRestore() async {
  try {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString("gnd_slots_v122");
    if (s == null || s.isEmpty || CollectionLedgerExt._gSlots.isNotEmpty)
      return;
    final m = Map<String, dynamic>.from(jsonDecode(s) as Map);
    CollectionLedgerExt._gSlots =
        m.map((k, v) => MapEntry(k, (v as num).toInt()));
  } catch (_) {}
}

int _ledgerPullAtMs = 0; // ㉖ 上次【成功】拉取合并的毫秒时刻（跨页面共享，防多页重复打服务器）
DateTime? ledgerLastSyncAt; // 上次成功同步时刻（库存页头展示）

// ㉖v173c 并发合并互斥：调用点有 10+ 处（库存页 45 秒定时、扫描保存、盘点、货位图兜底…），
//   force:true 时 20 秒防抖不生效，两次合并可同时进入：都按各自快照算删除集再先后写库，
//   后写的会撞先写刚插入的行 → IsarError: Unique index violated。合并本身幂等，
//   并发时直接共用同一次结果即可（比各自跑一遍更省，也杜绝互踩）。
Future<Map>? _pullInflight;
Future<Map> ledgerPullMerge({bool force = false}) {
  final running = _pullInflight;
  if (running != null) return running;
  final f = _ledgerPullMergeInner(force: force);
  _pullInflight = f;
  return f.whenComplete(() {
    if (_pullInflight == f) _pullInflight = null;
  });
}

Future<Map> _ledgerPullMergeInner({bool force = false}) async {
  try {
    final _nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force && _nowMs - _ledgerPullAtMs < 20000) {
      return {
        "ok": true,
        "skipped": 1,
        "added": 0,
        "updated": 0,
        "deleted": 0,
        "total": -1
      }; // 20秒内刚拉过：静默跳过
    }
    final r = await AuthApi.ledgerGet(
        ghost: true); // ㉖v250 带登录态顺拉幽灵行判据集（旧服务器无此字段=空表零行为）
    if (r["ok"] != true)
      return {"ok": false, "msg": (r["msg"] ?? "拉取失败").toString()};
    // ㉖v69 世代对齐：服务器世代变化（账本整表替换）→ 先清空本机旧缓存（含墓碑/已发料缓存）再合并，杜绝新旧叠加
    final epSrv = (r["epoch"] ?? "").toString();
    if (epSrv.isNotEmpty) {
      final sp = await SharedPreferences.getInstance();
      if ((sp.getString(_kLedgerEpoch) ?? "") != epSrv) {
        await _globalIsar.writeTxn(() async {
          await _globalIsar.shelfPlacements.where().deleteAll();
          await _globalIsar.labelInfos.where().deleteAll();
          await _globalIsar.scanRecords.where().deleteAll();
          await _globalIsar.recordExtras.where().deleteAll();
          await _globalIsar.outboundOrders.where().deleteAll();
        });
        await sp.remove(
            "req_issued_barcodes"); // 领料已发料缓存（与 requisition_page 私有常量同值）
        await _saveTombs({}); // 旧墓碑会挡住新账本行拉入，一并清
        await sp.setString(_kLedgerEpoch, epSrv);
      }
      _ledgerEpochSeen = epSrv;
    }
    final items = List<Map>.from(r["items"] ?? []);
    final tomb = List<Map>.from(r["tomb"] ?? []);
    // ㉖v250 幽灵行判据集（服务端 ?ghost=1 且已登录才回；旧服务器无字段=空集=本功能不触发）
    //   码→出库时刻映射：本机登记晚于出库=退料回流/在途未推（保留），早于出库=拣走未同步的旧幽灵行（删除）。
    final ghostShip = <String, int>{
      for (final g in (r["ghost"] as List? ?? const []))
        (g is Map ? (g["c"] ?? "").toString().toUpperCase() : ""):
            (g is Map ? (g["at"] as num?)?.toInt() ?? 0 : 0)
    }..removeWhere((k, _) => k.isEmpty);
    final local = await _globalIsar.shelfPlacements.where().findAll();
    // ㉖v82 清理本机遗留拼接行（"A; B"）：服务器已拆单码且不再存拼接行，这类本地行是导入时代遗留的幽灵数据——
    // 每次推送被服务器拆行命中墓碑，旧版触发"货位登记冲突"弹窗死循环；拉取时直接删除
    final ghosts = local
        .where((p) => p.goodsCode.contains(';') || p.goodsCode.contains('；'))
        .toList();
    if (ghosts.isNotEmpty) {
      await _globalIsar.writeTxn(() async {
        await _globalIsar.shelfPlacements
            .deleteAll(ghosts.map((e) => e.id).toList());
      });
      local.removeWhere(ghosts.contains);
    }
    // ㉖v127 同码多行自愈（PDA-00206「账本拉取合并 IsarError: Unique index violated」根因）：
    //   设备本地 shelfPlacements 若残留同 goodsCode 多行（历史导入/并发写脏数据），localMap 只映射其中一行、
    //   删除分支也只删该行，随后 putAll 新行会撞上其余残留同码行触发唯一索引冲突、整批合并失败。
    //   合并前先按码归一：保留 assignedAt 最新的一行，其余删除并从 local 移除，使 localMap 与物理行一致。
    {
      final byCode = <String, List<ShelfPlacement>>{};
      for (final p in local)
        (byCode[p.goodsCode.toUpperCase()] ??= <ShelfPlacement>[]).add(p);
      final dupIds = <int>[];
      for (final g in byCode.values) {
        if (g.length < 2) continue;
        g.sort((a, b) => b.assignedAt.compareTo(a.assignedAt)); // 最新在前
        for (var i = 1; i < g.length; i++) dupIds.add(g[i].id);
      }
      if (dupIds.isNotEmpty) {
        await _globalIsar
            .writeTxn(() => _globalIsar.shelfPlacements.deleteAll(dupIds));
        local.removeWhere((p) => dupIds.contains(p.id));
      }
    }
    final localMap = {for (final p in local) p.goodsCode.toUpperCase(): p};
    final tombMap = await _loadTombs();
    var added = 0, updated = 0, deleted = 0;
    final upserts = <ShelfPlacement>[];
    final _seenCode =
        <String>{}; // ㉖v127 兜底：服务器 items 若同码重复，只入列一次，防 putAll 撞唯一索引
    final infoUpserts = <LabelInfo>[];
    final rmIds = <int>{};
    final tombAdds = <String, int>{};
    final pidPatches = <String, String>{}; // ㉖v99 跳过行的托号补写集（码→托号）
    final now = DateTime.now().millisecondsSinceEpoch;
    // ㉖v195 僵尸墓碑自愈：墓碑挡住拉入 + 服务器账本【已有该码在架行】(t>0) + 墓碑超10分钟宽限
    // → 判僵尸撤碑复活。动因（11-15 现场实锤）：v173c 并发竞态把在架行误删并落碑后，该设备拉取、
    //   重启、重装全救不回——墓碑台账存 SharedPreferences 随重装保留，epoch 未变不清缓存，"拉取+重启
    //   都没用"即此病灶（僵尸碑永久挡行=各设备在架数不一致/点名清单缺框的又一根源）。
    //   安全性：真删除的墓碑要等服务器账本重出现该码在架行才会被判僵尸（删了又正常重登=本就该复活），
    //   且 10 分钟宽限期覆盖"删除尚未推上服务器"的断网重推窗口，不会截断正常删除上报。
    final _srvByCode = {
      for (final x in items) (x["c"] ?? "").toString().trim().toUpperCase(): x
    };
    final tombZombie = <String>{};
    tombMap.forEach((c, tv) {
      final sx = _srvByCode[c];
      final st = sx == null ? 0 : ((sx["t"] as num?)?.toInt() ?? 0);
      if (st > 0 && tv < now - 600000) {
        tombZombie.add(c);
      }
    });
    for (final x in items) {
      final c = (x["c"] ?? "").toString().trim().toUpperCase();
      final l = (x["l"] ?? "").toString().trim().toUpperCase();
      if (c.isEmpty || l.isEmpty) continue;
      final t = (x["t"] as num?)?.toInt() ?? 0;
      if ((tombMap[c] ?? 0) >= t && t > 0) {
        if (!tombZombie.contains(c)) continue; // 本机已删除且更新 → 不复活
        final _bt = DateTime.fromMillisecondsSinceEpoch(tombMap[c] ?? 0);
        LocalLog.op('账本墓碑自愈',
            '僵尸墓碑撤除复活：$c（本机碑 ${_bt.month}/${_bt.day} ${_bt.hour}:${_bt.minute.toString().padLeft(2, "0")}，服务器在架行更新且已超10分钟宽限）'); // 复活放行（碑随本轮写回撤销）
      }
      final me = localMap[c];
      if (me != null && me.assignedAt >= t) {
        // ㉖v99 托号自愈：行未变化走跳过分支，但旧版缓存的 LabelInfo 没有托号——服务器有而本机无则补写，
        // 否则该设备永远拿不到"别机整托扫入"的托号知识，框合并退化成按货位拆→在库框数各设备不一致（314 vs 305）
        final pid0 = (x["pid"] ?? "").toString().trim().toUpperCase();
        if (pid0.isNotEmpty) pidPatches[c] = pid0;
        continue;
      }
      if (!_seenCode.add(c)) continue; // ㉖v127 同码重复行只入列一次，防 putAll 撞唯一索引
      upserts.add(ShelfPlacement()
        ..goodsCode = c
        ..loc = l
        ..container = (x["f"] ?? "").toString()
        ..operator = (x["by"] ?? "拉取合并").toString()
        ..assignedAt = t > 0 ? t : now);
      final pn = (x["p"] ?? "").toString().toUpperCase();
      if (pn.isNotEmpty) {
        infoUpserts.add(LabelInfo()
          ..goodsCode = c
          ..partNo = pn
          ..itemName = (x["n"] ?? "").toString()
          ..qty = (x["q"] as num?)?.toDouble() ?? 0
          ..lotNo = (x["b"] ?? "").toString()
          ..palletId = (x["pid"] ?? "")
              .toString()
              .trim()
              .toUpperCase() // ㉖v99 托号入缓存（框合并键优先按托）
          ..missing = false
          ..syncedAt = now);
      }
      if (me == null)
        added++;
      else {
        rmIds.add(me.id);
        updated++;
      }
    }
    // 服务器墓碑比本机新 → 本机消位并落墓碑（别台拣下的框这里同步消失）
    for (final d in tomb) {
      final c = (d["c"] ?? "").toString().trim().toUpperCase();
      final t = (d["t"] as num?)?.toInt() ?? 0;
      if (c.isEmpty || t == 0) continue;
      final me = localMap[c];
      if (me != null && me.assignedAt > t) continue; // 本机后来重新登记 → 保留
      if (me != null) {
        rmIds.add(me.id);
        deleted++;
      }
      if ((tombMap[c] ?? 0) < t) tombAdds[c] = t;
    }
    // ㉖v250 幽灵行自愈：ghostShip 内且本机在架的框 = 服务器"账本无行+已出库+无碑"→ 本机缓存摘不掉的
    //   幽灵（墓碑通道依赖碑存在，碑被滚动清理后永久失效，各设备在架数不一致，用户 11-25 实锤多 1 框）。
    //   时间戳比对区分幽灵与回流（与墓碑通道 assignedAt>t 保留同原理，替代固定时间窗）：
    //   幽灵=本机行登记于出库【之前】（拣走未同步的旧行，登记早于出库）；退料回流=出库【之后】重扫
    //   （assignedAt>出库时刻，本机行是回流新行）→ 保留。宁漏不错删：本机无该行不动、回流行不删、
    //   只删 shelfPlacements 行不落碑（该框日后正常重登可复活）。
    var ghostDel = 0;
    if (ghostShip.isNotEmpty) {
      for (final p in local) {
        final c = p.goodsCode.toUpperCase();
        final shipAt = ghostShip[c];
        if (shipAt == null || shipAt == 0) continue;
        if (rmIds.contains(p.id)) continue; // 本轮已被墓碑通道删
        if (p.assignedAt > shipAt) continue; // 本机登记晚于出库 = 退料回流/在途新行 → 保留（防误删）
        rmIds.add(p.id);
        ghostDel++;
        LocalLog.op('账本幽灵自愈',
            '本机幽灵行删除：$c（服务器账本无行+已出库无碑，本机登记 ${p.assignedAt} 早于出库 $shipAt）');
      }
    }
    await _globalIsar.writeTxn(() async {
      if (rmIds.isNotEmpty)
        await _globalIsar.shelfPlacements.deleteAll(rmIds.toList());
      if (upserts.isNotEmpty) await _globalIsar.shelfPlacements.putAll(upserts);
      if (infoUpserts.isNotEmpty) {
        for (final e in infoUpserts) {
          await _globalIsar.labelInfos
              .filter()
              .goodsCodeEqualTo(e.goodsCode)
              .deleteAll();
        }
        await _globalIsar.labelInfos.putAll(infoUpserts);
      }
      // ㉖v99 托号自愈：未变化跳过行的旧 LabelInfo 缓存缺托号 → 从服务器账本补写（只补空值不覆盖本机真值）
      for (final e in pidPatches.entries) {
        final li = await _globalIsar.labelInfos
            .filter()
            .goodsCodeEqualTo(e.key)
            .findFirst();
        if (li != null && li.palletId.isEmpty) {
          li.palletId = e.value;
          await _globalIsar.labelInfos.put(li);
        }
      }
    });
    if (tombAdds.isNotEmpty || tombZombie.isNotEmpty) {
      final m = await _loadTombs();
      m.addAll(tombAdds);
      // ㉖v195 僵尸墓碑撤销落账：仅撤本轮判定的码；本轮又落了更新墓碑（真删除重报）的保留新碑。
      // 服务器该码若恰在写库前又被别台删除，墓碑会在下次拉取的"服务器墓碑比本机新"分支重新落下，
      // 自愈不会把真删除的碑永久抹掉
      for (final c in tombZombie) {
        if (tombAdds.containsKey(c)) continue; // 本轮又落了新碑（真删除）→ 保留
        m.remove(c);
      }
      await _saveTombs(m);
    }
    unawaited(pullGroundSlots()); // ⑮顺带刷新地面排格数
    _ledgerPullAtMs = DateTime.now().millisecondsSinceEpoch;
    ledgerLastSyncAt = DateTime.now();
    return {
      "ok": true,
      "added": added,
      "updated": updated,
      "deleted": deleted,
      "ghostDeleted": ghostDel, // ㉖v250 幽灵行自愈计数（本机缓存与服务器对平的框数，调用方留痕用）
      "total": items.length,
      "rev": (r["rev"] as num?)?.toInt() ?? -1, // ㉖v94u 服务器账本版本留痕（盘点基准快照对账用）
      "srvAt": (r["at"] ?? "").toString(),
      "srvBy": (r["by"] ?? "").toString(),
    };
  } catch (e) {
    LocalLog.err('账本拉取合并', e); // ㉖ 静默自动刷新的失败也留痕（返回值 ok:false 供调用方提示）
    return {"ok": false, "msg": "$e"};
  }
}

/// 从账本拣下这些标签（出库/发料用），并尽快推送电脑。找不到/已不在账本不报错。
Future<void> ledgerRemoveAndPush(Iterable<String> codes) async {
  try {
    final gone = <String>[];
    await _globalIsar.writeTxn(() async {
      for (final c in codes) {
        final olds = await _globalIsar.shelfPlacements
            .filter()
            .goodsCodeEqualTo(c)
            .findAll();
        if (olds.isNotEmpty) {
          gone.add(c);
          await _globalIsar.shelfPlacements
              .deleteAll(olds.map((e) => e.id).toList());
        }
      }
    });
    if (gone.isNotEmpty)
      await ledgerMarkDeleted(gone); // 记墓碑：服务器合并时同步删除，别台PDA可拉取感知
    scheduleLedgerPush(seconds: 8);
  } catch (e) {
    // ㉖v209 从静默 debugPrint 升级为异常上报：本机删除/墓碑失败=该框服务器账本仍显示在架，
    // 但发料已记 issued（服务器 inIssued 闸会拦他单发它），若不排查就成"账面在架、实际已拣"的
    // 幽灵在架框。走 LocalLog 上报通道，服务器 errlog 页可见（带设备/时刻，可定位哪台、哪批码）。
    LocalLog.err('领料拣下摘账本失败(本批码数=${codes.length})，服务器账本可能残留该框', e);
  }
}

/// 整框拣下：发料/出库扫到任一标签，同框兄弟码（同托号，或无托号时同货位+同零件号）一并消位。
/// 与库存框键口径一致，避免"一框两码只消一码"导致账面仍显示在库。
Future<void> ledgerRemoveBoxAndPush(String code) async {
  final up = code.toUpperCase();
  final codes = <String>{up};
  try {
    final extra = await _globalIsar.recordExtras
        .filter()
        .goodsCodeEqualTo(up)
        .findFirst();
    final pid = extra?.palletId ?? "";
    if (pid.isNotEmpty) {
      final mates = await _globalIsar.recordExtras
          .filter()
          .palletIdEqualTo(pid)
          .findAll();
      codes.addAll(mates.map((m) => m.goodsCode.toUpperCase()));
    } else {
      final self = await _globalIsar.shelfPlacements
          .filter()
          .goodsCodeEqualTo(up)
          .findAll();
      final info = await _globalIsar.labelInfos
          .filter()
          .goodsCodeEqualTo(up)
          .findFirst();
      if (self.isNotEmpty && info != null && info.partNo.isNotEmpty) {
        final all = await _globalIsar.shelfPlacements.where().findAll();
        for (final p in all) {
          if (p.loc != self.first.loc) continue;
          final i = await _globalIsar.labelInfos
              .filter()
              .goodsCodeEqualTo(p.goodsCode)
              .findFirst();
          if (i != null && i.partNo == info.partNo)
            codes.add(p.goodsCode.toUpperCase());
        }
      }
    }
  } catch (e) {
    debugPrint("[ledger] 整框扩展失败（仅拣本码）：$e");
  }
  await ledgerRemoveAndPush(codes);
}

Timer? _pushScanTimer;
bool _scanPushPending = false; // ㉖ 有未推送的流水变更
final ValueNotifier<int> kScanSync = ValueNotifier(0); // 0=已同步 1=待同步 2=失败重试中
bool get scanPushPending => _scanPushPending;
void scheduleScanPush({int seconds = 15}) {
  _scanPushPending = true;
  kScanSync.value = 1;
  // ㉖⑭ 节流不重置：已在等就让它到点触发。原实现每次扫码重置60秒定时器，连续扫码流水永远推不出去（网页"很晚才显示"根因）
  if (_pushScanTimer?.isActive == true) return;
  _pushScanTimer = Timer(Duration(seconds: seconds), scanPushNow);
}

void _scanPushRetry() {
  _pushScanTimer?.cancel();
  _pushScanTimer =
      Timer(const Duration(seconds: 30), scanPushNow); // 失败30秒后自动重试
}

/// 采集流水全量推送电脑（含作废标记，按 标签|批次|时间 键去重）
Future<void> scanPushNow() async {
  try {
    final all = await _globalIsar.scanRecords.where().findAll();
    if (all.isEmpty) return;
    final extras = {
      for (final e in await _globalIsar.recordExtras.where().findAll())
        e.goodsCode: e
    };
    final allItems = all.map((r) {
      final x = extras[r.goodsCode.toUpperCase()];
      final _sk =
          "${r.goodsCode}|${r.batchId}|${r.scanTime.millisecondsSinceEpoch}";
      return {
        "k": _sk,
        "code": r.goodsCode,
        "wt": r.workType,
        "st": r.stationNo ?? "",
        "gl": r.groundLocation ?? "",
        "ct": r.containerType ?? "",
        "rm": r.remark,
        "batch": r.batchId,
        "cx": r.isCancel,
        "cxAt": _cxLocalOpAt[_sk] ?? 0, // ㉖v122 本机主动作废/恢复时刻（0=非主动），服务器新者胜仲裁
        "t": r.scanTime.millisecondsSinceEpoch,
        "pn": r.mesPartNo ?? "",
        "q": r.mesQty ?? 0,
        "mk": r.mesCreateTime ?? "",
        "op": x?.operator ?? "",
        "nm": x?.mesItemName ?? "",
        "mc":
            x?.mesMitem ?? "", // ㉖v98c 物料号（MES MITEM_CODE），服务器沉淀零件号→物料号字典供全量回补
        // ㉖ 批次口径：按 MES 标签打印时间派生，缺失回退原 LOT_NO
        "lot": lotFromPrintDate(r.mesCreateTime ?? "", x?.mesLotNo ?? ""),
        "pid": x?.palletId ?? "",
      };
    }).toList();
    // ㉖v272 增量推送：首次/每5分钟全量对账，其余只推基线后变更行（服务端只upsert不删缺失行，安全）。
    final _fullS =
        DateTime.now().difference(_lastFullScanPush) >= _fullPushEvery;
    final items = _fullS
        ? allItems
        : allItems.where((m) {
            final k = (m["k"] ?? "").toString();
            return _scanPushBase[k] != _rowSig(m);
          }).toList();
    if (items.isEmpty) {
      if (_fullS) _lastFullScanPush = DateTime.now();
      _scanPushPending = false;
      return;
    }
    final res = await AuthApi.scanlogSync(items);
    if (res["ok"] == true) {
      for (final m in items) {
        _scanPushBase[(m["k"] ?? "").toString()] = _rowSig(m);
      }
      if (_fullS) _lastFullScanPush = DateTime.now();
      _scanPushPending = false;
      kScanSync.value = 0; // ㉖⑭ 推送成功：状态归零，网页30秒内可见
      _cxLocalOpAt.removeWhere((k, _) => items
          .any((e) => e["k"] == k)); // v122 已上报的主动操作时刻清登记（防下次推送带旧时刻误压服务器更新状态）
      // ㉖v122 服务器权威回写：网页/别端对本机该条流水做过作废或恢复（cxKept=[k,服务器cx]），
      // 本机 Isar 旧状态必须跟服务器对齐——否则 app 列表永远显示"正常"、网页显示"作废"（11-07 18:43 实锤）。
      final kept = res["cxKept"];
      if (kept is List && kept.isNotEmpty) {
        for (final e in kept) {
          if (e is! List || e.length < 2) continue;
          final k = e[0].toString();
          final cx = e[1] == true;
          final seg = k.split('|'); // 键格式：标签|批次|扫码毫秒
          if (seg.length < 3) continue;
          final ms = int.tryParse(seg[2]);
          if (ms == null) continue;
          final recs = await _globalIsar.scanRecords
              .filter()
              .batchIdEqualTo(seg[1])
              .findAll();
          for (final rr in recs) {
            if (rr.goodsCode.toUpperCase() != seg[0].toUpperCase()) continue;
            if (rr.scanTime.millisecondsSinceEpoch != ms) continue;
            if (rr.isCancel == cx) continue;
            await _globalIsar.writeTxn(() async {
              rr.isCancel = cx;
              await _globalIsar.scanRecords.put(rr);
            });
            break;
          }
        }
        // 历史批次聚合缓存随下次进页重建刷新（本函数为顶层函数，够不到 State 的 _histInvalidate；与账本静默合并同行为）
      }
    } else {
      debugPrint("[scanlog] 同步失败：${res["msg"]}");
      kScanSync.value = 2;
      _scanPushRetry();
    }
  } catch (e) {
    debugPrint("[scanlog] 同步异常：$e");
    kScanSync.value = 2;
    _scanPushRetry();
  }
}

// ===== ㉖⑭ 采集记录作废/恢复（替代物理删除：留痕可逆，网页流水同步显示）=====
/// ㉖v122 本机主动作废/恢复时刻登记表（键=流水 k=标签|批次|扫码毫秒）：
/// 随流水推送上报 cxAt，服务器按"新者胜"仲裁——主动操作能生效，旧缓存回灌会被压回（两者不再互相打架）。
final Map<String, int> _cxLocalOpAt = {};
String scanlogKeyOf(ScanRecord r) =>
    "${r.goodsCode}|${r.batchId}|${r.scanTime.millisecondsSinceEpoch}";

/// 作废一条采集记录：标记 isCancel + 释放站台 + 联动整框消账 + 撤回全局防重 + 立即推流水
Future<void> scanRecordCancel(Isar isar, ScanRecord r) async {
  _cxLocalOpAt[scanlogKeyOf(r)] =
      DateTime.now().millisecondsSinceEpoch; // ㉖v122 登记主动操作时刻
  await isar.writeTxn(() async {
    r.isCancel = true;
    await isar.scanRecords
        .put(r); // ㉖ Isar3.x 对象无 save() 方法，用集合 put 更新（CI analyze 抓出）
    if (r.workType == 0 && r.stationNo != null) {
      final batch =
          await isar.batchInfos.filter().batchIdEqualTo(r.batchId).findFirst();
      if (batch != null) {
        final mut = batch.usedStation.toList()..remove(r.stationNo);
        batch.usedStation = mut;
        await isar.batchInfos.put(batch);
      }
    }
  });
  final up = r.goodsCode.toUpperCase();
  // 本地 scanRecords 存扫码原样大小写，按本条记录的值查同码是否还有生效采集
  final stillActive = await isar.scanRecords
      .filter()
      .goodsCodeEqualTo(r.goodsCode)
      .isCancelEqualTo(false)
      .findFirst();
  if (stillActive == null) {
    // 该标签已无生效采集：整框从账本拣下(墓碑同步服务器) + 撤回 seenIn 防重允许重扫
    await ledgerRemoveBoxAndPush(up);
    unawaited(AuthApi.labelUnsee(up));
    unawaited(
        AuthApi.agvQueueCancel([up])); // ㉖v69 作废即撤车：该货物在排队/已下发的AGV任务同步取消，防车白跑一趟
  }
  unawaited(scanPushNow()); // 作废即刻上墙，网页入库流水秒级变"作废"
}

/// 恢复一条已作废记录：清标记 + 若账本无此码则按原货位重建登记 + 立即推流水
Future<void> scanRecordRestore(Isar isar, ScanRecord r) async {
  _cxLocalOpAt[scanlogKeyOf(r)] =
      DateTime.now().millisecondsSinceEpoch; // v122 登记主动操作时刻
  await isar.writeTxn(() async {
    r.isCancel = false;
    await isar.scanRecords.put(r); // ㉖ 同作废：Isar3.x 用 put 更新
    if (r.workType == 0 && r.stationNo != null) {
      final batch =
          await isar.batchInfos.filter().batchIdEqualTo(r.batchId).findFirst();
      if (batch != null && !batch.usedStation.contains(r.stationNo)) {
        batch.usedStation = [...batch.usedStation, r.stationNo!];
        await isar.batchInfos.put(batch);
      }
    }
  });
  final up = r.goodsCode.toUpperCase();
  final inLedger =
      await isar.shelfPlacements.filter().goodsCodeEqualTo(up).findFirst();
  if (inLedger == null) {
    // 作废期间已消账：按采集记录原货位重建（AGV=站台 人工=地面格位）
    final loc = (r.workType == 0 ? r.stationNo : r.groundLocation) ?? "";
    if (loc.isNotEmpty &&
        (RegExp(r'^NB0[23]-[A-H]-\d{1,2}-(\d{1,3}|[1-4]F)$').hasMatch(loc) || // ㊲v338 地面格号放宽3位
            RegExp(r'^NB04-[A-H]-\d{2}-\d{3}$').hasMatch(loc))) {
      // ㉖v120d 来料区结构域（排2位格3位；范围=服务器参数闸）
      final extra =
          await isar.recordExtras.filter().goodsCodeEqualTo(up).findFirst();
      await isar.writeTxn(() async {
        await isar.shelfPlacements.put(ShelfPlacement()
          ..goodsCode = up
          ..loc = loc
          ..container = r.containerType ?? ""
          ..operator = extra?.operator ?? (Auth.user?.name ?? "恢复重建")
          ..assignedAt = DateTime.now().millisecondsSinceEpoch);
      });
      await ledgerUnmarkDeleted([up]); // 撤销墓碑，服务器"比墓碑新即复活"
      scheduleLedgerPush(seconds: 5);
    }
  }
  unawaited(scanPushNow()); // 恢复即刻回写，网页流水变回"正常"
}

/// 单张出库单推送电脑（按单号去重覆盖，核对状态变化也会更新）
void outboundPushNow(OutboundOrder ob) {
  () async {
    try {
      final items = (jsonDecode(ob.itemsJson) as List);
      final res = await AuthApi.outboundSync({
        "orderNo": ob.orderNo,
        "createdAt": ob.createdAt,
        "toLoc": ob.toLoc,
        "operator": ob.operator,
        "status": ob.status,
        "linkReqNo": ob.linkReqNo,
        "items": items,
      });
      if (res["ok"] != true) debugPrint("[outbound] 同步失败：${res["msg"]}");
    } catch (e) {
      debugPrint("[outbound] 同步异常：$e");
    }
  }();
}
