import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:isar/isar.dart';
// ignore: unused_import  ← Android 链接 Isar 原生库必需，勿删
import 'package:isar_flutter_libs/isar_flutter_libs.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:vibration/vibration.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:mime/mime.dart';
import 'dart:convert';
import 'dart:async'; //app_auth 心跳 Timer
// =========【改动1：新增权限依赖导入】=========
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart'; //新增导入
// =========【👉 在这里粘贴 RSA加密 + mesLogin 代码！！】=========
import 'dart:typed_data';
import 'dart:ui' as ui; // ㉖v74 缺料反馈图片分享：RenderRepaintBoundary 截取 PNG
import 'package:flutter/rendering.dart'; // ㉖v74 RenderRepaintBoundary 类型（material 不导出）
import 'dart:math' as math; // 地图页三角函数（part文件共享主库导入）

import 'package:pointycastle/export.dart' hide Padding, State;
import 'package:pointycastle/asn1.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart'; // AGV实时调度大屏WebView
import 'package:audioplayers/audioplayers.dart';
import 'package:archive/archive.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:flutter_local_notifications/flutter_local_notifications.dart'; // ⑭系统通知
import 'package:flutter_tts/flutter_tts.dart'; // ⑭系统TTS
import 'pick_route.dart'; // ㉖v217 地面排取货路线（独立库文件=可 dart run 脱 App 单测）
import 'ledger_reject_class.dart'; // ㉖v287 拒回分类纯函数（独立库=单测锁安全线：真冲突绝不自动对齐）
import 'ledger_push_sched.dart'; // ㉖v295 推送调度判定纯函数（独立库=单测锁：抢占/单飞/补推三规则）

part 'main.g.dart';
part 'web_service.dart'; // WiFi网页门户：批次列表/任意批次下载/基准CSV上传
part 'inventory_page.dart'; // 盘点模式：任务/基准绑定/扫码判定/差异报表
part 'app_auth.dart'; // 账号登录+角色+服务端鉴权：登录门禁/心跳/远程停用/用户管理
part 'direct_transfer_page.dart'; // MES直调：扫转入货位+物料标签累计，提交SaveTRBarcodes转单
part 'outbound_page.dart'; // 出库单：直调提交落库→逐箱扫码备料核销→导出对照
part 'location_reg_page.dart';
part 'wmas_api.dart';
part 'collection_ledger.dart'; // 位置登记：上架/移库/拣下统一入口 + WPS货架账本导入
part 'inventory_stock_page.dart'; // 库存：期初+入库流水(采集派生)-出库流水(直调派生)，货架库位占用登记
part 'requisition_page.dart'; // 领料单：物料员下单/签收，仓管接单/扫码发料，服务端状态机
part 'agv_api.dart'; // AGV调度系统(哈工库讯RCS)：任务/车辆/交管监控 + 实时大屏WebView + 设置
part 'local_log.dart'; // ⑤本地审计日志 + ⑦全局异常兜底落盘 + 审计查看页
part 'diag_page.dart'; // ⑥设备诊断页
part 'display_prefs_page.dart'; // 第3档 显示与扫码偏好（字号/聚焦/默认框型/领料默认值上云）
part 'inspect_page.dart'; // ㉖④ 检验模式：AGV下架检验→备注→原样归位
part 'tab_custom_page.dart'; // ㉖v53 首页模块自定义：页签顺序/显隐/使用习惯自学习
part 'loc_map_page.dart'; // ③货位占用可视化
part 'dash_page.dart'; // ⑥数据驾驶舱：KPI+7日趋势
part 'agv_map_page.dart'; // ①2D实时地图
part 'agv_report_page.dart'; // ⑦AGV效率报表
part 'update_page.dart'; // ⑬APK自动更新
part 'upgrade_gate.dart'; // ㉖v243 强制升级闸门：低于管理员版本线锁升级页（只拦业务+离线宽限，复用⑬下载器）
part 'self_heal_gate.dart'; // ㉖v283 系统自愈门禁：崩溃/断网/断电重启期间全屏锁禁操作，服务端 boot 就绪状态机为权威判据
part 'console_web_page.dart'; // ㉖⑯ 网页控制台驾驶舱（内嵌全功能）
part 'notify_service.dart'; // ⑭系统通知+语音播报
part 'shortage_report_page.dart'; // ㉖v74 缺料反馈：一键生成生产部格式缺料单，分享微信
part 'req_ledger_page.dart'; // ㉖v76 领料账本：时间窗消耗聚合/撑几天预警/一键续领/呆滞榜/报告分享
part 'mitem_backfill_page.dart'; // ㉖v98c 物料号补录：扫标签查MES取MITEM_CODE上收，字典回补老标签导出列
part 'shortage_entry.dart'; // ㉖v177 缺料入口：建单/库存/档案/模板四处一键反馈，自动带全厂真实缺口数（一期·服务端零改动）
part 'watch_list_page.dart'; // ㉖v179 我的预约来料：物料员独立页（候选/列表全走服务器口径，与缺料反馈打通）

/// 未读消息计数（30秒轮询累加，打开消息中心清零；领料页铃铛角标用）
final ValueNotifier<int> kUnreadMsgs = ValueNotifier<int>(0);

/// ⑬全局导航key：更新弹窗用（App启动即可弹，不依赖某页面context）
final GlobalKey<NavigatorState> _globalNavigatorKey =
    GlobalKey<NavigatorState>();

/// 全局底部扫码条：固定在页面底部，扫码枪输入永远有落点；提交后由各页处理器清空回焦
class ScanBar extends StatelessWidget {
  final TextEditingController ctrl;
  final FocusNode focus;
  final String hint;
  final void Function(String) onSubmit;
  final VoidCallback? camera;
  const ScanBar(
      {super.key,
      required this.ctrl,
      required this.focus,
      required this.hint,
      required this.onSubmit,
      this.camera});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(
          10, 8, 10, 8 + MediaQuery.of(context).padding.bottom),
      decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE0E0E0)))),
      child: Row(children: [
        Expanded(
            child: TextField(
          controller: ctrl,
          focusNode: focus,
          autofocus: kAutoFocus, // 第3档 扫码自动聚焦开关
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
              hintText: hint,
              isDense: true,
              filled: true,
              fillColor: const Color(0xFFF2F3FA),
              prefixIcon: const Icon(Icons.qr_code_scanner,
                  size: 20, color: Color(0xFF515BD4)),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: 11)),
          onSubmitted: (v) {
            final s = v.trim();
            if (s.isNotEmpty) onSubmit(s);
          },
        )),
        if (camera != null) ...[
          const SizedBox(width: 8),
          SizedBox(
              height: 42,
              child: ElevatedButton(
                  onPressed: camera,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF515BD4),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12)),
                  child: const Text("相机", style: TextStyle(fontSize: 12)))),
        ],
      ]),
    );
  }
}
// ============粘贴刚刚更新好的rsaEncryptPemKey函数============

class MesConfig {
  static const String keyHost = "mes_host";
  static const String keyPort = "mes_port";
  static const keyAccount = "mes_account";
  static const keyPwd = "mes_pwd";
  static const keyToken = "mes_token";
  static const keyTimeout = "mes_timeout";
  // 新增两个key
  static const String keyModuleId = "mes_moduleId";
  static const String keyOrgId = "mes_orgId";

  // ========== 新增：登录返回的 OrgId、UserInfoId 等 ==========
  static const String keyMesOrgId = "mes_org_id";
  static const String keyMesUserId = "mes_user_id";
  static const String keyMesUserName = "mes_user_name";
  static const String keyMesDisplayName = "mes_display_name";
  static const String keyMesModuleId = "mes_module_id";

  //保存配置
  static Future<void> saveConfig({
    required String host,
    required String port,
    required String account,
    required String pwd,
    required String token,
    required int timeout,
    required String moduleId, //新增
    required String orgId, //新增
  }) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(keyHost, host);
    await sp.setString(keyPort, port);
    await sp.setString(keyAccount, account);
    await sp.setString(keyPwd, pwd);
    await sp.setString(keyToken, token);
    await sp.setInt(keyTimeout, timeout);
    // 新增保存
    await sp.setString(keyModuleId, moduleId);
    await sp.setString(keyOrgId, orgId);
  }

  //读取配置
  static Future<Map<String, dynamic>> getConfig() async {
    final sp = await SharedPreferences.getInstance();
    return {
      "host": sp.getString(keyHost) ?? "172.25.1.141",
      "port": sp.getString(keyPort) ?? "6689",
      "account": sp.getString(keyAccount) ?? "",
      "pwd": sp.getString(keyPwd) ?? "",
      "token": sp.getString(keyToken) ?? "",
      "timeout": sp.getInt(keyTimeout) ?? 10,
      //新增读取
      "moduleId": sp.getString(keyModuleId) ?? "",
      "orgId": sp.getString(keyOrgId) ?? "",
    };
  }

  // ========== 清除 Token（退出登录用） ==========
  static Future<void> clearToken() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(keyToken);
    await sp.remove(keyMesOrgId);
    await sp.remove(keyMesUserId);
    await sp.remove(keyMesUserName);
    await sp.remove(keyMesDisplayName);
    await sp.remove(keyMesModuleId);
  }

  // ========== 新增：保存登录成功后的用户信息 ==========
  static Future<void> saveLoginInfo({
    required String token,
    required String orgId,
    required String userId,
    required String userName,
    required String displayName,
    String moduleId = "",
  }) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(keyToken, token);
    await sp.setString(keyMesOrgId, orgId);
    await sp.setString(keyMesUserId, userId);
    await sp.setString(keyMesUserName, userName);
    await sp.setString(keyMesDisplayName, displayName);
    await sp.setString(keyMesModuleId, moduleId);
  }

  // ========== 新增：读取 MES Token ==========
  static Future<String> getToken() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(keyToken) ?? "";
  }

  // ========== 新增：读取登录返回的 OrgId ==========
  static Future<String> getOrgId() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(keyMesOrgId) ?? "";
  }

  // ========== 新增：读取登录下发的 ModuleId ==========
  static Future<String> getModuleId() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(keyMesModuleId) ?? "";
  }

  // ========== 新增：读取用户信息 ==========
  static Future<Map<String, String>> getUserInfo() async {
    final sp = await SharedPreferences.getInstance();
    return {
      "orgId": sp.getString(keyMesOrgId) ?? "",
      "userId": sp.getString(keyMesUserId) ?? "",
      "userName": sp.getString(keyMesUserName) ?? "",
      "displayName": sp.getString(keyMesDisplayName) ?? "",
    };
  }
}

// =========【MesConfig结束】=========

// ===================== 声音/震动设置（持久化） =====================
class AppSettings {
  static const String keySound = "app_sound_enabled";
  static const String keyVibration = "app_vibration_enabled";

  static Future<bool> getSoundEnabled() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(keySound) ?? true;
  }

  static Future<bool> getVibrationEnabled() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(keyVibration) ?? true;
  }

  static Future<void> setSoundEnabled(bool v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(keySound, v);
  }

  static Future<void> setVibrationEnabled(bool v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(keyVibration, v);
  }
}

/// ㉖v288 扫码成功统一震动（遵守设置页「扫码成功震动」开关）。
/// 背景（用户实锤）：设置开了扫码震动，但【领料发料】和【直调扫码】成功时不震——
///   根因是这两页的成功路径从未写震动：直调页整页无 Vibration 调用；领料页仅"扫重"异常有长震、
///   发料成功无反馈。采集页(_scanSuccessAction)/出库页(_feedback)各自实现了成功震动=正常。
/// 统一收敛到本 helper，四页成功反馈同口径：开关关→不震；无马达→不震；异常静默不阻断扫码流。
Future<void> scanSuccessBuzz() async {
  try {
    if (await AppSettings.getVibrationEnabled()) {
      if ((await Vibration.hasVibrator()) ?? false) {
        await Vibration.vibrate(duration: 80);
      }
    }
  } catch (_) {}
}

// ===================== Isar数据库模型 =====================

@collection
class ScanRecord {
  Id id = Isar.autoIncrement;
  DateTime scanTime;
  int workType; //0=AGV站台模式，1=人工地面摆放模式
  String? stationNo; //【修改：由int?改为String，存储NB02-CK-05这类编码】

  String? groundLocation; //地面货位A1‑D18，仅模式1使用
  String goodsCode;
  String? containerType; // 新增这一行！用来存容器类型
  String remark;
  String batchId;
  bool isCancel = false; //标记：true=人工作废，保留原始数据，仅业务失效，不可用于站台占用校验
  //=====新增MES字段，只加这3行=====
  String? mesPartNo; //零件号 PartCode
  double? mesQty; //数量 QTY
  String? mesCreateTime; //MES DATETIME_CREATED
  ScanRecord({
    required this.scanTime,
    required this.workType,
    this.stationNo,
    this.groundLocation,
    required this.goodsCode,
    required this.remark,
    required this.batchId,
    this.isCancel = false,
    this.containerType, // 新增
// =========【BUG在这里！！】=========
    // 你构造函数写了 mesProduceDate，但类里面字段名字是 mesCreateTime，名字不一致！
    this.mesPartNo,
    this.mesQty,
    this.mesCreateTime, //把原来的 mesProduceDate 改成 mesCreateTime
  });
}

@collection
class BatchInfo {
  Id id = Isar.autoIncrement;
  String batchId;
  String createTime;
  List<String> usedStation = []; //【修改：由List<int>改为List<String>，存储站台编码】
  //====本次新增字段====
  String batchRemark = "";
  bool isArchived = false;
  int taskKind = 0; //0=采集批次，1=盘点任务（盘点独立于采集批次体系展示）
  //====盘点任务元数据（taskKind==1 时有效）====
  String invBookKey = ""; //绑定的账面基准 fileKey
  String invLocKey = ""; //绑定的货位基准 fileKey
  bool blindMode = true; //盲盘：现场不显示账面数量对照
  List<String> invScope = []; //循环盘点范围：货架前缀列表（如 MB02-A-01），空=全盘
  //====㉖v174 点名盘点（货架盘点指定零件号/标签号/货位）====
  // 用户诉求：不只按货架圈一大片，还要"就盘这几个零件号/这几张标签/这几个货位"，
  //   并给出【应扫清单 vs 实扫】→ 没扫到的即"未盘到"（疑似缺失/串位/账外），当场可见。
  // 设计：三种输入最终统一展开成 invPickCodes（应扫标签号清单），扫描判定只需比对一份清单；
  //   invPickRaw 存用户原始输入（零件号/货位/标签混排，可回显编辑）；invMissJson 结束任务时
  //   回写未盘到明细（报表与 CSV 直接用，不重算——账本在盘点期间可能变动）。
  int invPickMode = 0; //0=范围盘（原逻辑，空值兼容全部旧任务）1=点名盘
  String invPickRaw = ""; //原始输入（每行一个：零件号 / 完整货位 / 标签号）
  List<String> invPickCodes = []; //展开后的应扫标签号清单（大写，去重）
  List<String> invPickShelf = []; //㉖v174c 应扫清单中属 AGV 货架(NB02)的框：整合走"盲区抽盘"双腿搬运通道
  // ㉖v181 货架标准动线：1=货架范围盘（勾选细化到层格位，NB02 框经 AGV 拉架到台站核对→
  // 钉死归位，人不去货架前；地面 NB03/来料 NB04 与点名盘不受影响）。默认 0=旧任务原行为。
  int invAgvMode = 0;
  int invPickBoxes = 0; // ㉖v301 应扫清单的【物理框数】（整托多标签=1框，boxKey 去重）。旧任务=0，显示处回退按标签数
  int invPickShelfBoxes = 0; // ㉖v301 其中 AGV 货架框的物理框数（AGV 弹窗/工单入口显示用）
  String invMissJson = ""; //结束后回写：未盘到清单 JSON [{c,p,l,st}]
  BatchInfo({
    required this.batchId,
    required this.createTime,
    this.batchRemark = "",
    this.isArchived = false,
    this.taskKind = 0,
    this.invBookKey = "",
    this.invLocKey = "",
    this.blindMode = true,
    this.invScope = const [],
    this.invPickMode = 0,
    this.invPickRaw = "",
    this.invPickCodes = const [],
    this.invPickShelf = const [],
    this.invAgvMode = 0,
    this.invPickBoxes = 0,
    this.invPickShelfBoxes = 0,
    this.invMissJson = "",
  });
}

// ===================== 全局Isar实例 =====================
@collection
class RecordExtra {
  Id id = Isar.autoIncrement;
  @Index(unique: true)
  String goodsCode; // 关联 ScanRecord.goodsCode（货码唯一）
  String palletId = ""; // 托号，空串=非整托记录
  String mesItemName = ""; // 物料描述（MES返回名称字段）
  String mesMitem = ""; // ㉖v98c 物料号（MES返回MITEM_CODE；Isar加字段自动迁移，老记录默认空串）
  String mesLotNo = ""; // 批次（MES返回LOT_NO）
  String operator = ""; // 采集操作人（登录账号姓名，库存入库流水用）
  RecordExtra({
    required this.goodsCode,
    this.palletId = "",
    this.mesItemName = "",
    this.mesMitem = "",
    this.mesLotNo = "",
    this.operator = "",
  });
}
// ===================== 盘点·基准CSV解析 =====================

/// 解析一行CSV（支持双引号包裹、"" 转义、字段内含逗号）
List<String> _parseCsvLine(String line) {
  final out = <String>[];
  final cur = StringBuffer();
  bool inQuote = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (inQuote) {
      if (ch == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          cur.write('"');
          i++;
        } else {
          inQuote = false;
        }
      } else {
        cur.write(ch);
      }
    } else {
      if (ch == '"') {
        inQuote = true;
      } else if (ch == ',') {
        out.add(cur.toString().trim());
        cur.clear();
      } else {
        cur.write(ch);
      }
    }
  }
  out.add(cur.toString().trim());
  return out;
}

/// 列名匹配：在表头里找候选关键字（先精确包含，再模糊），返回列下标或-1
int _findCol(List<String> header, List<String> keys) {
  for (var k = 0; k < header.length; k++) {
    final h = header[k].replaceAll(RegExp(r"\s"), "");
    for (final key in keys) {
      if (h == key) return k;
    }
  }
  for (var k = 0; k < header.length; k++) {
    final h = header[k].replaceAll(RegExp(r"\s"), "");
    for (final key in keys) {
      if (h.contains(key)) return k;
    }
  }
  return -1;
}

/// 数量解析：容忍 "1,234.00"、"60"、空、"-"
double _parseQtyCell(String v) {
  var s = v.replaceAll(RegExp(r"[,\s]"), "").replaceAll("，", "");
  if (s.isEmpty || s == "-" || s == "—" || s == "/") return 0;
  return double.tryParse(s) ?? 0;
}

class BaselineParseResult {
  String kind = "unknown"; //book=账面基准 part=货位基准 unknown=未识别
  final List<BaselineBook> books = [];
  final List<BaselineLoc> locs = [];
  int dirtyRows = 0; //数量非法/关键字段缺失而跳过的行数
  String message = "";
}

/// 解析基准CSV并判定类型。book：零件号+库存类列；part：货位编码+零件号+数量
BaselineParseResult parseBaselineCsv(String rawContent, String fileKey) {
  final res = BaselineParseResult();
  var text = rawContent;
  if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF)
    text = text.substring(1); //去BOM
  text = text.replaceAll("\r\n", "\n").replaceAll("\r", "\n");
  final lines = text.split("\n").where((l) => l.trim().isNotEmpty).toList();
  if (lines.length < 2) {
    res.kind = "unknown";
    res.message = "文件行数不足（需表头+数据行）";
    return res;
  }

  final header = _parseCsvLine(lines.first);
  final colPart = _findCol(header, [
    "零件号",
    "PartCode",
    "零件编号",
    "料号",
    "物料编码",
    "物料号",
    "Part No",
    "partno",
    "零件代码"
  ]);
  final colQty = _findCol(header,
      ["期末库存", "库存数量", "账面数量", "在库数量", "结存数量", "账面库存", "数量", "Qty", "库存"]);
  final colLoc = _findCol(
      header, ["货位编码", "货位", "库位", "库位编码", "货架位", "储位", "Location", "货位号"]);
  final colName =
      _findCol(header, ["物料名称", "零件名称", "品名", "物料描述", "MITEM_NAME", "名称"]);
  final colCode =
      _findCol(header, ["标签号", "货物标签", "货码", "标签", "LabelNo", "条码"]);

  final isLocBase = colLoc >= 0 && colPart >= 0 && colQty >= 0;
  final isBookBase = colPart >= 0 && colQty >= 0;
  if (isLocBase) {
    res.kind = "part";
  } else if (isBookBase) {
    res.kind = "book";
  } else {
    res.kind = "unknown";
    res.message =
        "未识别的基准表头。零件号列:${colPart >= 0 ? "已找到" : "缺失"}、数量列:${colQty >= 0 ? "已找到" : "缺失"}"
        "${colLoc >= 0 ? "、货位列:已找到(但缺零件号或数量列)" : ""}";
    return res;
  }

  final Map<String, BaselineBook> bookMap = {};
  final Map<String, BaselineLoc> locMap = {};
  for (var i = 1; i < lines.length; i++) {
    final cols = _parseCsvLine(lines[i]);
    String cell(int idx) => (idx >= 0 && idx < cols.length) ? cols[idx] : "";
    final part = cell(colPart);
    if (part.isEmpty) continue; //空零件号行直接忽略（多为小计/空行）
    final qty = _parseQtyCell(cell(colQty));
    if (res.kind == "book") {
      if (bookMap.containsKey(part)) {
        bookMap[part]!.bookQty += qty;
      } else {
        bookMap[part] = BaselineBook(
            fileKey: fileKey,
            partNo: part,
            itemName: cell(colName),
            bookQty: qty);
      }
    } else {
      final loc = cell(colLoc);
      if (loc.isEmpty) {
        res.dirtyRows++;
        continue;
      }
      final key = "$loc|$part";
      if (locMap.containsKey(key)) {
        final old = locMap[key]!;
        old.qty += qty;
        final gc = cell(colCode);
        if (gc.isNotEmpty && old.goodsCode.isEmpty) old.goodsCode = gc;
      } else {
        locMap[key] = BaselineLoc(
            fileKey: fileKey,
            locCode: loc,
            partNo: part,
            qty: qty,
            goodsCode: cell(colCode));
      }
    }
  }
  res.books.addAll(bookMap.values);
  res.locs.addAll(locMap.values);
  if (res.kind == "book" && res.books.isEmpty) {
    res.kind = "unknown";
    res.message = "表头可识别，但未解析到任何含零件号的数据行";
  }
  if (res.kind == "part" && res.locs.isEmpty) {
    res.kind = "unknown";
    res.message = "表头可识别，但未解析到任何含货位+零件号的数据行";
  }
  return res;
}

// ===================== 盘点·判定与差异计算 =====================

/// 单码判定结果（对应 InventoryScan.flag）
class InvJudge {
  final int flag;
  final String msg;
  final String level; //green/orange/yellow/red/purple
  const InvJudge(this.flag, this.level, this.msg);
}

/// 状态机判定（按优先级短路）。调用方需已完成重复码检测。
/// locBookQty: 该货位该零件的台账数量；scannedQtyInLoc: 本任务该货位该零件已扫合计（含本次）
InvJudge judgeInventory({
  required bool partInBook,
  required bool partInLoc,
  required double scannedQtyInLoc,
  required double locBookQty,
}) {
  if (!partInBook) {
    return const InvJudge(3, "red", "账外物料：该零件号账面基准中不存在");
  }
  if (!partInLoc) {
    return const InvJudge(4, "yellow", "串位提示：该货位台账无此零件，仍已记录");
  }
  if (locBookQty > 0 && scannedQtyInLoc > locBookQty) {
    return const InvJudge(5, "yellow", "超量：本货位该零件实扫已超台账数量");
  }
  return const InvJudge(0, "green", "正常");
}

/// 账面基准（零件号级）：来源=基础数据表导出CSV，fileKey=基准文件标识（文件名+mtime）
@collection
class BaselineBook {
  Id id = Isar.autoIncrement;
  String fileKey;
  @Index(unique: true)
  String partNo;
  String itemName = "";
  double bookQty = 0; //期末库存
  BaselineBook(
      {required this.fileKey,
      required this.partNo,
      this.itemName = "",
      this.bookQty = 0});
}

/// 货位基准（货位×零件级）：来源=二楼货架列表导出CSV
@collection
class BaselineLoc {
  Id id = Isar.autoIncrement;
  String fileKey;
  @Index()
  String locCode; //货位编码 NB02-A-01-1F
  @Index()
  String partNo;
  double qty = 0;
  String goodsCode = ""; //台账预登记货码（可空，仅参考，不做拦截）
  BaselineLoc(
      {required this.fileKey,
      required this.locCode,
      required this.partNo,
      this.qty = 0,
      this.goodsCode = ""});
}

/// 盘点扫描流水：一次盘点任务内每扫一码一行，独立于 ScanRecord，不污染采集数据
@collection
class InventoryScan {
  Id id = Isar.autoIncrement;
  @Index()
  String taskId; //盘点任务号（=BatchInfo.batchId，前缀INV）
  @Index()
  String goodsCode; //实扫货码
  String locCode = ""; //扫码时绑定的盘点货位
  DateTime scanTime;
  String partNo = ""; //MES反查
  String itemName = "";
  String lotNo = ""; //MES LOT_NO
  double qty = 0; //MES QTY
  int flag = 0; //判定：0正常 1重复 2MES无码 3账外料 4串位 5超量 6批次不符(挂起)
  String remark = "";
  InventoryScan(
      {required this.taskId,
      required this.goodsCode,
      required this.scanTime,
      this.locCode = ""});
}

// ===================== 全局Isar实例 =====================
late Isar _globalIsar;

// ===== ㉖v52 采集批次·全链路聚合（借鉴网页端批次详情，一次查询出全部派生指标）=====
// 一次批量读 scanRecords + recordExtras + shelfPlacements + outboundOrders，按框口径派生：
// 有效/作废、零件数、框数、件数合计、整托组数、在架数、已出库数、MES缺失数、容器分布、托明细。
class BatchAgg {
  final List<ScanRecord> records;
  final Map<String, RecordExtra> extraMap;
  final Map<String, String> locMap; // 标签→账本当前货位（在架）
  final Set<String> outCodes; // 已出库标签（出库台账∪领料已发缓存由调用方并入）
  int valid = 0,
      cancelled = 0,
      boxes = 0,
      pallets = 0,
      onShelf = 0,
      shipped = 0,
      noMes = 0;
  double qtySum = 0;
  final Set<String> partNos = {};
  final Map<String, int> containerDist = {};
  // 托明细：pid → {partNo, itemName, boxes, qty, codes, loc}
  final List<Map<String, dynamic>> palletRows = [];
  BatchAgg(this.records, this.extraMap, this.locMap, this.outCodes);
}

/// 核心派生：records 就地排序后一次遍历出全部指标。
/// 框口径与库存模块 computeStock 完全同源：托号优先 → 采集位+零件号 → 单码；同键合并计 1 框。
/// 在架/已出库按标签粒度计（流水进度视角，与记录卡逐行状态一致）。
BatchAgg _aggOf(List<ScanRecord> records, Map<String, RecordExtra> extraMap,
    Map<String, String> locMap, Set<String> outCodes) {
  records.sort((a, b) => a.scanTime.compareTo(b.scanTime));
  final agg = BatchAgg(records, extraMap, locMap, outCodes);
  final boxGroups = <String, List<ScanRecord>>{}; // 框键 → 标签（合并后 1 键 = 1 框）
  final byPallet =
      <String, Map<String, List<ScanRecord>>>{}; // 托 → 零件 → 标签（汇总行）
  for (final r in records) {
    final gc = r.goodsCode.toUpperCase();
    if (r.isCancel) {
      agg.cancelled++;
      continue;
    }
    agg.valid++;
    final pn = (r.mesPartNo ?? "").trim();
    if (pn.isEmpty) {
      agg.noMes++;
    } else {
      agg.partNos.add(pn);
      agg.qtySum += r.mesQty ?? 0;
    }
    final ct = (r.containerType ?? "").trim();
    if (ct.isNotEmpty) agg.containerDist[ct] = (agg.containerDist[ct] ?? 0) + 1;
    agg._slot(gc); // 标签粒度：在架 / 已出库
    final loc =
        r.workType == 0 ? (r.stationNo ?? "") : (r.groundLocation ?? "");
    final pid = extraMap[gc]?.palletId ?? "";
    final bk = pid.isNotEmpty
        ? "P|$pid"
        : (loc.isNotEmpty && pn.isNotEmpty ? "L|$loc|$pn" : "C|$gc");
    (boxGroups[bk] ??= []).add(r);
    if (pid.isNotEmpty) {
      ((byPallet[pid] ??= {})[pn.isEmpty ? "未知(MES未查到)" : pn] ??= []).add(r);
    }
  }
  agg.boxes = boxGroups.length;
  byPallet.forEach((pid, byPart) {
    agg.pallets++;
    byPart.forEach((pn, rs) {
      final first = rs.first;
      final names = rs
          .map((e) => extraMap[e.goodsCode.toUpperCase()]?.mesItemName ?? "")
          .where((e) => e.isNotEmpty)
          .toSet()
          .join("；");
      agg.palletRows.add({
        "palletId": pid,
        "partNo": pn,
        "itemName": names,
        "n": rs.length, // 托内该零件标签码数（框合并前）
        "qty": rs.fold<double>(0, (s, e) => s + (e.mesQty ?? 0)),
        "codes": rs.map((e) => e.goodsCode).join("；"),
        "loc": locMap[first.goodsCode.toUpperCase()] ??
            (first.stationNo ?? first.groundLocation ?? ""),
      });
    });
  });
  agg.palletRows.sort(
      (a, b) => a["palletId"].toString().compareTo(b["palletId"].toString()));
  return agg;
}

Future<Map<String, RecordExtra>> _extraMapOf(Isar isar) async {
  final extras = await isar.recordExtras.where().findAll();
  return {for (final e in extras) e.goodsCode.toUpperCase(): e};
}

Future<Map<String, String>> _locMapOf(Isar isar) async {
  final ps = await isar.shelfPlacements.where().findAll();
  return {for (final p in ps) p.goodsCode.toUpperCase(): p.loc};
}

Future<Set<String>> _outCodesOf(Isar isar, Set<String>? issuedExtra) async {
  final outCodes = <String>{};
  for (final o in await isar.outboundOrders.where().findAll()) {
    try {
      for (final e in (jsonDecode(o.itemsJson) as List)) {
        outCodes.add(((e as Map)["barcode"]?.toString() ?? "").toUpperCase());
      }
    } catch (_) {}
  }
  if (issuedExtra != null)
    outCodes.addAll(issuedExtra.map((e) => e.toUpperCase()));
  return outCodes;
}

/// 单批次聚合（详情页用）
Future<BatchAgg> computeBatchAgg(Isar isar, String batchId,
    {Set<String>? issuedExtra}) async {
  final records =
      await isar.scanRecords.filter().batchIdEqualTo(batchId).findAll();
  return _aggOf(records, await _extraMapOf(isar), await _locMapOf(isar),
      await _outCodesOf(isar, issuedExtra));
}

/// 多批次聚合（历史页用）：四张表各一次全量读，逐批派生——消除逐卡 N+1 查询
Future<Map<String, BatchAgg>> computeBatchAggAll(
    Isar isar, List<String> batchIds,
    {Set<String>? issuedExtra}) async {
  final out = <String, BatchAgg>{};
  if (batchIds.isEmpty) return out;
  final all = await isar.scanRecords.where().findAll();
  final extraMap = await _extraMapOf(isar);
  final locMap = await _locMapOf(isar);
  final outCodes = await _outCodesOf(isar, issuedExtra);
  final idSet = batchIds.toSet();
  final byBatch = <String, List<ScanRecord>>{};
  for (final r in all) {
    if (idSet.contains(r.batchId)) (byBatch[r.batchId] ??= []).add(r);
  }
  for (final id in batchIds) {
    out[id] = _aggOf(byBatch[id] ?? [], extraMap, locMap, outCodes);
  }
  return out;
}

extension on BatchAgg {
  void _slot(String gc) {
    if (locMap.containsKey(gc)) {
      onShelf++;
    } else if (outCodes.contains(gc)) {
      shipped++;
    }
  }
}

String _fmtBatchQty(double q) =>
    q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(2);

Widget _kpiMini(String v, String t, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
        color: c.withOpacity(.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.withOpacity(.25))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(v,
          style:
              TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: c)),
      Text(t, style: const TextStyle(fontSize: 9.5, color: Colors.black54)),
    ]));

// ===== 整托模式·末段子表：与主表同12列结构，按托聚合一行 =====
// 一行 = 一托×一个零件号：货物标签"; "拼接、MES数量累加、采集时间取该组首码、托号填列；
// 非整托有效记录逐码原样一行（托号留空）。本批次无整托记录时不输出该段。
String _buildPalletAggCsv(
    List<ScanRecord> records, Map<String, RecordExtra> extraMap) {
  String cf(String v) {
    if (v.contains(",") || v.contains("\"") || v.contains("\n"))
      return "\"${v.replaceAll("\"", "\"\"")}\"";
    return v;
  }

  String fq(double q) =>
      q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(2);
  final Map<String, List<ScanRecord>> groups = {}; //插入顺序=首扫时间顺序
  bool hasPallet = false;
  for (final r in records) {
    if (r.isCancel) continue;
    final pid = extraMap[r.goodsCode]?.palletId ?? "";
    if (pid.isEmpty) {
      groups.putIfAbsent("SINGLE|${r.goodsCode}|${r.id}", () => []).add(r);
    } else {
      hasPallet = true;
      final pn =
          (r.mesPartNo?.isNotEmpty ?? false) ? r.mesPartNo! : "未知(MES未查到)";
      groups.putIfAbsent("$pid|$pn", () => []).add(r);
    }
  }
  if (!hasPallet) return "";
  String s = "\n===整托汇总·主表同列版(一行=托+零件号，多码拼接、数量累加)===\n";
  s += "采集时间,作业类型,站台编号,地面货位编码,容器类型,货物标签,备注,记录状态,MES零件号,MES数量,MES生产日期,托号\n";
  for (final entry in groups.entries) {
    final rs = entry.value;
    final first = rs.first;
    final timeStr = first.scanTime.toString().substring(0, 19);
    String st = "", gl = "", container = "", batch = "";
    for (final e in rs) {
      if (st.isEmpty) st = e.stationNo ?? "";
      if (gl.isEmpty) gl = e.groundLocation ?? "";
      if (container.isEmpty) container = e.containerType ?? "";
      if (batch.isEmpty) batch = e.mesCreateTime ?? "";
    }
    final codes = rs.map((e) => e.goodsCode).join("; ");
    final remarks = rs
        .map((e) => e.remark)
        .where((e) => e.trim().isNotEmpty)
        .toSet()
        .join("；");
    final pn = (first.mesPartNo?.isNotEmpty ?? false)
        ? first.mesPartNo!
        : (entry.key.contains("|") && !entry.key.startsWith("SINGLE|")
            ? entry.key.substring(entry.key.indexOf("|") + 1)
            : "");
    final totalQty = rs.fold<double>(0, (sum, e) => sum + (e.mesQty ?? 0));
    final pid = entry.key.startsWith("SINGLE|")
        ? ""
        : entry.key.substring(0, entry.key.indexOf("|"));
    s +=
        "$timeStr,${first.workType},${cf(st)},${cf(gl)},${cf(container)},${cf(codes)},${cf(remarks)},正常,${cf(pn)},${fq(totalQty)},${cf(batch)},${cf(pid)}\n";
  }
  return s;
}

// ===================== MES登录（手动登录与静默重登共用） =====================
/// 阶段1：获取RSA公钥与一次性KeyToken
Future<Map<String, String>?> getValidateKey2(
    String serverIp, String serverPort, String userId, int timeoutSec) async {
  try {
    final baseUrl = "http://$serverIp:$serverPort";
    final uri =
        Uri.parse("$baseUrl/platform/sign/getvalidatekey2?u=$userId&isweb=Y");
    final headers = {
      "Accept": "*/*",
      "Accept-Encoding": "gzip, deflate",
      "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8,en-GB;q=0.7,en-US;q=0.6",
      "User-Agent":
          "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
      "Culture": "zh-CN",
    };
    debugPrint("【阶段1】请求getvalidatekey2：$uri");
    final resp = await http
        .get(uri, headers: headers)
        .timeout(Duration(seconds: timeoutSec));
    debugPrint("【阶段1】接口返回code:${resp.statusCode}");
    if (resp.statusCode == 200) {
      final jsonObj = jsonDecode(resp.body);
      bool success = jsonObj["success"] ?? false;
      if (!success) {
        debugPrint("【阶段1】接口返回失败：${jsonObj["message"]}");
        return null;
      }
      final data = jsonObj["data"];
      String publicKey = data["PublicKey"];
      String keyToken = data["KeyToken"];
      debugPrint("【阶段1】获取公钥成功，KeyToken=$keyToken");
      return {
        "publicKey": publicKey,
        "keyToken": keyToken,
      };
    } else {
      debugPrint("【阶段1】http请求失败，status=${resp.statusCode}");
      return null;
    }
  } catch (e) {
    debugPrint("【阶段1】异常：$e");
    return null;
  }
}

/// 阶段2：公钥PEM→RSA(PKCS#1 v1.5)加密密码，返回Base64密文。失败抛异常（含诊断信息）
String rsaEncryptPassword(String pubPem, String plainPwd) {
  final diag = StringBuffer();
  String hexOf(List<int> b, int n) =>
      b.take(n).map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');
  diag.writeln("【诊断v2】公钥长度=${pubPem.length}");
  diag.writeln(
      "公钥原文(前100字符)=${pubPem.length > 100 ? pubPem.substring(0, 100) : pubPem}");
  try {
    var b64 = pubPem
        .replaceAll(r'\r\n', '')
        .replaceAll(r'\n', '')
        .replaceAll(r'\r', '')
        .replaceAll(RegExp(r'-----[a-zA-Z0-9 ]+-----'), '')
        .replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
    while (b64.length % 4 != 0) {
      b64 = "$b64="; // 补齐服务端可能省略的base64末尾padding
    }
    diag.writeln("清洗后base64长度=${b64.length}");
    var pemBytes = Uint8List.fromList(base64.decode(b64));
    diag.writeln("第一次解码后长度=${pemBytes.length} 前16字节=${hexOf(pemBytes, 16)}");
    // 防双重base64：若解出来仍是PEM文本（首字节0x2D即'-'），剥头后再解码一次
    if (pemBytes.isNotEmpty && pemBytes[0] == 0x2D) {
      final innerText = String.fromCharCodes(pemBytes);
      var innerB64 = innerText
          .replaceAll(RegExp(r'-----[a-zA-Z0-9 ]+-----'), '')
          .replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
      while (innerB64.length % 4 != 0) {
        innerB64 = "$innerB64=";
      }
      pemBytes = Uint8List.fromList(base64.decode(innerB64));
      diag.writeln(
          "检测到双重base64→第二次解码后长度=${pemBytes.length} 前16字节=${hexOf(pemBytes, 16)}");
    }
    // 解析 SubjectPublicKeyInfo: SEQUENCE { AlgorithmIdentifier, BIT STRING }
    final asn1Parser = ASN1Parser(pemBytes);
    final topLevel = asn1Parser.nextObject();
    diag.writeln("顶层类型=${topLevel.runtimeType}");
    if (topLevel is! ASN1Sequence ||
        topLevel.elements == null ||
        topLevel.elements!.length < 2) {
      throw Exception("顶层不是含≥2元素的SEQUENCE，实际类型=${topLevel.runtimeType}");
    }
    final topElements = topLevel.elements!;
    diag.writeln(
        "顶层元素数=${topElements.length} 类型=${topElements.map((x) => x.runtimeType).join(',')}");
    // SPKI第2个元素是BIT STRING：其value字节去掉首字节(unusedbits)才是内层RSAPublicKey
    final ASN1Sequence pubKeySeq;
    if (topElements[1] is ASN1BitString) {
      final bitString = topElements[1] as ASN1BitString;
      final innerDer = Uint8List.fromList(bitString.valueBytes!.sublist(1));
      diag.writeln(
          "走SPKI分支 内层长度=${innerDer.length} 前16字节=${hexOf(innerDer, 16)}");
      pubKeySeq = ASN1Parser(innerDer).nextObject() as ASN1Sequence;
    } else {
      diag.writeln("走裸RSAPublicKey分支");
      pubKeySeq = topLevel; // 兜底：服务端直接返回RSAPublicKey结构
    }
    final pubElements = pubKeySeq.elements;
    if (pubElements == null || pubElements.length < 2) {
      throw Exception("公钥PEM解析失败：公钥序列元素不足");
    }
    diag.writeln(
        "公钥序列元素数=${pubElements.length} 类型=${pubElements.map((x) => x.runtimeType).join(',')}");
    final int1 = pubElements[0] as ASN1Integer;
    final int2 = pubElements[1] as ASN1Integer;
    diag.writeln(
        "元素0位数=${int1.integer?.bitLength} 元素1位数=${int2.integer?.bitLength}");
    // 按数值大小自动识别：模数n是大数，指数e通常是65537
    final BigInt n =
        (int1.integer! > int2.integer!) ? int1.integer! : int2.integer!;
    final BigInt e =
        (int1.integer! > int2.integer!) ? int2.integer! : int1.integer!;
    diag.writeln("最终采用 模数位数=${n.bitLength} 指数=$e");
    debugPrint("【阶段2】模数位数=${n.bitLength} 指数=$e");
    // ⚠️pointycastle的RSAPublicKey构造函数参数顺序是(modulus, exponent)——模数在前！
    final pubKey = RSAPublicKey(n, e);
    // PKCS1-v1_5填充：直接实例化，不依赖注册表别名
    final cipher = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(pubKey));
    // 执行加密并转为 Base64 字符串
    Uint8List dataRaw = Uint8List.fromList(utf8.encode(plainPwd));
    Uint8List encryptedRaw = cipher.process(dataRaw);
    final encryptedPwd = base64.encode(encryptedRaw);
    debugPrint("【阶段2成功】加密完成");
    return encryptedPwd;
  } catch (e, stack) {
    debugPrint("【阶段2 RSA加密异常】$e \n $stack");
    throw Exception("RSA加密失败：$e\n----诊断----\n$diag");
  }
}

/// 三阶段完整登录：返回 token/orgId/userId/userName/displayName/moduleId；失败抛异常（带诊断详情，供手动登录弹窗）
Future<Map<String, String>> mesPerformLogin({
  required String ip,
  required String port,
  required String account,
  required String pwd,
  required int timeoutSec,
}) async {
  // =========阶段1：获取RSA公钥 KeyToken=========
  final validateResult = await getValidateKey2(ip, port, account, timeoutSec);
  if (validateResult == null) {
    throw Exception("阶段1失败：获取公钥接口返回空，请检查账号/服务器地址");
  }
  final String keyToken = validateResult["keyToken"]!;
  // =========阶段2：RSA加密密码=========
  final String encryptedPwd =
      rsaEncryptPassword(validateResult["publicKey"]!, pwd);
  // =========阶段3：提交登录请求，获取token=========
  final String baseUrl = "http://$ip:$port";
  debugPrint("【阶段3】请求登录接口 $baseUrl/platform/sign/signin2");
  final loginResp = await http
      .post(
        Uri.parse("$baseUrl/platform/sign/signin2"),
        headers: {
          "Content-Type": "application/json;charset=utf-8",
          "Accept": "*/*",
          "Accept-Encoding": "gzip, deflate",
          "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8,en-GB;q=0.7,en-US;q=0.6",
          "Culture": "zh-CN",
          "EnterpriseId": "*",
          "X-TZ-Offset": "-480",
          "Referer": "$baseUrl/h5/login.html",
          "Origin": "$baseUrl",
          "User-Agent":
              "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/153.0.0 Safari/537.36 Edg/153.0.0",
        },
        body: jsonEncode([account, encryptedPwd, keyToken]),
      )
      .timeout(Duration(seconds: timeoutSec));
  if (loginResp.statusCode != 200) {
    throw Exception(
        "阶段3失败：登录接口Http状态码${loginResp.statusCode}，返回：${loginResp.body}");
  }
  final loginJson = jsonDecode(loginResp.body);
  if (loginJson["success"] != true) {
    throw Exception("阶段3失败：登录接口success=false，返回内容：${loginResp.body}");
  }
  final dataObj = loginJson["data"];
  if (dataObj is! Map) {
    throw Exception("阶段3失败：返回的data不是对象：${loginResp.body}");
  }
  // ===== token获取：实测鼎捷MES把token放在 signin2 响应头 "token"(小写)，优先取头，再兜底体 =====
  String token = "";
  for (final h in [
    "token",
    "access-token",
    "accesstoken",
    "x-token",
    "x-access-token",
    "authorization"
  ]) {
    final v = loginResp.headers[h];
    if (v != null && v.trim().isNotEmpty) {
      token = v
          .trim()
          .replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), '');
      debugPrint("【阶段3】token来自响应头 $h");
      break;
    }
  }
  if (token.isEmpty) {
    for (final k in [
      "token",
      "Token",
      "access_token",
      "accessToken",
      "AccessToken"
    ]) {
      final v = dataObj[k]?.toString();
      if (v != null && v.isNotEmpty) {
        token = v;
        break;
      }
    }
  }
  if (token.isEmpty) {
    final headerDump =
        loginResp.headers.entries.map((e) => "${e.key}: ${e.value}").join("\n");
    throw Exception("阶段3失败：登录成功但响应体和响应头都没找到token。\n----响应头----\n$headerDump");
  }
  // ===== 用户信息解析：兼容camelCase与服务器实际的snake_case =====
  String pick(List<String> keys) {
    for (final k in keys) {
      final v = dataObj[k]?.toString();
      if (v != null && v.isNotEmpty) return v;
    }
    return "";
  }

  final String userId =
      pick(["userId", "user_id", "UserInfoId", "userinfo_id"]);
  final String userName = pick(["userName", "user_name"]);
  final String displayName = pick(["displayName", "display_name"]);
  String orgId = pick(["orgId", "org_id"]);
  if (orgId.isEmpty && dataObj["organizations"] is List) {
    // 从组织列表取默认组织（is_default=true 或 str_default=Y）
    final orgs = dataObj["organizations"] as List;
    for (final o in orgs) {
      if (o is Map &&
          (o["is_default"] == true || o["str_default"]?.toString() == "Y")) {
        orgId = o["id"]?.toString() ?? "";
        break;
      }
    }
    if (orgId.isEmpty && orgs.first is Map) {
      orgId = (orgs.first as Map)["id"]?.toString() ?? "";
    }
  }
  // 查询接口的 ModuleId 来自登录响应头
  final String loginModuleId = (loginResp.headers["moduleid"] ?? "").trim();
  debugPrint("【阶段3成功】token获取成功 orgId=$orgId ModuleId=$loginModuleId");
  return {
    "token": token,
    "orgId": orgId,
    "userId": userId,
    "userName": userName,
    "displayName": displayName,
    "moduleId": loginModuleId,
  };
}

/// ㉖v266 MES 凭证自动上报（三方库存对账用）：把本机 MES 连接令牌同步给服务器，
/// 让网页控制台「货位账本 → 三方对账」能查 MES/SAP 现有量。
/// 只传 host/port/token/moduleId/orgId——**绝不传账号密码**；失败静默（对账是辅助功能，
/// 不能因它挡住采集主流程）；同一 Token 10 分钟内不重复推（节流防连扫重登刷屏）。
String _mesCredPushed = "";
int _mesCredPushedAt = 0;
Future<bool> mesCredAutoPush({bool force = false}) async {
  try {
    if (!(Auth.user?.role == 'warehouse' || Auth.user?.role == 'admin'))
      return false; // 服务端同口径限权，本机先跳过省一次往返
    final cfg = await MesConfig.getConfig();
    final token = (cfg["token"] ?? "").toString();
    final host = (cfg["host"] ?? "").toString();
    if (token.isEmpty || host.isEmpty) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && token == _mesCredPushed && now - _mesCredPushedAt < 600000)
      return true;
    final r = await AuthApi.mesCredPush({
      "host": host,
      "port": (cfg["port"] ?? "").toString(),
      "token": token,
      "moduleId": (cfg["moduleId"] ?? "").toString(),
      "orgId": (cfg["orgId"] ?? "").toString(),
    }).timeout(const Duration(seconds: 8));
    if (r["ok"] == true) {
      _mesCredPushed = token;
      _mesCredPushedAt = now;
      return true;
    }
    return false;
  } catch (_) {
    return false; // 静默：网络/权限问题不打扰采集
  }
}

/// 静默重登：用已存账号密码重走三阶段登录并刷新token。成功true；任何失败false（不弹窗不抛出）
Future<bool> mesSilentLogin() async {
  try {
    final cfg = await MesConfig.getConfig();
    final ip = cfg["host"].toString().trim();
    final port = cfg["port"].toString().trim();
    final account = cfg["account"].toString().trim();
    final pwd = cfg["pwd"].toString().trim();
    final int timeoutSec = (cfg["timeout"] as int?) ?? 10;
    if (ip.isEmpty || account.isEmpty || pwd.isEmpty) {
      debugPrint("MES静默重登跳过：账号/密码/地址未配置");
      return false;
    }
    final r = await mesPerformLogin(
        ip: ip, port: port, account: account, pwd: pwd, timeoutSec: timeoutSec);
    await MesConfig.saveLoginInfo(
      token: r["token"]!,
      orgId: r["orgId"]!,
      userId: r["userId"]!,
      userName: r["userName"]!,
      displayName: r["displayName"]!,
      moduleId: r["moduleId"]!,
    );
    debugPrint("MES静默重登成功");
    unawaited(mesCredAutoPush()); // ㉖v266 搭车自动上报：重登拿到新 Token 即同步服务器，三方对账不因过期断供
    return true;
  } catch (e) {
    debugPrint("MES静默重登失败：$e");
    return false;
  }
}

// ===================== MES单码查询（采集页/盘点页共用；失效自动静默重登并重试一次） =====================
/// ㉖ 批次口径：以 MES 标签打印时间(DATETIME_CREATED)的日期为准。
/// 例 "2026-10-13T08:56:55" → "2026-10-13"。解析不出则回退 [fallback]（原 LOT_NO），绝不返回空。
/// ㉖v98c Excel序列号防呆：部分标签 LOT_NO 被 MES 侧 Excel 污染成日期序列号（如 46308=2026-10-13），
/// 纯数字5位且落在 36526(2000-01-01)~80000(2119年) 区间自动转回日期；真批次号(4-5位流水)不在此区间不受影响。
String lotFromPrintDate(String printTime, String fallback) {
  final s = printTime.trim();
  final p = (int n) => n.toString().padLeft(2, '0');
  final m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(s);
  if (m != null)
    return '${m.group(1)}-${p(int.parse(m.group(2)!))}-${p(int.parse(m.group(3)!))}';
  if (s.isNotEmpty) {
    final dt = DateTime.tryParse(s);
    if (dt != null) return '${dt.year}-${p(dt.month)}-${p(dt.day)}';
  }
  final fb = fallback.trim();
  final em = RegExp(r'^(\d{5})$').firstMatch(fb);
  if (em != null) {
    final n = int.parse(em.group(1)!);
    if (n >= 36526 && n <= 80000) {
      final d = DateTime.utc(1899, 12, 30).add(Duration(days: n));
      return '${d.year}-${p(d.month)}-${p(d.day)}';
    }
  }
  return fallback;
}

/// 返回：成功 {ok:true, partNo, qty, createTime, itemName, lotNo[, relogin:true 表示本次经历了自动重登]}
///      失败 {ok:false, msg}；Token失效 msg 以"MES登录已失效"开头。
Future<Map<String, dynamic>> mesQueryLabel(String labelNo) async {
  var result = await _mesQueryOnce(labelNo);
  final String failMsg = result["msg"]?.toString() ?? "";
  final bool needRelogin = result["ok"] != true &&
      (failMsg.startsWith("MES登录已失效") || failMsg.startsWith("MES Token为空"));
  if (needRelogin) {
    debugPrint("MES查询失效，尝试静默重登…");
    final bool relogged = await mesSilentLogin();
    if (relogged) {
      result = await _mesQueryOnce(labelNo);
      if (result["ok"] == true) {
        result["relogin"] = true;
      }
    }
  }
  return result;
}

/// 单次查询（不含重登逻辑）
Future<Map<String, dynamic>> _mesQueryOnce(String labelNo) async {
  try {
    final mesCfg = await MesConfig.getConfig();
    String baseUrl = "http://${mesCfg["host"]}:${mesCfg["port"]}";
    String token = mesCfg["token"];
    if (token.isEmpty) return {'ok': false, 'msg': 'MES Token为空，请到设置页登录MES'};
    final uri = Uri.parse("$baseUrl/api/station/label/GetLableList")
        .replace(queryParameters: {
      "start": "0",
      "length": "20",
      "mitemCode": "",
      "mitemName": "",
      "warehouseCode": "",
      "baseCode": "",
      "baseName": "",
      "districtCode": "",
      "locCode": "",
      "supplierCode": "",
      "lotNo": "",
      "labelNo": labelNo,
      "status": "",
      "poNo": "",
      "bDate": "",
      "eDate": "",
      "warehouse": "",
      "mitemSize": "",
      "supplier": "",
    });
    final httpClient = HttpClient();
    final req = await httpClient.getUrl(uri);
    req.headers.set("Culture", "zh-CN");
    req.headers.set("EnterpriseId", "*");
    String moduleId = (mesCfg["moduleId"] ?? "").toString().trim();
    if (moduleId.isEmpty) moduleId = (await MesConfig.getModuleId()).trim();
    if (moduleId.isEmpty) moduleId = "CE7F61BD526C424996CF6CE00211B86A";
    String orgIdHdr = (mesCfg["orgId"] ?? "").toString().trim();
    if (orgIdHdr.isEmpty) orgIdHdr = (await MesConfig.getOrgId()).trim();
    req.headers.set("ModuleId", moduleId);
    req.headers.set("OrgId", orgIdHdr);
    req.headers.set("ModulePage", "/h5/pages/LABEL/MitemLabelQuery/index.html");
    req.headers.set("X-TZ-Offset", "-480");
    req.headers.set("Token", token);
    req.headers.set("Accept", "*/*");
    req.headers.set("Content-Type", "application/json; charset=utf-8");
    final resp = await req.close();
    final respBody = await resp.transform(utf8.decoder).join();
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      return {
        'ok': false,
        'msg': 'MES登录已失效(HTTP ${resp.statusCode})，自动重登后仍失败，请到设置页重新登录MES'
      };
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(respBody);
    } catch (_) {
      decoded = null;
    }
    if (decoded is! Map<String, dynamic>) {
      return {'ok': false, 'msg': 'MES登录已失效，响应非JSON，自动重登后仍失败，请到设置页重新登录MES'};
    }
    if (decoded["success"] == true && decoded["data"] != null) {
      final rawData = decoded["data"]["data"];
      final List rows =
          rawData is List ? rawData : (rawData is Map ? [rawData] : const []);
      if (rows.isEmpty)
        return {
          'ok': false,
          'found': false, // ㉖v69 明确"查无此码"（区别于网络/登录失败），采集/盘点据此禁止录入
          'msg':
              'MES查询结果为空(recordsTotal=${decoded["data"]["recordsTotal"]})，OrgId=$orgIdHdr ModuleId=$moduleId，请确认该货码在MES中有在库标签且组织范围正确'
        };
      final row = rows.first as Map;
      final String _ct = row["DATETIME_CREATED"]?.toString() ?? '';
      return {
        'ok': true,
        'partNo': (row["PartCode"] ?? row["MITEM_CODE"])?.toString() ?? '',
        'mitemCode': (row["MITEM_CODE"] ?? '')
            .toString(), // ㉖v98c 物料号：此前查完即丢，现随流水上收+字典沉淀
        'qty': (row["QTY"] as num?)?.toDouble() ?? 0,
        'createTime': _ct,
        'itemName':
            (row["MITEM_NAME"] ?? row["MitemName"] ?? row["mitemName"] ?? "")
                .toString(),
        // ㉖ 批次口径（用户拍板）：以 MES 标签打印日期为准（2026-10-13T08:56:55 → 2026-10-13）；
        // 打印时间缺失或不可解析时回退原 LOT_NO，绝不返回空。
        'lotNo': lotFromPrintDate(
            _ct, (row["LOT_NO"] ?? row["lotNo"] ?? "").toString()),
      };
    }
    final String msg = decoded["message"]?.toString() ?? '';
    final bool auth = RegExp(
            r"token|session|unauthor|forbidden|invalid|expire|过期|失效|未授权|未登录|重新登录|登录",
            caseSensitive: false)
        .hasMatch(msg);
    return {
      'ok': false,
      'msg': auth ? 'MES登录已失效：$msg，自动重登后仍失败，请到设置页重新登录MES' : 'MES接口返回异常：$msg'
    };
  } catch (e) {
    return {'ok': false, 'msg': 'MES查询异常：$e'};
  }
}

/// ㉖v69 标签号格式闸（采集录入/盘点共用，用户拍板）：必须 N 开头 + 总长恰好 10 位
/// 返回 null=合法；否则返回给用户看的拒绝原因
String? labelFormatErr(String code) {
  final c = code.trim().toUpperCase();
  if (c.isEmpty) return "标签号为空";
  if (!c.startsWith("N")) return "标签号「$c」不是 N 开头，请核对实物标签";
  if (c.length != 10)
    return "标签号「$c」长度 ${c.length} 位（要求 N+9 位共 10 位），请核对是否漏扫/多扫";
  return null;
}

/// ㉖v120 相机扫码统一入口（采集录入/盘点共用）。旧版两处各写一份"第一帧识别到什么就返回什么"，
/// 现场表现为：误读噪声码也照样提交（随后被格式闸弹窗打回，白闪一次屏）、取景框仅 300×350 难对准、
/// 暗环境无补光、识别成功只有语音无触感。本版四项优化：
/// ① 合法谓词过滤：识别结果先过 valid，不合法的继续扫（不弹窗、不打断），杜绝"误读→弹窗→重开相机"往返
/// ② 全屏取景（高度 72% 屏）+ 连续多码取首个合法，对准即中
/// ③ 手电筒开关（showTorchButton），暗仓库/夜间到货可用
/// ④ 触感反馈：命中合法码重震、误读轻震，操作者无需盯屏判断
/// 注：如需再提速，可在 MobileScanner 加 formats:{BarcodeFormat.code128} 限定码制跳过无关解码器；
/// 因现场码制未经确认，此处不做限定，避免"限定后扫不出"的生产风险。
Future<String?> cameraScanDialog(BuildContext context,
    {required bool Function(String code) valid}) {
  bool done = false;
  String lastBad = ""; // 同一条误读码连续帧只轻震一次，防震感轰炸
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      final sz = MediaQuery.of(ctx).size;
      return AlertDialog(
        insetPadding: EdgeInsets.zero,
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: sz.width,
          height: sz.height * 0.72,
          child: Stack(
            fit: StackFit.expand,
            children: [
              MobileScanner(
                // 注：手电筒需 MobileScannerController.toggleTorch() 自建按钮，
                // 因本机无法构建验证 mobile_scanner 3.5.1 参数签名，本版不加，防编译失败
                onDetect: (capture) {
                  if (done) return;
                  for (final b in capture.barcodes) {
                    final raw = b.rawValue?.trim();
                    if (raw == null || raw.isEmpty) continue;
                    if (!valid(raw)) {
                      if (raw != lastBad) {
                        lastBad = raw;
                        HapticFeedback.lightImpact();
                      } // 误读：轻震一次，继续对准
                      continue;
                    }
                    done = true;
                    HapticFeedback.heavyImpact(); // 命中：重震即反馈
                    Navigator.pop(ctx, raw);
                    return;
                  }
                },
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black54,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: const Text("对准货物标签条码 · 暗处点右上手电筒",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 12.5)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("关闭"))
        ],
      );
    },
  );
}

// ===================== 盘点·任务/基准/差异服务 =====================
/// 盘点基准文件目录（与网页上传的 baseline/ 同目录）
Future<Directory> _inventoryBaselineDir() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory('${docs.path}/baseline');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// 列出 baseline 目录下可用作基准的 CSV/TXT（按修改时间倒序）
Future<List<Map<String, dynamic>>> listBaselineFiles() async {
  final dir = await _inventoryBaselineDir();
  final files = dir.listSync().whereType<File>().where((f) {
    final n = f.path.toLowerCase();
    return n.endsWith('.csv') || n.endsWith('.txt');
  }).toList()
    ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
  return files.map((f) {
    final st = f.statSync();
    final name = f.uri.pathSegments.last;
    final key = '$name@${st.modified.millisecondsSinceEpoch}';
    return {
      'name': name,
      'path': f.path,
      'fileKey': key,
      'size': st.size,
      'mtime': st.modified.toIso8601String()
    };
  }).toList();
}

/// 把某个基准文件解析入库（同名 fileKey 覆盖式重导：先删该 kind 旧数据再写）。
/// kind: book=账面基准 / part=货位基准
Future<BaselineParseResult> importBaselineFile(
    String path, String fileKey, String kind) async {
  final raw = await File(path).readAsString(encoding: utf8);
  final res = parseBaselineCsv(raw, fileKey);
  if (res.kind == "unknown") return res;
  await _globalIsar.writeTxn(() async {
    if (res.kind == "book") {
      await _globalIsar.baselineBooks.where().deleteAll();
      await _globalIsar.baselineBooks.putAll(res.books);
    } else {
      await _globalIsar.baselineLocs.where().deleteAll();
      await _globalIsar.baselineLocs.putAll(res.locs);
    }
  });
  return res;
}

// ===================== 程序入口 =====================
void main() async {
  // ㉖v327 根 zone 兜底：platformDispatcher.onError 接线之前的初始化段（Isar/语音预热等）
  // 一旦抛异步错误旧版无人接收直接崩；zone 兜底先写本地日志再交 Flutter 默认处理，不吞异常
  await runZonedGuarded(() async {
    await _boot();
  }, (e, s) {
    // ㉖v335 音频可恢复错误与 platformDispatcher.onError 同口径归类：旧版 zone 先记一条
    // 「未捕获zone」再交 onError 记一条「音频」=同一错误双报（12-18 现场三条实为一条）
    final es = '$e';
    try {
      LocalLog.err(
          (es.contains('AndroidAudioError') || es.contains('MEDIA_ERROR'))
              ? '音频'
              : '未捕获zone',
          e,
          s);
    } catch (_) {}
    WidgetsBinding.instance.platformDispatcher.onError?.call(e, s);
  });
}

Future<void> _boot() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 错误显形：release下build抛异常不再灰屏，而是红字显示原因，便于现场定位
  ErrorWidget.builder = (FlutterErrorDetails d) => Container(
      color: const Color(0xFFFFEBEE),
      padding: const EdgeInsets.all(12),
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
          child: Text('界面渲染异常：\n${d.exception}',
              style: const TextStyle(color: Color(0xFFB71C1C), fontSize: 12))));
  await Isar.initializeIsarCore(download: true);
  final dir = await getApplicationDocumentsDirectory();
  _globalIsar = await Isar.open(
    [
      ScanRecordSchema,
      BatchInfoSchema,
      RecordExtraSchema,
      BaselineBookSchema,
      BaselineLocSchema,
      InventoryScanSchema,
      OutboundOrderSchema,
      InventoryOpeningSchema,
      ShelfPlacementSchema,
      LabelInfoSchema
    ],
    directory: dir.path,
  );
  await LocalLog.init(dir.path); // 日志先行：否则后续初始化异常无处可记
  LocalLog.pruneOld();
  await VoicePack.crashGuard(); // ⑯上次若崩在语音合成，本次自动禁用离线引擎
  await NotifyService.init(); // ⑭通知渠道+TTS预热
  LocalLog.op('启动', 'AGV货位采集器');
  // ⑦全局异常兜底：未捕获异常写审计日志，App 不闪退
  FlutterError.onError = (d) {
    FlutterError.presentError(d);
    LocalLog.err('Flutter', d.exception, d.stack);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (e, s) {
    // ㉖v327 音频底层可恢复错误（MediaPlayer -38 等）单独归类留痕：现场可查但不混进通用「未捕获」刷屏；
    // 调用点守卫+播放串行队列已从源头消掉绝大多数，此处只兜插件内部事件流的漏网
    final es = '$e';
    LocalLog.err(
        (es.contains('AndroidAudioError') || es.contains('MEDIA_ERROR'))
            ? '音频'
            : '未捕获',
        e,
        s);
    return true;
  };
  try {
    final sp = await SharedPreferences.getInstance();
    kFontScaleN.value = kFontScaleOf(sp.getString("pd_font") ?? "std");
    kAutoFocus = sp.getBool("pd_focus") ?? true;
  } catch (_) {}
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _globalNavigatorKey,
      title: "AGV货位采集器",
      theme: ThemeData(primarySwatch: Colors.blue),
      builder: (ctx, child) => ValueListenableBuilder<double>(
          valueListenable: kFontScaleN,
          child: child, // 修复：漏传 child 致 builder 的 ch 恒 null，ch! 必炸(真机全屏红)
          builder: (c2, v, ch) => MediaQuery(
              data:
                  MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(v)),
              child: ch!)),
      home: const AuthGate(), //登录门禁：无有效会话显示登录页
      debugShowCheckedModeBanner: false,
    );
  }
}

class MainPage extends StatefulWidget {
  const MainPage({super.key});
  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage>
    with SingleTickerProviderStateMixin {
  late Isar _isar;
  String? _currentBatchId;
  int _workType = 0; //0 AGV站台，1人工地面，2来料区登记（㉖v120 需 receiving_reg 角色开关）
  int? _recvOn; // ㉖v120b 服务器来料区启用开关探测（locs?recv=1 顺带下发；null=未探到/旧版服务器，不改变行为）
  bool _recvOffFlag =
      false; // ㉖v120b nb01AutoSlot 判定"未启用"置位，保存链据此中止并提示（与"区满/离线"区分）
  bool _retMode =
      false; // ㉖v122 生产退库勾选：保存链查重带 ret=1（豁免 everOut 复用拦+来料区源头闸）；仅单次生效，保存成功即自动清除——防忘关把普通新料当退料放行
  bool _reShelfMode =
      false; // ㉖v198 重新上架勾选（仅 AGV 站台模式）：框被人工搬到 CK 站台后要由 AGV 重新上货架，服务器豁免"已在库"拦 + 预占改分新货架格（旧位在地面时不再回吐）；同样单次生效
  String? _selectedStation; //【修改：存储编码 NB02-CK-05】
  String? _lastScanStation; // ㉖ 扫码保存后站台即清，留作手动「提交任务」回退
  String? _lastScanContainer; // ㉖ 容器类型同左
  String? _selectedGroundLoc;
  String? _containerType;
  // ㉖ 容器类型可配置：默认5项兜底，登录后从服务器拉取覆盖
  final List<Map<String, String>> _containers = [
    {"db": "1800*1200_2", "show": "1.8米铁框"},
    {"db": "1600*1100", "show": "1.6米铁框"},
    {"db": "2.4米铁框", "show": "2.4米铁框"},
    {"db": "华强铁框", "show": "华强铁框"},
    {"db": "托盘", "show": "托盘"},
  ];
  // ㉖v173 容器类型列表是否真来自服务器（11-12 14:49 事故防线）：
  // 取数失败时 _containers 会静默留在上面内置默认5项，当事人无从分辨，点保存就整表覆盖掉服务器上的真实清单。
  // 该标记为 false 时，容器类型管理弹窗显示红条警告并禁用保存。
  bool _containersLive = false;
  int _containersLoadedAt = 0; // 最近一次成功拉取时刻（>10分钟视为过期，编辑前需重新拉取）
  final TextEditingController _ledgerLocCtrl =
      TextEditingController(); //采集页顺手登记：货位账本编码（选填）
  Timer? _ledgerSyncTimer; //账本同步防抖：连扫攒一批再全量推
  String _autoCallTip = ""; // ㉒自动叫车结果状态条（常驻，防SnackBar被"采集保存成功"顶掉）
  String _autoCallCode = ""; // ㉖v69 提示条对应的货物标签号：队列刷新时校验任务是否还活着，没了就自动撤提示
  // ㉖v153 叫车失败独立常驻红条：账本已记"在架"但叫车未成功=货实际还在站台（11-11 N26K100170/N26K110142：
  // 入账后叫车请求未达服务器，账面全绿、货在台上压半小时无人知）。独立于 _autoCallTip——普通 tip 会被下一框
  // 的叫车结果顶掉，丢单提示必须持续到「该框任务真的出现」或人工确认，否则又回到无声丢单。
  String _callFailTip = ""; // 空=无失败；非空=红条常驻显示内容
  String _callFailCode = ""; // 失败框标签号：队列刷新见该码已入队（人工重叫/手动提交成功）即自动撤销
  // ㉖ 采集页 AGV 队列：本账号活跃任务计数与明细（叫车结果/在途位置可见，与领料页同交互）
  List<Map> _myQueue = [];
  Map<String, int> _myQueueCnt = {};
  String _queueMode = "dry";
  Timer? _myQueueTimer;
  Timer? _diagPulseTimer; // ㉖v199d 诊断心跳60秒（独立于账本推送，消失=APP被杀/断网）

  final TextEditingController _goodsInputCtrl = TextEditingController();
  final TextEditingController _remarkInputCtrl = TextEditingController();
  final FocusNode _goodsFocusNode = FocusNode(); //【新增】货码输入框焦点控制器
// 滚动控制器
  final ScrollController _mainScrollCtrl = ScrollController();
// GlobalKey 用于定位三个区域
  final GlobalKey _keyContainerArea = GlobalKey();
  final GlobalKey _keyLocationArea = GlobalKey();
  final GlobalKey _keyScanInputArea = GlobalKey();

  /// 滚动到指定GlobalKey组件
  Future<void> _scrollToKey(GlobalKey key) async {
    final ctx = key.currentContext;
    if (ctx == null) return;
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 350),
      alignment: 0.15, // 目标区域在视口偏上一点，方便查看
    );
  }

  //【修改区域列表，A~H】
  final List<String> _locGroup = ["A", "B", "C", "D", "E", "F", "G", "H"];
  String _curLocGroup = "A";
  //【修改标签列表，匹配截图标签】
  final List<String> _quickRemarkTags = ["设变件", "验证件", "海外版"];
  final List<String> _extraTags = ["易碎轻放", "优先入库", "需拍照留存"];
  // =========改动2‑1：单选变量替换为集合，支持多选标签=========
  final Set<String> _selectedTags = {};
  List<ScanRecord> _recordList = [];
  bool _isSaving = false;
  //====【布局改动新增变量：统计、折叠面板、Tab控制器】====
  int _normalCount = 0;
  int _cancelCount = 0;
  bool _recordPanelExpanded = false;
  late TabController _tabController;
  bool _showCollect = true,
      _showInv = true,
      _showDirect = true,
      _showReq = true,
      _showAgv = true,
      _showInsp = false; // 角色化Tab可见性（㉖④ 检验模式按 inspect_mode 权限）
  List<String> _tabKeys = const [];
  List<String> _selectedBatchIds = [];
  // ㉖v52 历史批次页：搜索/筛选/展开状态 + 聚合结果缓存（数据变更后置空重拉）
  String _histQ = "", _histF = "";
  bool _histExpand = false;
  Future<Map<String, dynamic>>? _histFut;
  void _histInvalidate() => _histFut = null;
  Future<Map<String, dynamic>> _loadBatchAgg() {
    return _histFut ??= () async {
      final batches = await _isar.batchInfos.where().findAll();
      final ids =
          batches.where((b) => b.taskKind == 0).map((b) => b.batchId).toList();
      final issued = await RequisitionCache.loadIssued();
      final agg = await computeBatchAggAll(_isar, ids, issuedExtra: issued);
      return {"batches": batches, "agg": agg};
    }();
  }

  // ===== 整托合并模式状态 =====
  bool _palletMode = false; //整托开关
  String? _currentPalletId; //当前托号（首码自动创建）
  List<Map<String, dynamic>> _palletSummary =
      []; //本托汇总 [{partNo,itemName,boxes,qty}]
  int _palletTotalBoxes = 0; //本托已扫框数
  String _fmtQty(double q) =>
      q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(2);

  HttpServer? _webServer;
  bool _webServiceRunning = false;
  String? _localIpAddress;
  static const int _webPort = 8090;
  Timer? _notifTimer; //领料通知轮询
  @override
  void initState() {
    super.initState();
    _isar = _globalIsar;
    //初始化Tab控制器：按角色动态生成（物料员只见库存/领料/AGV，仓管全量）
    final role = Auth.user?.role ?? "";
    final wh = role == 'warehouse' || role == 'admin';
    _showCollect = Auth.can("collect");
    _showInv = Auth.can("inventory");
    _showDirect = Auth.can("direct_transfer");
    _showReq = wh || Auth.can("requisition") || Auth.can("receive_confirm");
    _showAgv = wh || Auth.can("agv_monitor");
    _showInsp = Auth.can("inspect_mode");
    _tabKeys = [
      if (_showCollect) 'collect',
      if (_showCollect) 'history',
      if (_showInv) 'inv',
      if (_showDirect) 'direct',
      'stock',
      if (_showReq) 'req',
      if (_showAgv) 'agv',
      if (_showInsp) 'insp'
    ];
    _tabController = TabController(length: _tabKeys.length, vsync: this);
    _tabController.addListener(_onTabSettled); // ㉖v53 页签驻留计时
    TabCustom.enter(_tabKeys.first); // ㉖v53 起始页开始计时
    TabCustom.restore().then((_) => _applyCustomTabs()); // ㉖v53 应用自定义顺序/显隐
    kNotifTap.addListener(_onNotifTap); // ⑭点系统通知直达领料页
    kDashNav.addListener(_onDashNav); // ㉖v289 数据驾驶舱点击下钻：切到目标页签
    _startNotifPolling();
    _probeReceivingOn().then(
        (_) => _restoreWorkMode()); // ②先探来料区启用开关再恢复工作模式（㉖v120b 时序保证：关闭态不恢复来料档）
    gSlotsRestore(); // ㉖v122 启动即恢复持久化的地面格数覆盖（旧版纯内存，重启后 picker 读到缺省 12 格）
    _loadContainers(); // ㉖ 容器类型从服务器拉取（新增框型免发版）
    _applyDefaultPallet(); // 第3档 按偏好预填默认框型（减少每托重复点选）
    // ㉖ 我的AGV任务：进页拉一次 + 叫车成功广播即时刷 + 30秒轮询跟进排队→在途→到站
    _loadMyQueue();
    kAgvQueueTick.addListener(_loadMyQueue);
    _myQueueTimer =
        Timer.periodic(const Duration(seconds: 30), (_) => _loadMyQueue());
    // ㉖v199d 诊断心跳：60秒独立通道（与账本推送成败解耦——心跳消失=APP被杀/断网，
    // 服务器 diagWhyFor/未上账告警 由此直给根因，不再靠人截图诊断页）
    unawaited(diagPulseNow());
    _diagPulseTimer = Timer.periodic(
        const Duration(seconds: 60), (_) => unawaited(diagPulseNow()));
    // ㉖v283 自愈门禁：5秒探活服务端 boot 就绪状态机，自愈/失联期间全屏锁禁一切录入提交
    SelfHealGate.start();
    kSelfHealUnlocked.addListener(_onSelfHealUnlocked);
    // ㉖v291 消息推送中心：登录配置已在 _bootstrap 的 me 里下发，进主页即尝试连 SSE；
    // 心跳(me)发现配置变化 → kPushCfgChanged → 重连。连不上/开关关=30秒轮询兜底（_notifTimer 照常）
    kPushCfgChanged.addListener(_onPushCfgChanged);
    unawaited(_pushConnect());
    PrefsSync.changed.addListener(_onPrefsChanged); // ㉖B14 服务器偏好回写后刷新工作模式
    //【修复BUG：重启后统计为0】原写法 _loadLastBatch 与 _refreshRecord 并发执行，
    //刷新时批次号还没恢复，直接return导致看板0/0/0、记录共0条；改为串行初始化
    _initLoadData();
  }

  // ㉖v53 应用自定义页签顺序/显隐（restore 完成后；无自定义时保持默认零开销）
  Future<void> _applyCustomTabs() async {
    final keys = await TabCustom.resolve();
    if (!mounted ||
        keys.length == _tabKeys.length &&
            keys.every((k) => _tabKeys.contains(k)) &&
            keys.join() == _tabKeys.join()) return;
    final cur = _tabKeys[_tabController.index];
    final old = _tabController;
    final ni = keys.indexOf(cur);
    _tabController = TabController(
        length: keys.length, vsync: this, initialIndex: ni < 0 ? 0 : ni);
    _tabController.addListener(_onTabSettled);
    old.removeListener(_onTabSettled);
    old.dispose();
    setState(() => _tabKeys = keys);
    TabCustom.enter(keys[_tabController.index]);
  }

  // ㉖v53 页签切换落定：结算上一页驻留时长，开始新页计时；顺带 60 秒节流上云
  int _lastTabFlush = 0;
  void _onTabSettled() {
    if (!_tabController.indexIsChanging) {
      // 动画结束才结算，滑过不算
      TabCustom.enter(_tabKeys[_tabController.index]);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastTabFlush > 60000) {
        _lastTabFlush = now;
        TabCustom.flush();
      }
    }
  }

  ///【修复BUG：新增】启动数据加载：先恢复当前批次号，再刷新记录列表与统计
  Future<void> _initLoadData() async {
    await _loadLastBatch(); // 恢复 _currentBatchId（或弹窗新建批次）
    if (!mounted) return;
    if (_currentBatchId == null) return; // 用户取消新建，保持空状态
    await _refreshRecord(); // 加载本批次采集记录
    await _refreshBatchStat(); // 刷新正常/作废统计
    if (_palletMode) await _refreshPalletSummary();
  }

  /// ㉖系统通知点击：按类型精准直达（领料详情/AGV/库存/检验/消息中心）
  void _onNotifTap() {
    final v = kNotifTap.value;
    if (v.isEmpty || !mounted) return;
    kNotifTap.value = "";
    _recountUnread();
    final head = v.split("@").first;
    final kind = head.contains("|") ? head.split("|").first : head;
    final rid = head.contains("|") ? head.split("|").last : "";
    String tab = "req";
    if (kind == "car_alarm" || kind == "transfer_done")
      tab = "agv";
    else if (kind == "watch_in" || kind == "stock_out")
      tab = "inv";
    else if (kind == "inspect")
      tab = "insp";
    else if (kind.isEmpty) {
      _openHub();
      return;
    }
    final i = _tabKeys.indexOf(tab);
    if (i >= 0) {
      _tabController.animateTo(i);
    } else if (_tabKeys.indexOf("req") >= 0)
      _tabController.animateTo(_tabKeys.indexOf("req"));
    if (rid.isNotEmpty && kind.startsWith("req"))
      kReqJump.value = "${rid}@${DateTime.now().millisecondsSinceEpoch}";
  }

  /// ㉖v289 数据驾驶舱点击下钻：驾驶舱 pop 回主页后写 kDashNav，这里切到目标页签。
  /// 目标 tab 键与 _tabKeys 同集（stock/req/agv/insp/collect/inv/direct）；页签被隐藏(角色/自定义)时不跳。
  void _onDashNav() {
    final v = kDashNav.value;
    if (v.isEmpty || !mounted) return;
    kDashNav.value = "";
    final tab = v.split("@").first;
    final i = _tabKeys.indexOf(tab);
    if (i >= 0) _tabController.animateTo(i);
  }

  /// ㉖v283 自愈解锁回调：服务器就绪并放行后，刷新批次与看板数据，
  /// 避免用户对着断网/自愈前的旧界面继续操作（拉权威数据后再放行）。
  void _onSelfHealUnlocked() {
    if (!mounted) return;
    try {
      unawaited(_initLoadData()); // 重拉批次/看板（与 initState 同源，清掉可能过期的行）
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("✅ 系统已恢复，可继续操作"),
            backgroundColor: Color(0xFF2E9E4F),
            duration: Duration(seconds: 3)));
      }
    } catch (_) {}
  }

  /// ㉖v199e 消息中心→主页页签精准直达：本函数只管切页签，"弹掉消息中心/线程页"
  /// 由各自路由自己 pop（三层各弹各的，不靠主页猜 canPop）；
  /// 页签可能被角色权限/自定义隐藏，找不到时明确提示而不是越界崩
  void _openTabFrom(String tab) {
    if (!mounted) return;
    final i = _tabKeys.indexOf(tab);
    if (i >= 0) {
      _tabController.animateTo(i);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("该页签未在你的首页显示（角色权限或已隐藏），请到「其他与系统 → 首页页签」开启"),
          duration: Duration(seconds: 2)));
    }
  }

  Future<void> _openHub() async {
    // ㉖v282 根context兜底（郭彦超PDA-68683崩溃同源修法）：本函数被 SnackBar 延迟按钮回调调用时，
    // 首页 State 可能已 detach，捕获的 context 访问 State.context 即 Null 崩；根 Navigator 恒在，
    // 消息中枢全屏跳转本就挂根更合理。直接点击场景同样有效（根context永远包含当前页）。
    final ctx = _globalNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return; // App 已退→静默放弃，绝不崩
    await Navigator.push(
        ctx,
        MaterialPageRoute(
            builder: (_) => MessageHubPage(
                  onOpenReq: () => _openTabFrom("req"),
                  onOpenAgv: () => _openTabFrom("agv"),
                  onOpenTab: _openTabFrom, // ㉖v199e 线程页按消息类型精准跳页签
                )));
    _recountUnread();
  }

  /// ㉖v50 重算未读：直接用服务端 read 标志的权威计数（只读接口，不消耗已读）
  Future<void> _recountUnread() async {
    try {
      final r = await AuthApi.notificationsUnread();
      if (r["ok"] == true && mounted) {
        kUnreadMsgs.value = (r["unread"] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
  }

  /// 领料通知轮询：每30秒拉一次（㉖v50 只读不消耗），未读消息弹横幅，点击跳领料页
  void _startNotifPolling() {
    _notifTimer?.cancel();
    _notifTimer = Timer.periodic(
        const Duration(seconds: 30), (_) => _pollNotifications());
  }

  int _srvFails = 0; // G1 服务器失联计数：连续10次轮询失败(约5分钟)报警一次，恢复复位
  bool _srvDownWarned = false;
  Set<String> _bannerSeen = {}; // ㉖v50 已弹过横幅的消息 id（接口只读后防重复轰炸）
  final Map<String, String> _bannerDay =
      {}; // ㉖v54 类型→最近弹横幅日：每类每天只打扰一次，后续静默进消息中心
  // ㉖v99 弹通知时刻闸+状态持久化（10/29 现场：昨日16:53创建、已签收的单，PDA 重启后 10:16 又弹"现在"）：
  // 服务器未读列表常驻（read 仅由消息中心清除），而 _bannerSeen/_bannerDay 原为内存态——重启即清零，
  // 首轮轮询把全部历史未读当"本轮新消息"重放轰炸，且"每类每天一次"限流也被重启重置。
  // 修复：①只弹"本次进程启动后产生"的消息（时刻闸，旧未读仍在消息中心可查、角标不丢）
  //      ②seen/day 落 SharedPreferences，跨重启持久，双保险防时钟异常与反复重启重放
  // 复检加固：时刻闸留 2 分钟余量（bootMs 前移）——消息 time 是服务器时钟、bootMs 是本机时钟，
  // PDA 时钟偏快时刚发的新消息不得被误判为"启动前旧消息"而漏弹；漏防的旧消息重弹由持久 seen 兜底
  static final int _bootMs = DateTime.now().millisecondsSinceEpoch - 120000;
  static const String _kBannerSeenSp = 'banner_seen_v99';
  static const String _kBannerDaySp = 'banner_day_v99';
  bool _bannerRestored = false;
  Future<void> _restoreBannerState(SharedPreferences sp) async {
    if (_bannerRestored) return;
    _bannerRestored = true;
    try {
      for (final s in sp.getStringList(_kBannerSeenSp) ?? const <String>[])
        _bannerSeen.add(s);
      for (final s in sp.getStringList(_kBannerDaySp) ?? const <String>[]) {
        final i = s.indexOf('|');
        if (i > 0) _bannerDay[s.substring(0, i)] = s.substring(i + 1);
      }
    } catch (_) {}
  }

  bool _bannerDirty = false; // 复检加固：脏判断——无新收编不重复全量写盘（30秒轮询高频路径）
  Future<void> _persistBannerState(SharedPreferences sp) async {
    if (!_bannerDirty) return;
    _bannerDirty = false;
    try {
      await sp.setStringList(_kBannerSeenSp, _bannerSeen.toList());
      await sp.setStringList(_kBannerDaySp,
          _bannerDay.entries.map((e) => '${e.key}|${e.value}').toList());
    } catch (_) {}
  }

  Future<void> _pollNotifications() async {
    if (Auth.user == null) return;
    final r = await AuthApi.notifications();
    if (!mounted || r["ok"] != true) {
      _srvFails++;
      if (_srvFails >= 10 && !_srvDownWarned) {
        _srvDownWarned = true;
        unawaited(NotifyService.speak("服务器连接中断，请检查网络"));
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text("⚠️ 服务器失联超过5分钟：同步与通知已暂停，请联系管理员检查服务器"),
              backgroundColor: Colors.redAccent,
              duration: Duration(seconds: 8)));
      }
      return;
    }
    if (_srvFails > 0) {
      _srvFails = 0;
      _srvDownWarned = false;
    }
    if (!mounted) return;
    final list = List<Map>.from(r["notifications"] ?? []);
    if (list.isEmpty) return;
    final sp = await SharedPreferences.getInstance();
    await _restoreBannerState(sp); // ㉖v99 首轮恢复持久去重态
    // ㉖v333 标题表提升为函数局部：语音通道与横幅共用同一映射（原嵌在横幅分支内）
    const _nt = {
      "req_new": "📥 新领料单",
      "req_timeout": "⏱ 领料超时",
      "req_reassign": "🔄 转派通知",
      "req_urge": "⏰ 催单提醒",
      "req_arrive": "📍 到站提醒",
      "req_accept": "🙋 接单动态",
      "req_ready": "✅ 备齐提醒",
      "req_ready_wh": "✅ 备齐动态",
      "req_done": "📦 签收动态",
      "req_confirm": "📦 签收动态",
      "req_reject": "⛔ 拒单动态",
      "req_cancel": "🚫 取消动态",
      "req_flow": "🔄 流转动态",
      "watch_in": "🔔 预约到料",
      "stock_out": "⚠️ 断料预警",
      "car_alarm": "🚨 车辆告警",
      "transfer_done": "🛒 移库完成",
      "night_digest": "🌙 夜间汇总"
    };
    // ㉖v99 时刻闸：启动前的旧未读直接记为已见（消息中心仍可见、角标仍在），只弹启动后的新消息
    list.removeWhere((m) {
      final id = m["id"]?.toString() ?? "";
      if (_bannerSeen.contains(id)) return true;
      final tms = DateTime.tryParse(m["time"]?.toString() ?? "")
              ?.millisecondsSinceEpoch ??
          0;
      if (tms > 0 && tms <= _bootMs) {
        if (_bannerSeen.add(id)) _bannerDirty = true; // 旧消息静默收编，不再进横幅判定
        return true;
      }
      return false;
    });
    if (list.isEmpty) {
      unawaited(_persistBannerState(sp)); // 收编结果落盘，重启不重演
      return;
    }
    for (final m in list) {
      if (_bannerSeen.add(m["id"]?.toString() ?? "")) _bannerDirty = true;
    }
    if (_bannerSeen.length > 600) {
      _bannerSeen = _bannerSeen.skip(_bannerSeen.length - 400).toSet();
      _bannerDirty = true;
    }
    // ㉖v333 语音独立通道：旧版语音绑在横幅闸门内（静默档不读/每类每日一次/只读首条）→
    // 「开了语音通知却没声音」。现与横幅解耦：总开关+类别白名单+订阅未关即读，
    // 每轮最多3条、精简文案（标题+去括注长数字首句≤40字），串行朗读不叠音。
    unawaited(() async {
      try {
        if (!await RemindPrefs.voiceNotifyOn()) return;
        final sel = await RemindPrefs.voiceKinds();
        final spoken = <Map>[];
        for (final m in list) {
          final key = RemindPrefs.keyOf(m["type"]?.toString() ?? "");
          if (key == null || !sel.contains(key)) continue;
          if (RemindPrefs.levelOfSp(sp, key) == 0) continue;
          spoken.add(m);
          if (spoken.length >= 3) break;
        }
        if (spoken.isEmpty) return;
        for (final m in spoken) {
          // ㊱v337 优先读服务端提炼的「谁干了什么」短句（如"张金飞下了急料领料单"）；
          // 旧服务器/未匹配类型 voice 为空 → 回退旧「标题+精简正文」，兼容不哑音。
          final vl = (m["voice"] ?? "").toString().trim();
          String line;
          if (vl.isNotEmpty) {
            line = vl;
          } else {
            final k = m["type"]?.toString() ?? "";
            final title = (_nt[k] ?? "领料提醒")
                .replaceAll(RegExp(r'[^\u4e00-\u9fa5A-Za-z0-9，。：、 ]'), '')
                .trim();
            final body = NotifyService.briefVoice(
                m["text"]?.toString() ?? "有新消息");
            line = '$title，$body';
          }
          await NotifyService.speak(line).catchError((Object _) => false);
        }
      } catch (_) {}
    }());
    // ㉖v53 三档分级：仅"弹横幅档"(=2)进横幅；静默档(=1)只更新角标不打扰，关闭档(=0)服务器不发
    int lvOf(Map m) {
      final key = RemindPrefs.keyOf(m["type"]?.toString() ?? "");
      return key == null ? 2 : RemindPrefs.levelOfSp(sp, key); // 未归类类型默认弹
    }

    final pop = list.where((m) => lvOf(m) == 2).toList();
    if (pop.isEmpty) {
      unawaited(_persistBannerState(sp));
      return;
    } // 本轮全是静默消息：角标靠服务端 unread 计数，无需任何横幅
    // ㉖v54 每类横幅每天只打扰一次：当日再来的同类自动静默（消息中心角标计数不变），car_alarm 安全底线豁免
    final _d0 = DateTime.now();
    final _today = "${_d0.year}-${_d0.month}-${_d0.day}";
    pop.removeWhere((m) {
      final k = m["type"]?.toString() ?? "";
      return k != "car_alarm" && _bannerDay[k] == _today;
    });
    if (pop.isEmpty) {
      unawaited(_persistBannerState(sp));
      return;
    }
    for (final m in pop) {
      final _k = m["type"]?.toString() ?? "";
      if (_k != "car_alarm" && _bannerDay[_k] != _today) {
        _bannerDay[_k] = _today;
        _bannerDirty = true;
      }
    } // 本轮合并横幅已打扰，涉及类型当日不再弹
    unawaited(_persistBannerState(sp)); // ㉖v99 seen/day 持久化（脏判断，无变化不写盘）
    final first = pop.first;
    final text = first["text"]?.toString() ?? "领料单有新消息";
    // ⑭系统通知（悬浮横幅/锁屏/息屏可达）：按类别开关，点击直达领料页
    final kind = first["type"]?.toString() ?? "";
    if (RemindPrefs.keyOf(kind) != null || kind == "inspect") {
      final rid = first["reqId"]?.toString() ?? "";
      final pno = first["partNo"]?.toString() ?? "";
      unawaited(NotifyService.push(kind, _nt[kind] ?? "📦 领料提醒", text,
          payload: rid.isEmpty ? kind : (kind + "|" + rid)));
      // ㉖v333 语音已移至独立通道（横幅闸门之前）：静默档/每日限次不再牵连语音
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(pop.length > 1 ? "$text（共 ${pop.length} 条新消息）" : text,
          maxLines: 2, overflow: TextOverflow.ellipsis),
      backgroundColor: const Color(0xFF37474F),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
          label: "查看",
          textColor: Colors.amber,
          onPressed: () {
            _openHub(); // ㉖v50 直达消息中枢看详情；角标由服务端权威计数自动更新
          }),
    ));
  }

  // ===== ㉖v291 消息推送中心 SSE（PDA 端）=====
  // 推送开=消息秒级到达：推送流只做【触发信号】，收到发给本人的 msg 即调权威轮询 _pollNotifications
  //   （角标/横幅/语音/系统通知全在那条既有路径里处理，与 App 系统通知完全同源，不会两套数据打架）；
  // 推送关/连不上=回退既有 30 秒轮询（_notifTimer 照常跑，行为同旧版）。断开 5 秒自动重连，
  //   推送中心环形缓冲按 since 补漏，重连不丢消息。
  HttpClient? _pushClient;
  Timer? _pushReconnT;
  bool _pushAlive = false;
  int _pushSeq = 0;
  bool _notifBusy = false; // 防推送触发与 30 秒轮询并发重入

  Future<void> _pollNotificationsGuarded() async {
    if (_notifBusy) return;
    _notifBusy = true;
    try {
      await _pollNotifications();
    } catch (_) {
    } finally {
      _notifBusy = false;
    }
  }

  Future<void> _pushConnect() async {
    _pushTeardown();
    final on = kPushCfg["on"] == true || kPushCfg["on"] == 1;
    final url = (kPushCfg["url"] ?? "").toString().trim();
    if (!on || url.isEmpty || Auth.user == null) return; // 推送关：30 秒轮询兜底（既有行为）
    final key = (kPushCfg["key"] ?? "").toString();
    final uid = Uri.encodeComponent(Auth.user!.id);
    final u = Uri.parse(
        "$url/sse?user=$uid&since=$_pushSeq${key.isNotEmpty ? "&key=${Uri.encodeComponent(key)}" : ""}");
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    _pushClient = client;
    try {
      final req = await client.getUrl(u);
      req.headers.set("Accept", "text/event-stream");
      final resp = await req.close();
      if (resp.statusCode != 200) {
        // 403=密钥不符/404=路径错：不能直接 return（会跳过下方重连退避，PDA 永不重试）
        _pushAlive = false;
        if (mounted && _pushClient == client) _pushScheduleReconnect();
        return;
      }
      _pushAlive = true;
      final buf = StringBuffer();
      await for (final chunk in resp.transform(utf8.decoder)) {
        if (!mounted || _pushClient != client) break;
        buf.write(chunk);
        var s = buf.toString();
        int i;
        while ((i = s.indexOf("\n\n")) >= 0) {
          final frame = s.substring(0, i);
          s = s.substring(i + 2);
          for (final line in frame.split("\n")) {
            if (!line.startsWith("data: ")) continue;
            try {
              final d = jsonDecode(line.substring(6));
              if (d is! Map) continue;
              if (d["t"] == "hello") {
                _pushSeq = (d["seq"] as num?)?.toInt() ?? _pushSeq;
              } else if (d["t"] == "msg") {
                _pushSeq = math.max(_pushSeq, (d["seq"] as num?)?.toInt() ?? 0);
                final m = d["msg"];
                final to = m is Map ? (m["to"] ?? "").toString() : "";
                if (to.isNotEmpty && to != "all" && to != Auth.user!.id)
                  continue;
                unawaited(_pollNotificationsGuarded()); // 只触发，不解析正文
              }
            } catch (_) {}
          }
        }
        buf
          ..clear()
          ..write(s);
      }
    } catch (_) {}
    _pushAlive = false;
    if (mounted && _pushClient == client) _pushScheduleReconnect();
  }

  void _pushScheduleReconnect() {
    _pushReconnT?.cancel();
    _pushReconnT = Timer(const Duration(seconds: 5), () {
      if (mounted) unawaited(_pushConnect());
    });
  }

  void _pushTeardown() {
    _pushReconnT?.cancel();
    _pushReconnT = null;
    _pushAlive = false;
    try {
      _pushClient?.close(force: true);
    } catch (_) {}
    _pushClient = null;
  }

  void _onPushCfgChanged() {
    if (!mounted) return;
    unawaited(_pushConnect()); // 管理员切开关/改地址：心跳发现即重连，无需重登
  }

  @override
  void dispose() {
    TabCustom.flush(); // ㉖v53 退页结算驻留时长上云
    kNotifTap.removeListener(_onNotifTap);
    kDashNav.removeListener(_onDashNav); // ㉖v289 驾驶舱下钻监听释放
    kPushCfgChanged.removeListener(_onPushCfgChanged); // ㉖v291 推送配置监听释放
    _pushTeardown(); // ㉖v291 推送 SSE 连接与重连定时器释放（泄漏红线）
    PrefsSync.changed.removeListener(_onPrefsChanged); // ㉖B14
    kAgvQueueTick.removeListener(_loadMyQueue); // ㉖ 队列刷新监听释放
    _myQueueTimer?.cancel();
    _diagPulseTimer?.cancel(); // ㉖v199d 诊断心跳随页销毁（定时器泄漏红线）
    SelfHealGate.stop(); // ㉖v283 自愈探活随页销毁（定时器泄漏红线）
    kSelfHealUnlocked.removeListener(_onSelfHealUnlocked);
    _notifTimer?.cancel();
    _tabController.removeListener(_onTabSettled); // ㉖v53
    _tabController.dispose();
    _goodsFocusNode.dispose(); //【新增】释放焦点资源
    _goodsInputCtrl.dispose();
    _remarkInputCtrl.dispose();
    _mainScrollCtrl.dispose(); //新增
    _ledgerSyncTimer?.cancel();
    _ledgerLocCtrl.dispose(); //采集页顺手登记资源
    super.dispose();
  }

  ///【MOD‑新增2：刷新正常/作废统计，替换原有统计】
  Future<void> _refreshBatchStat() async {
    if (_currentBatchId == null) return;
    final records = await _isar.scanRecords
        .filter()
        .batchIdEqualTo(_currentBatchId!)
        .findAll();
    setState(() {
      _normalCount = records.where((r) => !r.isCancel).length;
      _cancelCount = records.where((r) => r.isCancel).length;
    });
  }

  ///【整托：刷新当前托汇总卡片，按零件号分组累加数量】
  Future<void> _refreshPalletSummary() async {
    if (!_palletMode || _currentPalletId == null) {
      setState(() {
        _palletSummary = [];
        _palletTotalBoxes = 0;
      });
      return;
    }
    //取本托所有未作废记录（含MES失败记录，零件号空归入"未知"）
    final palletCodes = await _isar.recordExtras
        .filter()
        .palletIdEqualTo(_currentPalletId!)
        .findAll();
    final codeSet = palletCodes.map((e) => e.goodsCode).toSet();
    final extraMap = {for (var e in palletCodes) e.goodsCode: e};
    final records = await _isar.scanRecords
        .filter()
        .batchIdEqualTo(_currentBatchId!)
        .isCancelEqualTo(false)
        .findAll();
    final Map<String, Map<String, dynamic>> grouped = {};
    int totalBoxes = 0;
    for (final r in records) {
      if (!codeSet.contains(r.goodsCode)) continue;
      totalBoxes++;
      final pn =
          (r.mesPartNo?.isNotEmpty ?? false) ? r.mesPartNo! : "未知(MES未查到)";
      final g = grouped.putIfAbsent(
          pn, () => {"partNo": pn, "itemName": "", "boxes": 0, "qty": 0.0});
      g["boxes"] = (g["boxes"] as int) + 1;
      g["qty"] = (g["qty"] as double) + (r.mesQty ?? 0);
      final name = extraMap[r.goodsCode]?.mesItemName ?? "";
      if ((g["itemName"] as String).isEmpty && name.isNotEmpty)
        g["itemName"] = name;
    }
    final list = grouped.values.toList()
      ..sort((a, b) => (b["boxes"] as int).compareTo(a["boxes"] as int));
    setState(() {
      _palletSummary = list;
      _palletTotalBoxes = totalBoxes;
    });
  }

  ///【整托：结束当前托（方案A：结托=叫车+释放货位 原子操作）】
  /// ㉖v85d 原设计隐性顺序耦合：叫车依赖站台/容器回退值，结托/关模式会清空它们，
  /// 导致现场必须"先手动提交任务→再取消整托"，顺序反了整托就叫不到车（数据丢失级坑）。
  /// 现在「结束本托」弹窗里直接提供「结托并叫车」：一次点击复用与手动提交完全相同的校验链，
  /// 叫车成功才释放货位；叫车前参数缺失只提醒不释放，修好可重试。
  Future<void> _endPallet({bool alsoOff = false}) async {
    if (_currentPalletId == null) return;
    // 清空前捕获叫车三要素（与「提交任务」同款回退口径）
    final st = _selectedStation ?? _lastScanStation ?? "";
    var loc = _ledgerLocCtrl.text.trim().toUpperCase();
    if (loc.isEmpty || loc == 'AUTO') loc = await _latestRegLoc();
    final ctype = _containerType ?? _lastScanContainer ?? "";
    final codes = (loc.isNotEmpty && loc != 'AUTO')
        ? ((await _ledgerByLoc())[loc] ?? const <String>[])
        : const <String>[];
    final canCall = _workType == 0 &&
        loc.startsWith('NB02-') &&
        codes.isNotEmpty &&
        !_colCalled.contains(loc);
    if (!mounted) return;
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(alsoOff ? "关闭整托模式" : "结束本托"),
        content: Text((alsoOff ? "当前托尚未结束。" : "") +
            (canCall
                ? "本托已扫 $_palletTotalBoxes 框（货位 $loc）。\n「结托并叫车」：建一次 AGV 搬运任务后释放货位；「仅结托」不叫车，可稍后手动「提交任务」。"
                : (_workType == 0 &&
                        loc.startsWith('NB02-') &&
                        _colCalled.contains(loc))
                    ? "本托已扫 $_palletTotalBoxes 框，货位 $loc 本会话已叫过车；确认释放货位${alsoOff ? "并关闭整托模式" : "开始下一托"}？"
                    : "本托已扫 $_palletTotalBoxes 框，确认结束并释放货位${alsoOff ? "并关闭整托模式" : "，开始下一托"}？")),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 0), child: const Text("取消")),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 1),
              child: Text(canCall ? "仅结托（不叫车）" : "确认结托")),
          if (canCall)
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00897B),
                  foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, 2),
              icon: const Icon(Icons.local_shipping_outlined, size: 16),
              label: const Text("结托并叫车"),
            ),
        ],
      ),
    );
    if (choice == null || choice == 0 || !mounted) return; // 取消：什么都不动
    if (choice == 2) {
      // 参数缺失不释放货位——提醒补好后重试，杜绝"点了结托托丢了"
      if (st.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("无法叫车：起始站台未选中\n请重选站台后再点「结束本托」，或先「仅结托」再手动提交"),
            backgroundColor: Colors.orange,
            duration: Duration(seconds: 5)));
        return;
      }
      if (ctype.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("无法叫车：容器类型未定\n请补选容器类型后再点「结束本托」"),
            backgroundColor: Colors.orange,
            duration: Duration(seconds: 5)));
        return;
      }
      // 复用「提交任务」同一弹窗与校验链；叫车成功回调里才释放货位
      _showWmasCard(
          stPre: st,
          locPre: loc,
          ctypePre: ctype,
          onDone: () => _releasePallet(alsoOff: alsoOff));
      return;
    }
    _releasePallet(alsoOff: alsoOff);
  }

  ///【整托：释放货位/站台，准备开下一托（纯清状态，叫车成功或用户选择仅结托时调用）】
  void _releasePallet({bool alsoOff = false}) {
    if (!mounted) return;
    setState(() {
      if (alsoOff) _palletMode = false; // ㉖v85d 关模式经结托三选一确认后才真正关闭
      _currentPalletId = null;
      _palletSummary = [];
      _palletTotalBoxes = 0;
      _selectedStation = null;
      _lastScanStation = null;
      _lastScanContainer = null;
      _selectedGroundLoc = null;
      _containerType = null;
      _ledgerLocCtrl.clear(); //整托结托：顺手登记参数归零
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(alsoOff ? "整托模式已关闭（本托已结）" : "本托已结束，请选择新货位开下一托")));
  }

  ///【整托：开关切换】
  Future<void> _togglePalletMode(bool on) async {
    if (on == _palletMode) return;
    // ㉖v85d 关模式但本托未结：不再直接清状态失忆，改走「结束本托」三选一
    // （结托并叫车 / 仅结托 / 取消）——叫车成功或用户明确仅结托后才关闭开关，取消则保持原状
    if (!on && _currentPalletId != null) {
      await _endPallet(alsoOff: true);
      return;
    }
    setState(() {
      _palletMode = on;
      _currentPalletId = null;
      _palletSummary = [];
      _palletTotalBoxes = 0;
      _selectedStation = null;
      _lastScanStation = null; // ㉖⑬ 切整托开关：回退记忆同步归零，防脏回退
      _lastScanContainer = null;
      _selectedGroundLoc = null;
      _containerType = null;
      _ledgerLocCtrl.clear(); //切整托开关：顺手登记参数归零
    });
  }

  Future<void> _loadLastBatch() async {
    List<BatchInfo> allBatch = await _isar.batchInfos.where().findAll();
    allBatch = allBatch.where((b) => b.taskKind == 0).toList(); //盘点任务不进入采集批次体系
    if (allBatch.isNotEmpty) {
      //只筛选未归档批次作为可采集候选
      final active = allBatch.where((b) => !b.isArchived).toList();
      if (active.isNotEmpty) {
        active.sort((a, b) => b.createTime.compareTo(a.createTime));
        setState(() {
          _currentBatchId = active.first.batchId;
        });
      }
    }
    // 无未归档批次时保持空状态：不弹框、不自动建批，由操作者本人点「+ 新建采集批次」创建
  }

  //====修改：新建批次弹窗，增加批次备注输入====
  Future<void> _createNewBatch() async {
    if (_webServiceRunning) {
      await stopWebService();
    }
    final TextEditingController batchRemarkCtrl = TextEditingController();
    final confirmCreate = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("新建采集批次"),
        content: TextField(
          controller: batchRemarkCtrl,
          decoration: InputDecoration(
            hintText: "填写备注，例: 3号库区 白班",
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("取消")),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("确认新建")),
        ],
      ),
    );
    if (confirmCreate != true) return;
    final nowStr = DateTime.now()
        .toString()
        .substring(0, 16)
        .replaceAll(" ", "-")
        .replaceAll(":", "");
    final newBatch = BatchInfo(
      batchId: "B$nowStr",
      createTime: DateTime.now().toString(),
      batchRemark: batchRemarkCtrl.text.trim(),
    );
    await _isar.writeTxn(() async {
      await _isar.batchInfos.put(newBatch);
    });
    LocalLog.op('新建批次', newBatch.batchId);
    setState(() {
      _currentBatchId = newBatch.batchId;
      _selectedStation = null;
      _lastScanStation = null;
      _lastScanContainer = null;
      _selectedGroundLoc = null;
      _selectedTags.clear(); //新建批次清空多选标签
      _ledgerLocCtrl.clear(); //顺手登记参数归零
      _remarkInputCtrl.clear();
      _containerType = null;
      // 新批次开始，结束未完成的托
      _currentPalletId = null;
      _palletSummary = [];
      _palletTotalBoxes = 0;
    });
    _refreshRecord();
    await _refreshBatchStat();
  }

  Future<BatchInfo?> _getCurrentBatch() async {
    if (_currentBatchId == null) return null;
    return await _isar.batchInfos
        .filter()
        .batchIdEqualTo(_currentBatchId!)
        .findFirst();
  }

  //====本次新增校验：禁止向已归档批次录入数据====
  Future<bool> _checkBatchArchived() async {
    final batch = await _getCurrentBatch();
    if (batch?.isArchived == true) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text("当前批次已归档，不可新增采集记录！")));
      }
      return true;
    }
    return false;
  }

  /// ㉖① 全局标签查重：服务器 labelSeen 权威（任何批次录过即拦）；断网降级本机 Isar 全批次。命中默认拒绝，可填原因强制继续（留痕）。
  /// ㉖v120 recv=1：来料区登记模式——命中在库 NB04 行不豁免（重复登记照拦）
  /// ㉖v122 ret=1：生产退库模式——豁免"标签不可回收复用"拦与来料区源头闸（退料不经一楼）
  /// ㉖v198 reShelf=1：重新上架模式——人工搬到 CK 站台的地面框由 AGV 再上货架，豁免"已在库"拦（服务器只放账本行全在地面格的框）
  /// ㊳v339b 归属提醒已前置：labelCheck 返回 claim（仅开放领料单对该零件确有未发缺口才带，
  /// 预约-only 不触发）→ 查重放行后、保存前直接弹窗分流（继续采集/去发料），不再暂存到入账后。

  Future<bool> _globalDupCheck(String code,
      {bool recv = false, bool ret = false, bool reShelf = false}) async {
    final r =
        await AuthApi.labelCheck(code, recv: recv, ret: ret, reShelf: reShelf);
    if (r["net"] == true) {
      // 断网/服务不可达：降级查本机全部批次（未作废）
      final any = await _isar.scanRecords
          .filter()
          .goodsCodeEqualTo(code)
          .isCancelEqualTo(false)
          .findFirst();
      if (any != null) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  "⚠ 离线模式：标签 $code 本机已录入过（批次 ${any.batchId}），已拦截；联网后以服务器全局查为准"),
              backgroundColor: Colors.orange));
        return true;
      }
      return false;
    }
    // ㉖v120b 来料登记模式：服务器明确拒绝(403=未启用/无权限)必须硬拦——旧版 ok=false 一律静默放行，
    // 开关关闭时照样扫出幽灵流水（11/07 现场 N26K030105@NB04-A-01-01：账本被源头闸拒、流水照常落库档案挂未登记）
    if (recv && r["_status"] == 403) {
      if (mounted) {
        showDialog(
            context: context,
            builder: (dc) => AlertDialog(
                  icon: const Icon(Icons.block, color: Colors.red, size: 34),
                  title: const Text("来料登记被服务器拒绝"),
                  content: Text((r["msg"] ?? "来料区未启用或无权限").toString()),
                  actions: [
                    FilledButton(
                        onPressed: () => Navigator.pop(dc),
                        child: const Text("知道了"))
                  ],
                ));
      }
      return true;
    }
    // ㊳v339b 归属弹窗前置（用户拍板：扫码看到是领料单在等的料就弹，别等入账——这框不必入二楼
    // 货位/货架，直接发出去，省掉 AGV 上架+下架的重复劳动）。查重放行后、保存前弹：
    //   继续采集=返回 false 照常入账（弹窗在保存链之前关闭，不卡落账）；
    //   去发料=返回 true 中止本次采集（本框不入二楼位），切领料页直达该单详情扫码发料。
    // 仅二楼采集模式（recv=来料登记/ret=退库/reShelf=重新上架 不算归属场景）；服务端 claim 已收窄
    // （仅开放单确有缺口才带，预约-only 不触发）。重复标签(blockIn)走下方强过链，不在此弹。
    if (r["ok"] == true &&
        !recv &&
        !ret &&
        !reShelf &&
        r["blockIn"] != true &&
        r["claim"] is Map) {
      final go = await _showClaimDialog(
          Map<String, dynamic>.from(r["claim"] as Map));
      if (go) {
        // 去发料：本框不入二楼位（_showClaimDialog 内已切页+跳单）。清输入防残留码被再次提交；
        // 回焦点：从领料页切回采集页时扫码枪立即可用（与保存链尾部重挂焦点同口径）。
        _goodsInputCtrl.clear();
        if (mounted && kAutoFocus) _goodsFocusNode.requestFocus();
        return true;
      }
      // 继续采集：往下走正常保存链
    }
    if (r["ok"] != true || r["blockIn"] != true) return false;
    final reason = (r["reason"] ?? "该标签已存在").toString();
    final ctl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("⛔ 标签全局重复，已拦截"),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(reason, style: const TextStyle(fontSize: 13.5)),
              const SizedBox(height: 4),
              // ㉖v167 把「强制继续」的真实后果写明白：11-12 现场 N26K120114 就是把它当成"改位置"用，
              // 旧流水没作废 → 同一框留下两条有效流水、件数翻倍。现在强过=取代，旧采集流水会自动作废。
              const Text(
                  "点「强制继续」= 用本次录入【取代】旧记录：本框此前的采集流水会自动作废，账本以本次货位为准；"
                  "原因必须写清（只填「1」这类数字符号会被服务器拒绝）。",
                  style: TextStyle(fontSize: 11.5, color: Colors.orange)),
              const SizedBox(height: 4),
              const Text("若只想改货位/数量，不必重扫：到「位置登记」改该行即可，采集流水保持一条。",
                  style: TextStyle(fontSize: 11.5, color: Colors.grey)),
              const SizedBox(height: 8),
              TextField(
                  controller: ctl,
                  decoration: const InputDecoration(hintText: "强制继续必填：写清真实原因"),
                  maxLines: 2),
            ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, "abort"),
              child: const Text("取消录入")),
          TextButton(
              onPressed: () => Navigator.pop(ctx, "force"),
              child: const Text("强制继续", style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (res != "force") return true;
    final why = ctl.text.trim();
    ctl.dispose();
    if (why.isEmpty) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("强制继续必须填写原因"), backgroundColor: Colors.orange));
      return true;
    }
    // ㉖v167 门槛只在服务端一处定义（forceWhyMinLen + 占位符判定），本机不复制规则——
    // 两端各写一套必然漂移，服务端才是唯一权威；旧版 PDA 不带任何本机校验也绕不过。
    // 关键修复：旧版这里 try { await ... } catch (_) {} 把服务端拒绝整个吞掉后照样放行，
    // 任何服务端门槛都形同虚设；现在服务端说不合格 / 服务器不可达 → 一律不放行
    // （拿不到取代凭证就放行，正是"同框两条有效流水、件数翻倍"的成因）。
    final fr = await AuthApi.labelForce(code, why);
    if (fr["ok"] != true) {
      final msg = (fr["msg"] ??
              (fr["net"] == true ? "服务器不可达，无法登记取代，请稍后重试" : "服务端拒绝本次强制继续"))
          .toString();
      LocalLog.op("重复标签强过被拒", "$code 原因:$why ｜ $msg");
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("⛔ $msg"), backgroundColor: Colors.red));
      return true;
    }
    LocalLog.op("重复标签强过", "$code 原因:$why");
    final supN = fr["supersedePending"];
    if (mounted && supN is int && supN > 0)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text("已放行，本框旧采集流水 $supN 条将在入账后自动作废"),
          backgroundColor: Colors.orange));
    return false;
  }

  //【MOD‑Bug1修复：重置作废标记，解决连续录入12345后状态残留bug】
  Future<bool> _isCodeDuplicate(String code, {int? wt}) async {
    final exist = await _isar.scanRecords
        .filter()
        .batchIdEqualTo(_currentBatchId!)
        .goodsCodeEqualTo(code)
        .isCancelEqualTo(false)
        .findFirst();
    if (exist == null) return false;
    String posInfo = "";
    if (exist.workType == 0) {
      posInfo = "AGV站台${exist.stationNo}";
    } else {
      posInfo = "人工货位${exist.groundLocation}";
      // ㉖v98 显示修正（10/29 用户"显示G6没位置却还分配G6"）：groundLocation 是采集时选的粗区码，
      // 与账本实际落位可能不一致（中途改选区/自动落到相邻排空格），造成"满位还被分配"错觉——
      // 优先按货码查本机账本完整格位如实显示，查不到再回退粗码
      final led = await _isar.shelfPlacements
          .filter()
          .goodsCodeEqualTo(code.toUpperCase())
          .findAll();
      final realLoc =
          led.map((e) => e.loc).where((l) => l.trim().isNotEmpty).join("、");
      if (realLoc.isNotEmpty) posInfo = "人工货位$realLoc";
    }
    final _wtNow =
        wt ?? _workType; // ㉖v253 转入判据：优先用调用方模式快照（R154 铁律：保存链禁读实时值），缺省回退实时值
    // ㉖v253 一楼→二楼转入=正常动线，零弹窗（用户 11-26 定性：服务端 v118 对 NB04→二楼本就放行=blockIn=false+recvLoc；
    // 整托模式本为"一筐多标签"设计，逐标签扫=逐标签取代一楼记录，动作与单框一致，不该弹"已登记"拦人）。
    // 命中【二楼入库模式(AGV站台/人工地面) ∧ 旧记录是一楼来料登记流水】→ 静默作废一楼采集流水（服务器同步 cx 作废、
    // 账本原行改位不翻倍）、直接放行按当前模式录入，只留一条不打断连扫的短提示；
    // 其余重复形态（货架位真重复/出库复用）仍走下方三按钮弹窗，本机防重一分不松。
    // ㉖v260 判据收紧（11-25 N26K250023 连环自咬实锤）：一楼旧记录唯一正源=来料区登记模式流水（workType==2）。
    // 旧版宽判据把 gl=NB04 的 wt=1 行、账本现值含 NB04 也算——撞上"地面模式手填 NB04 位"（v120d 兼容路径）
    // 产物或货位串值泄漏行时，操作员重扫第二下会把【自己刚扫的那条 wt=1 行】当一楼记录静默作废（同码自咬链）。
    // 形似 NB04 的 wt=1 行不是转入源，退回三按钮弹窗人工确认：防误杀一楼流水，更防自己咬自己。
    final _oldInRecv = exist.workType == 2;
    if ((_wtNow == 0 || _wtNow == 1) && _oldInRecv) {
      _cxLocalOpAt[scanlogKeyOf(exist)] = DateTime.now()
          .millisecondsSinceEpoch; // ㉖v253 登记主动作废时刻（v122 新者胜仲裁）：服务器据此记 cxA 权威作废，该码旧缓存日后回灌一律压回，杜绝流水复活成双计
      await _isar.writeTxn(() async {
        exist.isCancel = true;
        await _isar.scanRecords.put(exist);
        if (exist.workType == 0 && exist.stationNo != null) {
          final batch = await _getCurrentBatch();
          if (batch != null) {
            batch.usedStation = batch.usedStation.toList()
              ..remove(exist.stationNo);
            await _isar.batchInfos.put(batch);
          }
        }
      });
      LocalLog.op('来料转入二楼·自动作废一楼记录', exist.goodsCode);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text("✓ $code 一楼来料记录已转入作废，本条按二楼位置入账"),
            backgroundColor: const Color(0xFF00897B),
            duration: const Duration(seconds: 2)));
      return false; // 非重复：放行，继续按当前模式录入（本函数返回 true 才代表"重复已拦、中止录入"）
    }
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("该货码已登记"),
        content: Text(
            "货码：$code\n登记位置：$posInfo\n状态：${exist.isCancel ? "【已作废】" : "正常有效"}"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, "view"),
            child: const Text("查看旧记录"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, "cancelOld"),
            child: const Text("作废旧记录，新建本条"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, "abort"),
            child: const Text("取消"),
          ),
        ],
      ),
    );
    if (res == "abort" || res == null) {
      return true;
    } else if (res == "view") {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("旧记录详情"),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("采集时间：${exist.scanTime.toString().substring(0, 19)}"),
                Text("作业类型：${exist.workType == 0 ? "AGV站台" : "人工货位"}"),
                Text("位置：$posInfo"),
                Text(
                    "零件号：${(exist.mesPartNo?.isNotEmpty ?? false) ? exist.mesPartNo : "无"}"),
                Text("数量：${exist.mesQty ?? "无"}"),
                Text("备注：${exist.remark.isNotEmpty ? exist.remark : "无"}"),
                Text("状态：${exist.isCancel ? "已作废" : "正常"}"),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text("关闭"))
          ],
        ),
      );
      return true;
    } else if (res == "cancelOld") {
      //每次操作独立标记，不会残留作废状态（修复Bug核心）
      bool tempCancelFlag = true;
      await _isar.writeTxn(() async {
        exist.isCancel = tempCancelFlag;
        await _isar.scanRecords.put(exist);
        if (exist.workType == 0 && exist.stationNo != null) {
          BatchInfo? batch = await _getCurrentBatch();
          if (batch != null) {
            List<String> mutableList = batch.usedStation.toList();

            mutableList.remove(exist.stationNo);
            batch.usedStation = mutableList;
            await _isar.batchInfos.put(batch);
          }
        }
      });
      LocalLog.op('作废旧记录', exist.goodsCode);
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text("旧记录已标记作废，可录入新记录")));
      return false;
    }
    return true;
  }

  Future<void> _scanSuccessAction(
      {String mesPartNo = "", double qty = 0}) async {
    try {
      if (await AppSettings.getVibrationEnabled()) {
        if ((await Vibration.hasVibrator()) ?? false) {
          await Vibration.vibrate(duration: 80);
        }
      }
      // ⑭语音播报：零件号后四位+件数；开关关闭或无TTS引擎回退提示音
      bool said = false;
      if (await RemindPrefs.enabledByKey(RemindPrefs.kVoice) &&
          mesPartNo.isNotEmpty) {
        final qs = qty == qty.roundToDouble()
            ? qty.toInt().toString()
            : qty.toStringAsFixed(1);
        said = await NotifyService.speakPartQty(mesPartNo, qs); // v309后四位逐位读+尾缀读杠X(2086-A→二零八六杠A)
      }
      if (!said && await AppSettings.getSoundEnabled()) {
        await SystemSound.play(SystemSoundType.click);
      }
      // ㊳v339b 归属提醒已前置到扫码查重时（_globalDupCheck 内弹窗），入账后不再重复提示。
    } catch (_) {}
  }

  /// ㊳v339b 归属弹窗（扫码即弹，保存前）：这框料有开放领料单在等 → 双键分流。
  /// 返回 true=去发料（调用方中止本次采集，本框不入二楼位）；false=继续采集（照常入账）。
  /// 语义（用户拍板）：领料单在等的料不必入二楼货位/货架再叫车下架——直接去该单扫码发出去，
  /// 省掉 AGV 上架+下架两趟重复劳动。点空白=继续采集，不强行打断连扫；语音一短句跟随采集播报开关。
  Future<bool> _showClaimDialog(Map<String, dynamic> cl) async {
    final by = (cl["by"] ?? "").toString();
    final no = (cl["no"] ?? "").toString();
    final watch = (cl["watch"] ?? "").toString();
    final rid = (cl["rid"] ?? "").toString();
    final pn = (cl["pn"] ?? "").toString();
    final rush = cl["rush"] == true;
    final need = (cl["need"] is num) ? (cl["need"] as num).toDouble() : 0.0;
    final q = (cl["q"] is num) ? (cl["q"] as num).toDouble() : 0.0;
    String n2(double v) =>
        v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
    final who = by.isNotEmpty ? by : "物料员";
    // 账目行：该单缺口与本框件数对比（发掉这框后还差多少 / 一框即可发齐）
    String acct = "";
    if (need > 0 && q > 0) {
      final left = need - q;
      acct = left > 0
          ? "该单此料还缺 ${n2(need)} 件，本框 ${n2(q)} 件 → 发掉这框还差 ${n2(left)} 件"
          : "该单此料还缺 ${n2(need)} 件，本框 ${n2(q)} 件 → 这一框即可发齐";
    }
    if (!mounted) return false;
    if (await RemindPrefs.enabledByKey(RemindPrefs.kVoice)) {
      unawaited(NotifyService.speak(rush ? "急料，$who在等这框" : "$who在等这框料"));
    }
    if (!mounted) return false;
    final go = await showDialog<bool>(
      context: context,
      barrierDismissible: true, // 点空白=继续采集，连扫老手不被强行打断
      builder: (dc) => AlertDialog(
        icon: Icon(rush ? Icons.local_fire_department : Icons.inventory_2,
            color: rush ? Colors.red : Colors.orange, size: 34),
        title: Text(rush ? "🔥 急料！这框是 $who 领的" : "这框是 $who 领的料",
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (no.isNotEmpty) Text("领料单：$no"),
            if (pn.isNotEmpty)
              Text("零件号：$pn${q > 0 ? "　本框 ${n2(q)} 件" : ""}"),
            if (acct.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(acct,
                    style: TextStyle(
                        color: need - q > 0 ? Colors.orange[800] : Colors.green[700],
                        fontWeight: FontWeight.w600)),
              ),
            if (watch.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text("$watch 也预约了此料",
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text("这框不必入二楼货位/货架：去发料=直接到该单扫码发出（省一趟上架下架）；"
                  "继续采集=照常入账，稍后再发。",
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dc).pop(false),
            child: const Text("继续采集"),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dc).pop(true),
            icon: const Icon(Icons.local_shipping, size: 18),
            label: const Text("去发料"),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return false;
    // 去发料：切领料页签 + 写跳号直达该单详情（与系统通知路由同构：kReqJump 按单 id 匹配）。
    // 无领料页签（角色隐藏）时降级为继续采集（不能中止采集又不给去处，框会悬空）。
    final i = _tabKeys.indexOf("req");
    if (i < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("当前角色未开通领料页，本框按继续采集入账"),
          duration: Duration(seconds: 3)));
      return false;
    }
    _tabController.animateTo(i);
    if (rid.isNotEmpty) {
      kReqJump.value = "$rid@${DateTime.now().millisecondsSinceEpoch}";
    }
    return true;
  }

  Future<void> _saveRecord(String code) async {
    if (_isSaving) return;
    // ㉖v283 自愈硬拦截（第三道防护）：崩溃/断网/断电重启期间禁一切录入提交。
    // 为什么不能只靠全屏覆盖页：扫码枪可直触本保存入口不经 UI，视觉锁挡不住物理扫码；
    // 且离线扫码本就无效（服务器原子占位分不了格、MES 交不上、跨设备查重降级只查本机）。
    // 服务端 503 是真正的数据闸，这里是客户端第二道——挡住本地 Isar 写入，杜绝半状态数据。
    if (SelfHealGate.blocked) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(SelfHealGate.mode == 'waiting'
                ? "⛔ 服务器连接中断，已暂停录入——本框未保存，恢复后请重扫"
                : "⛔ 系统自愈中，已暂停录入——本框未保存，自愈完成后请重扫"),
            backgroundColor: Colors.redAccent,
            duration: const Duration(seconds: 4)));
        unawaited(NotifyService.speak("系统维护中，请稍后再试"));
      }
      return; // 不落库、不写 Isar、不建流水——宁可重扫一框，不产半状态数据
    }
    // ㉖v241 标签号入口统一大写（用户 11-24 实锤：手输小写 n26k230111 同框裂双键——
    //   scanlog/scanRecords/recordExtras 存扫码原样，详情页/本机查询按大写键，扩展表查空
    //   →物料名/批次/采集人/托盘号整段消失；账本推送与MES本就大写口径，MES对小写也命中
    //   故仅键不一致，无数据错误）。保存链唯一入口归一，覆盖手输/相机/网页回传全路径；
    //   格式闸本就容忍大小写，归一在闸前执行。
    code = code.trim().toUpperCase();
    // ㉖v69 标签格式闸（用户拍板）：N开头+10位，不符禁止录入
    {
      final fmtErr = labelFormatErr(code);
      if (fmtErr != null) {
        if (mounted) {
          showDialog(
              context: context,
              builder: (dc) => AlertDialog(
                    icon: const Icon(Icons.block, color: Colors.red, size: 34),
                    title: const Text("标签号不符合规则"),
                    content: Text("$fmtErr\n\n规则：N 开头，总长 10 位。请核对实物标签或重新扫码。"),
                    actions: [
                      FilledButton(
                          onPressed: () => Navigator.pop(dc),
                          child: const Text("知道了"))
                    ],
                  ));
          _goodsInputCtrl.clear();
          _goodsFocusNode.requestFocus();
        }
        return;
      }
    }
    // 服务端功能门禁：角色未开通"采集录入"则拒绝保存
    if (!Auth.can("collect")) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text("${Auth.user?.roleName ?? "当前角色"}未开通采集录入权限，请联系管理员"),
            backgroundColor: Colors.red));
      _isSaving = false;
      return;
    }
    _isSaving = true;
    // ㉖v154 竞态修复（11-11 13:31 胡明将 N26K110043 实锤）：本函数后面有 6 个 await（MES 查询要走网络、数秒），
    // 期间页面 _loadWorkMode 的 SharedPreferences 异步回调会把 _workType 改成「上次记住的模式」——旧代码校验和
    // 落库都直接读可变的 _workType/_selectedStation，于是出现「校验按地面模式放行、落库却写成 AGV 模式+空台站」的
    // 混档记录：mv=AGV 但台站空 → 自动叫车前置条件不满足被整段静默跳过（不报错、账照入）→ 账称在架 NB02-C-05-3F、
    // 实物还压在台面上，且 v152 巡检因台站缺失只降级留痕、v153 红条因未走到失败分支也抓不到。
    // 修法：本单一经开始就用快照，校验/落库/叫车全链路只认快照，后续任何 setState 都改不动这一单。
    final int wt0 = _workType; // 作业模式快照：0=AGV站台 1=地面 2=来料区
    final String? st0 = _selectedStation; // 台站快照
    final String? gl0 = _selectedGroundLoc; // 地面货位/区快照
    final String? ct0 = _containerType; // 容器类型快照
    final bool pallet0 = _palletMode; // 整托模式快照
    final bool ret0 = _retMode; // ㉖v122 退库勾选快照
    final bool rs0 = _reShelfMode; // ㉖v198 重新上架勾选快照（仅 AGV 站台模式生效）
// ==========【新增前置校验，从这里开始】==========
    try {
      //校验1：容器类型不能为空（㉖v120 来料区模式免选：容器默认筐，见保存段兜底）
      if (ct0 == null && wt0 != 2) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text("请先选择容器类型！")));
        await _scrollToKey(_keyContainerArea);
        _isSaving = false;
        return;
      }
      //校验2：货位/站台校验
      bool locationValid = false;
      if (wt0 == 0) {
        locationValid = st0 != null;
      } else if (wt0 == 2) {
        locationValid = true; // ㉖v120 来料区模式：格位自动分配，无需选人
      } else {
        locationValid = gl0 != null;
      }
      if (!locationValid) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text("请先选择货位！")));
        await _scrollToKey(_keyLocationArea);
        _isSaving = false;
        return;
      }
    } catch (e) {
      debugPrint("校验滚动异常 $e");
    }
    // ==========【前置校验结束，下面原有代码保留不变】==========
    try {
      //归档拦截校验
      if (await _checkBatchArchived()) return;
      if (_currentBatchId == null) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text("未创建采集批次！")));
        return;
      }
      if (await _globalDupCheck(code,
          recv: wt0 == 2, ret: ret0 && wt0 != 2, reShelf: rs0 && wt0 == 0))
        return; // ㉖① 跨批次/跨设备全局查重（服务器权威，断网降级本机全库）；来料模式带 recv；㉖v122 退库勾选带 ret（来料模式不适用）；㉖v198 重新上架勾选带 rs（仅 AGV 站台模式）
      if (await _isCodeDuplicate(code, wt: wt0))
        return; // ㉖v253 带模式快照：命中"来料区转入"形态静默放行，其余重复照拦
      if (wt0 == 0 && st0 == null) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text("请先选择站台！")));
        }
        return;
      }
      if (wt0 == 0) {
        final existStationRecord = await _isar.scanRecords
            .filter()
            .batchIdEqualTo(_currentBatchId!)
            .stationNoEqualTo(st0)
            .isCancelEqualTo(false)
            .findAll();
        // 整托模式：本托内的记录不算占用，允许同托多码共用站台；非本托记录仍拦截
        String? occupiedByOtherPallet;
        for (final rec in existStationRecord) {
          final extra = await _isar.recordExtras
              .filter()
              .goodsCodeEqualTo(rec.goodsCode)
              .findFirst();
          final recPallet = extra?.palletId ?? "";
          if (!(pallet0 &&
              _currentPalletId != null &&
              recPallet == _currentPalletId &&
              recPallet.isNotEmpty)) {
            occupiedByOtherPallet = rec.goodsCode;
            break;
          }
        }
        if (occupiedByOtherPallet != null) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text("${st0}站台已登记货物，不可再次使用！")));
          }
          return;
        }
      }
      if (wt0 == 1 && gl0 == null) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text("请先选择地面货位！")));
        }
        return;
      }
      // =========改动2‑2：拼接多选标签=========
      String finalRemark = _selectedTags.join("｜");
      if (_remarkInputCtrl.text.isNotEmpty) {
        if (finalRemark.isNotEmpty) finalRemark += "｜";
        finalRemark += _remarkInputCtrl.text.trim();
      }
      // =========整托模式：首码自动建托号=========
      if (pallet0 && _currentPalletId == null) {
        final ts = DateTime.now();
        setState(() {
          _currentPalletId = "TP${ts.millisecondsSinceEpoch}";
        });
      }
      final String palletIdForSave = pallet0 ? (_currentPalletId ?? "") : "";
      // ㉖v225 拆框确认（11-23 现场 N26J220047 实锤：整托登记后现场要把两框拆成两格，
      // "关掉整托重采"根本拆不动——本机扩展表托号虽清，服务器多机字段保护又继承旧托号，
      // 选位还被同托兄弟误拦）。非整托模式重采一个"服务器认知的托框"→ 当面问一次：
      // 拆=进声明队列（推送显式发 pid:""，服务器 v225 认拆出）；保留=零改动零声明（=旧行为）。
      // 关掉弹窗（点外部）按"保留原托"处理：不打断保存，数据零变化。
      // 判据只认快照 pallet0/ret0（R154 铁律：本函数 await 窗口禁读实时值，防模式漂移混档）
      if (!pallet0 && !ret0) {
        try {
          final _up2 = code.trim().toUpperCase();
          final _sp2 = await SharedPreferences.getInstance();
          final _q2 = <String>{...?_sp2.getStringList(_kLedgerSplit)};
          if (!_q2.contains(_up2)) {
            // 旧托号先查服务器缓存（最权威，别机扫的托也在），再查本机扩展表
            final _oldPid = (await _isar.labelInfos
                        .filter()
                        .goodsCodeEqualTo(_up2)
                        .findFirst())
                    ?.palletId ??
                "";
            final _oldPid2 = _oldPid.isNotEmpty
                ? _oldPid
                : ((await _isar.recordExtras
                            .filter()
                            .goodsCodeEqualTo(_up2)
                            .findFirst())
                        ?.palletId ??
                    "");
            if (_oldPid2.isNotEmpty && mounted) {
              final _split = await showDialog<bool>(
                  context: context,
                  barrierDismissible: false,
                  builder: (dc) => AlertDialog(
                        icon: const Icon(Icons.call_split,
                            color: Color(0xFF515BD4), size: 32),
                        title: const Text("这箱货原本在整托上"),
                        content: Text("$_up2 已按整托登记（托号 $_oldPid2）。\n\n"
                            "本次【没有】选整托模式——要把这箱拆成独立框、单独分一个货位吗？\n\n"
                            "· 拆为独立框：脱离原托，单独登记新货位（原托其他框留在原位）\n"
                            "· 保留原托：仍按原托登记，和原托其他框保持同格"),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(dc, false),
                              child: const Text("保留原托")),
                          FilledButton(
                              onPressed: () => Navigator.pop(dc, true),
                              child: const Text("拆为独立框")),
                        ],
                      ));
              if (_split == true) {
                _q2.add(_up2);
                await _sp2.setStringList(_kLedgerSplit, _q2.toList());
                LocalLog.op('拆框声明',
                    '$_up2 由托 $_oldPid2 拆出为独立框（下次账本推送生效，服务器将清托号且不搬动兄弟框）');
              }
            }
          }
        } catch (e) {
          LocalLog.err('拆框确认弹层异常（按旧行为继续保存）', e);
        }
      }

// ===================== MES接口请求【统一走 mesQueryLabel：失效自动静默重登并重试一次】=====================
      String? mesPartNo;
      double? mesQty;
      String? mesCreateTime;
      String mesItemName = "";
      String mesMitem = ""; // ㉖v98c 物料号 MITEM_CODE
      String mesLotNo = "";
      try {
        final mesResult = await mesQueryLabel(code);
        if (mesResult["ok"] == true) {
          final String pn = mesResult["partNo"]?.toString() ?? "";
          final String ct = mesResult["createTime"]?.toString() ?? "";
          mesPartNo = pn.isEmpty ? null : pn;
          mesQty = (mesResult["qty"] as num?)?.toDouble();
          mesCreateTime = ct.isEmpty ? null : ct;
          mesItemName = mesResult["itemName"]?.toString() ?? "";
          mesMitem = mesResult["mitemCode"]?.toString() ?? "";
          mesLotNo = mesResult["lotNo"]?.toString() ?? "";
          if (mesResult["relogin"] == true) {
            // ㉖v80 降噪：续期成功静默（查询已正常，无需打断扫码）
          }
          // ㉖v109 防再发（11/5 现场：CK-05/07 采集入账 pn 空却全程无感，下游下单/发料/搜索三失明）：
          // MES 查到标签但没给零件号=异常态，当场黄条警示，指引用「物料号补录」扫一下即回写。
          if (pn.isEmpty) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text("⚠️ MES 未返回零件号，本框已存但零件号缺失——请到「物料号补录」扫此码自动补齐"),
                  backgroundColor: Colors.orange,
                  duration: Duration(seconds: 4)));
            }
          }
        } else if (mesResult["found"] == false) {
          // ㉖v69 查无此码（用户拍板）：弹窗并禁止录入，防错码/私码混入账本
          if (mounted) {
            showDialog(
                context: context,
                builder: (dc) => AlertDialog(
                      icon: const Icon(Icons.search_off,
                          color: Colors.deepOrange, size: 34),
                      title: const Text("MES 查无此标签"),
                      content: Text(
                          "标签「$code」在 MES 中查不到在库记录，已禁止录入。\n\n请核对：\n① 标签是否贴错/串托\n② 是否 MES 未打印入库的私码\n③ 重新扫码确认无误读"),
                      actions: [
                        FilledButton(
                            onPressed: () => Navigator.pop(dc),
                            child: const Text("知道了"))
                      ],
                    ));
            _goodsInputCtrl.clear();
            _goodsFocusNode.requestFocus();
          }
          return;
        } else {
          // ㉖v283 数据安全红线：MES 不可达（登录失效/Token空/接口异常）一律阻断保存。
          // 旧行为"仅保存本地采集信息"会静默写入无零件号/无名称的账本行——账实不符与乱码回填的源头之一。
          // 宁可现场重扫一框，不让一框无名数据进账本。（found==false 的"查无此码"上面已专门拦截，不在此列）
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(
                    "⛔ MES 不可达，本框未录入：${mesResult["msg"]}——请检查网络/MES 登录后重扫"),
                backgroundColor: Colors.redAccent,
                duration: const Duration(seconds: 5)));
            _goodsInputCtrl.clear();
            _goodsFocusNode.requestFocus();
          }
          return; // 不落库、不写 Isar、不建流水（finally 会重置 _isSaving）
        }
      } catch (mesErr) {
        // ㉖v283 同上：查询抛异常（网络中断/超时）也阻断保存，绝不写无名数据
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text("⛔ MES 查询异常，本框未录入：${mesErr.toString()}——请稍后重扫"),
              backgroundColor: Colors.redAccent,
              duration: const Duration(seconds: 5)));
          _goodsInputCtrl.clear();
          _goodsFocusNode.requestFocus();
        }
        return; // 不落库、不写 Isar、不建流水（finally 会重置 _isSaving）
      }
      if (pallet0 &&
          _currentPalletId != null &&
          (mesPartNo?.isNotEmpty ?? false)) {
        // 非首码时：若零件号在本托未出现过，轻提示防误扫（不拦截）
        final codesInPallet = await _isar.recordExtras
            .filter()
            .palletIdEqualTo(_currentPalletId!)
            .findAll();
        final pCodes = codesInPallet.map((e) => e.goodsCode).toSet();
        final pRecords = await _isar.scanRecords
            .filter()
            .batchIdEqualTo(_currentBatchId!)
            .isCancelEqualTo(false)
            .findAll();
        final knownParts = pRecords
            .where((r) => pCodes.contains(r.goodsCode) && r.mesPartNo != null)
            .map((r) => r.mesPartNo)
            .toSet();
        if (knownParts.isNotEmpty && !knownParts.contains(mesPartNo)) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text("⚠️ 本托出现新零件号 $mesPartNo，请确认属于同一托")));
          }
        }
      }
      // ㉖v120 来料区登记模式：向服务器申请自动格位（占用+预占权威，防撞格）；申请不到=未启用/区满/离线，中止保存
      String? recvSlotAuto;
      if (wt0 == 2) {
        _recvOffFlag = false;
        recvSlotAuto =
            await nb01AutoSlot(code); // ㉖v122 带标签号：服务器原子占位锁格，连扫多框必得不同格
        if (recvSlotAuto == null) {
          // ㉖v120b 中止在放格这一步=流水/账本都不落库，杜绝"开关关了还扫上"的幽灵流水（11/07 现场 N26K030105 根因）
          if (mounted)
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(_recvOffFlag
                    ? "来料区已被管理员关闭（设置页「来料区启用」=关）——本筐未录入，请改用二楼正常采集入库或联系管理员"
                    : "来料区暂无空格位（已满或服务器不通）——请搬运清位或联网后重试"),
                backgroundColor: Colors.orange));
          _isSaving = false;
          return;
        }
      }
      final rec = ScanRecord(
        scanTime: DateTime.now(),
        workType: wt0,
        stationNo: wt0 == 0 ? st0 : null,
        groundLocation: wt0 == 1
            ? gl0
            : (wt0 == 2 ? recvSlotAuto : null), // ㉖v120 来料流水带自动格位（gl=NB04-*）
        goodsCode: code,
        remark: finalRemark,
        batchId: _currentBatchId!,
        containerType: ct0,
        //MES参数
        mesPartNo: mesPartNo,
        mesQty: mesQty,
        mesCreateTime: mesCreateTime,
      );
      await _isar.writeTxn(() async {
        await _isar.scanRecords.put(rec);
        // 扩展信息写入新表（同货码旧扩展记录先清掉，防作废重扫唯一索引冲突）
        await _isar.recordExtras.filter().goodsCodeEqualTo(code).deleteAll();
        final extraRec = RecordExtra(
          goodsCode: code,
          palletId: palletIdForSave,
          mesItemName: mesItemName,
          mesMitem: mesMitem,
          mesLotNo: mesLotNo,
          operator: Auth.user?.name ?? Auth.user?.username ?? "",
        );
        await _isar.recordExtras.put(extraRec);
        if (wt0 == 0 && st0 != null) {
          BatchInfo? batch = await _getCurrentBatch();
          if (batch != null) {
            List<String> mutableList = batch.usedStation.toList();

            if (!mutableList.contains(st0)) {
              mutableList.add(st0!);
              batch.usedStation = mutableList;
              await _isar.batchInfos.put(batch);
            }
          }
        }
      });
      LocalLog.op('扫码保存', code);
      await _scanSuccessAction(
          mesPartNo: rec.mesPartNo ?? "", qty: rec.mesQty ?? 0);
      _goodsInputCtrl.clear();
      final lastCtype = ct0; // ㉖⑬ 清空前捕获容器，供手动「提交任务」
      // ㉖v85c 清空前捕获地面选区：原自动落格分支读 gl0，但它在下方 setState 已被置空，
      // 条件恒为假=死代码（实测 10/23 宋明明选 H9 后流水只落粗码、账本无行）；与站台 autoCallSt 同款先捕获再传参
      final lastGroundZone = gl0 ?? "";
      setState(() {
        _selectedTags.clear(); //录入完成清空多选标签
        _retMode = false; // ㉖v122 退库勾选单次生效：本筐已按退料入账，自动关闭防下一筐普通新料被误豁免
        // ㉖v199b 重新上架不再入账即自关（11-17 批量回架实锤：一次勾只护一框，5 框连扫
        // 漏勾即撞"已在库"拦被迫强过+消位绕路）——改模式会话：勾一次持续生效，切模式即清
        // （_workType 切换处同款清理），误用方向有服务器闸兜底（在架框扫描查重各归各闸）
        _remarkInputCtrl.clear();
        if (!pallet0) {
          _containerType = null; // 新增：保存成功，容器类型取消选中
        }
        if (wt0 == 1 && !pallet0) {
          _selectedGroundLoc = null; // ✅人工模式，录入成功清空地面货位
        }
      });
      final autoCallSt = wt0 == 0 ? (st0 ?? "") : ""; // ⑳清空前捕获站台，供自动入库叫车
      if (wt0 == 0 && !pallet0) {
        setState(() {
          _selectedStation = null;
          _lastScanStation = autoCallSt.isEmpty ? null : autoCallSt; // ㉖ 手动提交回退
          _lastScanContainer = lastCtype;
        });
      }
      await _ledgerRegisterOnSave(code,
          wtSnap: wt0,
          palletSnap: pallet0,
          ctSnap: ct0,
          rsSnap: rs0 && wt0 == 0, // ㉖v198 重新上架快照透传：分配链要跳过"回吐地面现位"
          autoCallStation: autoCallSt,
          groundZone: lastGroundZone,
          recvSlot: recvSlotAuto); //顺手登记货位账本（选填，不影响采集主流程）；㉖v120 来料模式带自动格位
      scheduleScanPush(); //采集流水定时同步电脑数据库
      await _refreshRecord();
      await _refreshBatchStat();
      await _refreshPalletSummary();
      // ㉖v80 扫码链路降噪：成功不弹条（震动+零件号语音即反馈），错误/漏选提醒全保留
      //【修复】保存后重挂扫码框焦点：节点可能自认为仍有焦点但原生输入连接已断，
      //PDA扫码枪按键进不来；先 unfocus 释放，再隔一帧重新申请，强制重建输入连接
      _goodsFocusNode.unfocus();
      if (kAutoFocus) {
        // 第3档 自动聚焦开：保存后重挂焦点；关则交还用户手动点框，防软键盘反复弹
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && kAutoFocus) _goodsFocusNode.requestFocus();
            });
          }
        });
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("保存异常：${e.toString()}")));
    } finally {
      _isSaving = false;
    }
  }

  ///采集页顺手登记：保存成功时若填了「货位账本编码」，把本标签（整托含兄弟码）写入账本，并预约全量同步电脑。
  ///留空则不写账本，与改动前行为完全一致；编码格式不符或货位已被他人占用时只提示不写入。
  Future<void> _ledgerRegisterOnSave(String code,
      {required int wtSnap,
      required bool palletSnap,
      String? ctSnap, // ㉖v154 快照入参(必填，漏传即编译报错)：本函数在保存清界面之后才跑，读实时值会拿到被改写/清空的模式
      bool rsSnap = false, // ㉖v198 重新上架快照：自动分配须跳过"回吐地面现位"，给框分新货架格
      String autoCallStation = "",
      String groundZone = "",
      String? recvSlot}) async {
    try {
      if (recvSlot != null && recvSlot.isNotEmpty) {
        // ㉖v120 来料区登记模式：格位已由服务器 recv 权威分配，直接入账，不走手填/AUTO/picker 分支
        await _writeRecvLedger(code, recvSlot);
        return;
      }
      if (_ledgerLocCtrl.text.trim().toUpperCase() == 'AUTO') {
        //自动分配：先按零件号定货位并回填
        await _handleAutoLedger(code, reShelf: rsSnap);
      }
      var loc = _ledgerLocCtrl.text.trim().toUpperCase();
      if (loc == 'AUTO') return; //AUTO 分配失败的情形，不写账本
      if (loc.isEmpty && wtSnap == 1 && groundZone.isNotEmpty) {
        // 地面模式未填编码：在人选的区内由【服务器】原子分格并预占
        // ㉖v85c 读调用方清空前捕获的 groundZone（原读 _selectedGroundLoc 恒为空=死代码）
        // ㉖v163 分配改走服务器（旧本机算位在 5~30 秒推送防抖窗内会与另一台 PDA 分到同一格）；
        //      失败原因取服务器返回（旧文案把格数写死成"12 格位"，与各区排实际格数不符）
        final ar = await this.nb03AutoSlot(groundZone, code);
        final auto = ar[0], whyFail = ar.length > 1 ? ar[1] : '';
        if (auto.isEmpty) {
          if (mounted)
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(whyFail.isEmpty
                    ? "$groundZone 区无可分配格位，请在货位账本登记框手动指定其他区"
                    : "$whyFail——或手动指定其他区排"),
                backgroundColor: Colors.orange));
          return; // 未分到位即中止，不写账本（本筐保持未登记，可重扫）
        }
        loc = auto;
        if (mounted) setState(() => _ledgerLocCtrl.text = auto);
        // ㉖v80 降噪：分配信息不弹条（后续"✅已入账"内联条已含货位）
      }
      if (loc.isEmpty) {
        // ㉖v94h AGV模式货位留空=等同 AUTO 自动分配：旧版把自动分配绑架在"自动叫车开关"上——
        // 开关关着（现场常态：手动提交模式）时留空保存→不分配不写账本→"待入位"→提交任务被拦
        //（10/24 17:20 复盘：用户以为默认自动分配，实际只有自动叫车开着才分配；输 AUTO 或选位则正常）
        if (wtSnap == 0) {
          final recA = await _isar.scanRecords
              .filter()
              .goodsCodeEqualTo(code.toUpperCase())
              .findFirst();
          final auto = await nb02AutoAssign(recA?.mesPartNo ?? "",
              code: code.toUpperCase(), reShelf: rsSnap);
          if (auto == null) {
            if (mounted)
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text("货架已无空位：请手动登记货位后再「提交任务」"),
                  backgroundColor: Colors.orange));
            return;
          }
          loc = auto;
          if (mounted) setState(() => _ledgerLocCtrl.text = auto);
          // ㉖v80 降噪：联动分配信息不弹条（后续"✅已入账"内联条已含货位）；"货架已无空位"错误提醒保留
        } else {
          return;
        }
      }
      // ㉖v120d 认来料区格位 NB04-{区}-{排}-{格}（结构域：区A-H、排1-99、格1-999；范围上限=服务器参数 recvRows×recvCols，超限由服务器拒回）：一楼来料登记（地面模式+手填/选 NB04 位）直接入账=来料区库存
      if (!RegExp(r'^NB0[23]-[A-H]-\d{1,2}-(\d{1,3}|[1-4]F)$').hasMatch(loc) && // ㊲v338 地面格号放宽3位（E-11-100 实锤，格数上限200）
          !RegExp(r'^NB04-[A-H]-\d{2}-\d{3}$').hasMatch(loc)) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  "货位编码「$loc」格式不符（例 NB02-A-08-2F / NB03-B-13-07 / NB04-A-01-003），本筐未入账本"),
              backgroundColor: Colors.orange));
        return; //保留输入内容，改正后可直接重扫标签再保存
      }
      // ㉖v260 地面模式登记 NB04=按一楼来料入账（v120d 兼容路径保留），但必须显性提示：
      // 11-25 N26K250023 实锤此路径静默走过会产生 wt=1+gl=NB04 形似记录+账本原地不动（货位复用到账本现值=
      // "原地不动"入账），操作员全程无感、重扫还会触发连环作废——不堵路，但亮灯指路。
      if (wtSnap == 1 && loc.startsWith('NB04-')) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  "ℹ️ 货位是 NB04 来料区格——本筐按【一楼来料库存】入账（不是二楼入库）。若目的是转入二楼：采集里把货位改成二楼实际位置（地面模式直接输入 NB02-…，或 AGV 模式输 AUTO 分架位）后重存"),
              backgroundColor: Color(0xFF00897B),
              duration: Duration(seconds: 5)));
      }
      // ㉖v69c 模式与货位一致性闸：AGV站台模式目的地只能是 NB02 高架（AGV跑不到地面区），
      // 残留/误填的 NB03 地面码在此拦下，从源头杜绝"库位不在WMAS主档"叫车失败 + 账本污染
      if (wtSnap == 0 && loc.startsWith('NB03-')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  "AGV站台模式不能登记地面货位 $loc（AGV只到NB02高架）\n请点「选位」重选高架格或输 AUTO 自动分配"),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 5)));
          _ledgerLocCtrl.clear();
        }
        return;
      }
      // ㉖v289 模式↔货位族绑定补全（用户口径：来料登记=NB04、地面=NB03、AGV=NB02 各归各族）：
      // AGV 站台模式也不收 NB04——AGV 到不了一楼来料区，旧版只拦了 NB03 漏了 NB04（v69c 半张表）。
      // 残留/手填的 NB04 在 AGV 模式提交=叫车必败+账本错挂，源头拦下并指路。
      if (wtSnap == 0 && loc.startsWith('NB04-')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  "AGV站台模式不能登记来料区货位 $loc（AGV 只到二楼 NB02 高架，NB04 是一楼来料区）\n请输 AUTO 自动分架位，或点「选位」重选高架格"),
              backgroundColor: Colors.orange,
              duration: const Duration(seconds: 5)));
          _ledgerLocCtrl.clear();
        }
        return;
      }
      final ctype = ctSnap ??
          _lastScanContainer ??
          ""; // ㉖⑳ 修自动叫车不触发：本函数在保存清界面之后才被调用，须用扫码时快照的容器（与手动「提交任务」同口径）
      final oper = Auth.user?.name ?? Auth.user?.username ?? "采集页";
      final codes = <String>{code.toUpperCase()};
      if (palletSnap &&
          _currentPalletId != null &&
          _currentPalletId!.isNotEmpty) {
        final mates = await _isar.recordExtras
            .filter()
            .palletIdEqualTo(_currentPalletId!)
            .findAll();
        codes.addAll(mates.map((m) => m.goodsCode.toUpperCase())); //同托多码共用一个货位
      }
      //占用核对：该货位上不属于本托/本码的其他标签才算冲突
      // ㉖v82c 先清本机拼接幽灵行（"A; B; C"导入时代遗留，服务器早已拆单码/出库）：
      // 幽灵行占着空位→本地占用检查误报"已登记给 A; B; C"挡住正常入账（实测 B-02-3F 事故）
      final ghosts0 = (await _isar.shelfPlacements.where().findAll())
          .where((p) => p.goodsCode.contains(';') || p.goodsCode.contains('；'))
          .toList();
      if (ghosts0.isNotEmpty) {
        await _isar.writeTxn(() async {
          await _isar.shelfPlacements
              .deleteAll(ghosts0.map((e) => e.id).toList());
        });
      }
      var prior =
          await _isar.shelfPlacements.filter().locEqualTo(loc).findAll();
      // ㉖v225 同件兄弟豁免（11-23 N26J220047 实锤：拆托时目标格住着同托兄弟框 220042，
      // 旧 foreign 只认"本批 codes"，把同托/同零件号兄弟当外人拦死，拆框登记被误拒"本筐未入账本"）。
      // 口径与服务器互斥闸逐字对齐：同货位+同零件号=同框（server.js ledgerSync 撞格闸），不算 foreign。
      final _pnMap = <String, String>{}; // 大写码→零件号（本批+占位框按需补查）
      Future<String> _pnLookup(String c) async {
        if (_pnMap.containsKey(c)) return _pnMap[c]!;
        var _pn =
            (await _isar.labelInfos.filter().goodsCodeEqualTo(c).findFirst())
                    ?.partNo ??
                "";
        if (_pn.isEmpty) {
          for (final rr in await _isar.scanRecords
              .filter()
              .goodsCodeEqualTo(c)
              .findAll()) {
            if (!rr.isCancel && (rr.mesPartNo ?? "").isNotEmpty) {
              _pn = rr.mesPartNo!;
              break;
            }
          }
        }
        _pnMap[c] = _pn.toUpperCase();
        return _pnMap[c]!;
      }

      for (final c in codes) {
        await _pnLookup(c);
      }
      final _selfPns = <String>{
        for (final c in codes)
          if ((_pnMap[c] ?? "").isNotEmpty) _pnMap[c]!
      };
      // ㉖v233 落位豁免收紧（用户 11-23 实锤 210 版：拆框弹层生效、两框托号已清，但重采又叠回
      //   同一格并静默成功——v225"同件=同框"豁免把已拆框放行成合框，拆了等于没拆）。
      //   新判据=账本框键语义：同件豁免仅当存在【共同非空托号】（codes 内托号全非空且同一个）
      //   才成立——有托号身份才允许合框；已拆出（托号空）或未登记托号的独立框，同件也不放行。
      //   不用声明队列 _kLedgerSplit 做判据：push 成功即清队列，拆后再扫一次判据就消失（时序洞）。
      final _pidMap = <String, String>{};
      for (final c in codes) {
        String pidv =
            (await _isar.recordExtras.filter().goodsCodeEqualTo(c).findAll())
                    .map((e) => e.palletId.trim().toUpperCase())
                    .firstWhere((s) => s.isNotEmpty, orElse: () => "") ??
                "";
        if (pidv.isEmpty) {
          pidv =
              (await _isar.labelInfos.filter().goodsCodeEqualTo(c).findFirst())
                      ?.palletId
                      .trim()
                      .toUpperCase() ??
                  "";
        }
        _pidMap[c] = pidv;
      }
      final _pids = _pidMap.values.where((s) => s.isNotEmpty).toSet();
      final _samePid = _pids.length == 1 && _pids.length == _pidMap.length;
      // ㉖v289 地面模式 NB04 硬闸（11-28 N26K280184 实锤：刘向轩想转入二楼却在地面模式提交了
      // NB04 格位→服务器 v120d 兼容路径静默按来料区入账、货"没离开一楼"，全链路还把它渲染成
      // "二楼转入成功"假象）。地面=人工摆放，NB04 是一楼来料区不是摆放目的地：保存前拦下并指路，
      // 比事后看橙条猜谜人性化。recv 分支(来料登记)与本闸无关——它在上面已 return。
      if (wtSnap == 1 && loc.startsWith('NB04-')) {
        final dc2 = context;
        if (dc2.mounted)
          await showDialog(
              context: dc2,
              builder: (dc) => AlertDialog(
                      icon: const Icon(Icons.place_outlined,
                          color: Color(0xFFE65100), size: 34),
                      title: const Text("这个位置是一楼来料区"),
                      content: Text(
                          "「人工地面摆放」的货位填的是 $loc——来料区格位是一楼登记产生的，不是摆放目的地，保存不会把货转上二楼。\n\n· 货已搬上二楼：仍在采集里办转入——地面模式把货位改成二楼实际位置（NB02-… 直接输入，选位面板只开地面格）后重存；或切 AGV 站台模式输 AUTO 自动分架位\n· 货还在一楼：无需操作，等搬上楼后再采集转入",
                          style: const TextStyle(fontSize: 13)),
                      actions: [
                        FilledButton(
                            onPressed: () => Navigator.pop(dc),
                            child: const Text("知道了，回去改"))
                      ]));
        _ledgerLocCtrl.clear(); // ㉖v289 拦下即清框：防误填的 NB04 经"整托多码复用同位"（登记成功不清框的
        // 特性）流到同托下一个标签——错值一次都不许复用
        return; // 不写账本不写流水：脏数据源头掐断
      }
      List<ShelfPlacement> _calcForeign(List<ShelfPlacement> _prior) => _prior
              .where((p) => !codes.contains(p.goodsCode.toUpperCase()))
              .where((p) {
            final _fpn = _pnMap[p.goodsCode.toUpperCase()] ?? "";
            return _fpn.isEmpty || !_selfPns.contains(_fpn) || !_samePid;
          }).toList();
      var foreign = _calcForeign(prior);
      if (foreign.isNotEmpty) {
        // 本机数据可能整体过期：强制与服务器对齐一次再复查，避免拿旧缓存误拦
        await ledgerPullMerge(force: true);
        prior = await _isar.shelfPlacements.filter().locEqualTo(loc).findAll();
        for (final p in prior) {
          await _pnLookup(p.goodsCode.toUpperCase()); // 拉取后新进占位框补零件号
        }
        foreign = _calcForeign(prior);
      }
      if (foreign.isNotEmpty) {
        // ㉖v291 拦截必上报（用户问"为什么不上报服务器"：旧版只本地弹条，服务端全盲）：
        // 写"拦截"类审计（uploadErrs 白名单含拦截）+本地留痕，随下轮上报进 errLogs 网页可查
        LocalLog.op('拦截',
            '合放拦截 $loc 已有框${foreign.first.goodsCode} 本筐${codes.join("/")} 非同托不可合放（自动分格撞账本推送盲窗时也会走到这里，v291服务端分格已补流水证据层）');
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  "$loc 已有框 ${foreign.first.goodsCode}，本筐未入账本——非同托不可合放一格（已拆出的框须单独一个空格），请点「选位」另选空格"),
              backgroundColor: Colors.orange));
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      await _isar.writeTxn(() async {
        for (final c in codes) {
          final olds = await _isar.shelfPlacements
              .filter()
              .goodsCodeEqualTo(c)
              .findAll();
          await _isar.shelfPlacements.deleteAll(olds.map((e) => e.id).toList());
          await _isar.shelfPlacements.put(ShelfPlacement()
            ..goodsCode = c
            ..loc = loc
            ..container = ctype
            ..operator = oper
            ..assignedAt = now);
        }
      });
      if (wtSnap == 1) {
        // 采集流水地面位置升级为完整格位编码（原来只有 B13 区）；整托兄弟码一并更新
        // ㉖v246 修重采框作业位置漏升级：旧版 recsG 按插入序取"第一条未作废"就 break，重采码
        //   (有历史未作废记录)被升级的是最早那条、本次新记录原地留粗区码(F7)——账本已在完整格位
        //   而作业位置显粗码自相矛盾(用户 11-24 实拍 J210016)。改:只升级"最新未作废"那条(代表
        //   本次有效流水)，历史条目保留各自当时真实作业位置不篡改。
        for (final cG in codes) {
          final recsG =
              await _isar.scanRecords.filter().goodsCodeEqualTo(cG).findAll();
          ScanRecord? cur;
          for (final rg in recsG) {
            if (rg.isCancel) continue;
            if (cur == null || rg.scanTime.isAfter(cur.scanTime)) cur = rg;
          }
          if (cur != null && cur.groundLocation != loc) {
            cur.groundLocation = loc;
            final fixRec =
                cur; // 外层判空后局部非空副本：闭包捕获可空变量在写事务内被提升为可空，直传报 argument_type_not_assignable
            await _isar.writeTxn(() => _isar.scanRecords.put(fixRec));
          }
        }
      }
      await ledgerUnmarkDeleted(codes); //重新登记→撤销本地墓碑，别台PDA拉取后复活本位
      if (!palletSnap) _ledgerLocCtrl.clear(); //登记成功后才清；整托多码保留复用同位
      _scheduleLedgerSync();
      // ㉖v80 扫码链路降噪：登记成功改内联提示条（原弹条盖住扫码视线）
      if (mounted)
        setState(() => _autoCallTip = "✅ 已入账 $loc（${codes.length} 码）");
      // ⑳扫码自动入库：账本登记成功后触发；校验链与手动提交一致，失败不影响账本
      if (wtSnap == 0 &&
          autoCallStation.isNotEmpty &&
          loc.startsWith('NB02-') &&
          ctype.isNotEmpty &&
          await WmasConfig.autoCallEnabled()) {
        if (palletSnap) {
          if (mounted)
            setState(() => _autoCallTip = "ℹ️ 整托模式：扫完点「结束本托」→「结托并叫车」一步到位");
          // ㉖v80 降噪：整托提示已有常驻内联条，不再弹条；㉖v85d 引导改为结托叫车一体
        } else {
          await _autoCallInbound(autoCallStation, loc, ctype);
        }
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text("账本登记异常：$e（采集记录已保存）"),
            backgroundColor: Colors.orange));
    }
  }

  /// ㉖v120 来料区登记模式专用入账：格位已由服务器 recv 权威分配（nb01AutoSlot），
  /// 本机落 shelfPlacements（loc=NB04-*，容器默认筐）→ 走同款账本推送链（mv=登记/src=来料区 由 workType==2 派生）。
  /// 两台 PDA 同刻抢同格由服务器货位互斥闸拒回点名，本机弹窗提示重扫即可。
  Future<void> _writeRecvLedger(String code, String slot) async {
    final oper = Auth.user?.name ?? Auth.user?.username ?? "来料登记";
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await _isar.writeTxn(() async {
      final olds = await _isar.shelfPlacements
          .filter()
          .goodsCodeEqualTo(code.toUpperCase())
          .findAll();
      await _isar.shelfPlacements.deleteAll(olds.map((e) => e.id).toList());
      await _isar.shelfPlacements.put(ShelfPlacement()
        ..goodsCode = code.toUpperCase()
        ..loc = slot
        ..container = "筐"
        ..operator = oper
        ..assignedAt = nowMs);
    });
    await ledgerUnmarkDeleted([code.toUpperCase()]);
    _scheduleLedgerSync();
    if (mounted) setState(() => _autoCallTip = "✅ 已入来料区 $slot（来料区库存+1）");
  }

  ///账本同步防抖（已升级为全局助手，支持发料/出库远程触发）
  /// ㉖v295 保存后即时增量推（30秒→1秒）：主采集保存路径原30秒防抖=服务器读账本裁决的
  /// 事实黑洞（11-28 E-09-29 撞格案回放：297保存后账本30秒才到，301分格见空格→撞格→橙条→NB04残留；
  /// v291流水证据层自身也有15秒盲区，本刀把账本盲区压到≈1秒正好补上）。增量载荷实测3行=7ms，
  /// 走既有调度器（单飞+pending+重试），15秒防抖/5分钟全量/三处强推/延迟复核一律不动。
  void _scheduleLedgerSync() => scheduleLedgerPush(seconds: 1);
  //【优化一：数字转编码 5→NB02-CK-05】
  Future<void> onStationTap(int stationNum) async {
    final batch = await _getCurrentBatch();
    if (batch == null) return;
    String stationCode = "NB02-CK-${stationNum.toString().padLeft(2, "0")}";
    if (batch.usedStation.contains(stationCode)) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("${stationNum}号站台已使用，无法选择！")));
      }
      return;
    }
    setState(() {
      _selectedStation = stationCode;
    });
  }

  void _selectGroundLoc(int num) {
    setState(() {
      _selectedGroundLoc = "${_curLocGroup}${num}";
    });
  }

  // ㉖v52 本批次记录：全链路映射预取 + 批内搜索筛选状态
  Map<String, RecordExtra> _recEx = {};
  Map<String, String> _recLoc = {};
  Set<String> _recOut = {};
  String _recQ = "", _recF = "";

  Future<void> _refreshRecord() async {
    if (_currentBatchId == null) return;
    List<ScanRecord> all = await _isar.scanRecords
        .filter()
        .batchIdEqualTo(_currentBatchId!)
        .findAll();
    all.sort((a, b) => b.scanTime.compareTo(a.scanTime));
    final ex = await _extraMapOf(_isar);
    final lm = await _locMapOf(_isar);
    final oc = await _outCodesOf(_isar, await RequisitionCache.loadIssued());
    //【修复BUG：此处强制setState，保证数据变更立刻刷新界面，解决保存成功看不到记录】
    setState(() {
      _recordList = all;
      _recEx = ex;
      _recLoc = lm;
      _recOut = oc;
      _histInvalidate(); // ㉖v52 扫码/作废/恢复都会走到这里：历史批次聚合缓存同步失效
    });
  }

  //====修改：支持多批次合并导出｜改动2：函数改为异步，移除同步查询｜整托：托号列+汇总段
  Future<String> _generateCsvText({List<String>? targetBatchIds}) async {
    String csvField(String v) {
      //含逗号/引号的字段加引号转义，保证台账不串列
      if (v.contains(",") || v.contains("\""))
        return "\"${v.replaceAll("\"", "\"\"")}\"";
      return v;
    }

    String header =
        "采集时间,作业类型,站台编号,地面货位编码,容器类型,货物标签,备注,记录状态,MES零件号,MES数量,MES生产日期,托号\n";

    String content = header;
    List<ScanRecord> targetRecords = [];
    if (targetBatchIds != null && targetBatchIds.isNotEmpty) {
      for (var bid in targetBatchIds) {
        final list =
            await _isar.scanRecords.filter().batchIdEqualTo(bid).findAll();
        targetRecords.addAll(list);
      }
    } else {
      targetRecords = _recordList;
    }
    targetRecords.sort((a, b) => a.scanTime.compareTo(b.scanTime));
    //预取所有扩展信息（托号/物料名）
    final extras = await _isar.recordExtras.where().findAll();
    final Map<String, RecordExtra> extraMap = {
      for (var e in extras) e.goodsCode: e
    };
    for (var r in targetRecords) {
      String timeStr = r.scanTime.toString().substring(0, 19);
      String wt = r.workType.toString();
      String st = r.stationNo ?? "";
      String gl = r.groundLocation ?? "";
      String container = r.containerType ?? "";

      String code = r.goodsCode;
      String rem = r.remark;
      String statusText = r.isCancel ? "作废" : "正常";
      String pn = r.mesPartNo ?? "";
      String qty = r.mesQty?.toString() ?? "";
      String pd = r.mesCreateTime ?? "";
      String pid = extraMap[code]?.palletId ?? "";
      content +=
          "$timeStr,$wt,$st,$gl,$container,$code,$rem,$statusText,$pn,$qty,$pd,$pid\n";
    }
    // ===== 整托汇总段：一行 = 托(货位)+零件号；同零件号多码标签号拼接、数量累加 =====
    final Map<String, List<ScanRecord>> palletGroups = {};
    for (final r in targetRecords) {
      if (r.isCancel) continue;
      final pid = extraMap[r.goodsCode]?.palletId ?? "";
      if (pid.isEmpty) continue;
      palletGroups.putIfAbsent(pid, () => []).add(r);
    }
    if (palletGroups.isNotEmpty) {
      content += "\n===整托汇总(一行=托+零件号)===\n";
      content += "托号,作业类型,站台编号,地面货位编码,容器类型,零件号,物料名称,框数,标签号(分号分隔),数量合计\n";
      final keys = palletGroups.keys.toList()..sort();
      for (final pid in keys) {
        final rs = palletGroups[pid]!
          ..sort((a, b) => a.scanTime.compareTo(b.scanTime));
        // 同托内按零件号再分组
        final Map<String, List<ScanRecord>> byPart = {};
        for (final r in rs) {
          final pn =
              (r.mesPartNo?.isNotEmpty ?? false) ? r.mesPartNo! : "未知(MES未查到)";
          byPart.putIfAbsent(pn, () => []).add(r);
        }
        for (final entry in byPart.entries) {
          final rowsOfPart = entry.value;
          final codes = rowsOfPart.map((e) => e.goodsCode).join("；");
          final names = rowsOfPart
              .map((e) => extraMap[e.goodsCode]?.mesItemName ?? "")
              .where((e) => e.isNotEmpty)
              .toSet()
              .join("；");
          final totalQty =
              rowsOfPart.fold<double>(0, (s, e) => s + (e.mesQty ?? 0));
          final loc0 = rowsOfPart.first;
          content +=
              "${csvField(pid)},${loc0.workType},${csvField(loc0.stationNo ?? "")},${csvField(loc0.groundLocation ?? "")},${csvField(loc0.containerType ?? "")},${csvField(entry.key)},${csvField(names)},${rowsOfPart.length},${csvField(codes)},${_fmtQty(totalQty)}\n";
        }
      }
    }
    // ===== 整托末段子表：主表同12列，按托聚合一行 =====
    content += _buildPalletAggCsv(targetRecords, extraMap);
    return content;
  }

  Future<void> _saveCsvToFile({List<String>? batchIds}) async {
    String csvText = await _generateCsvText(targetBatchIds: batchIds);
    final dir = await getExternalStorageDirectory();
    if (dir == null) return;
    String suffix = batchIds != null ? "多批次合并" : (_currentBatchId ?? "");
    String filePath = "${dir.path}/采集_${suffix}.csv";
    File file = File(filePath);
    await file.writeAsString(csvText, encoding: utf8);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("文件已保存：$filePath")));
    }
  }

  Future<String?> _getLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
      );
      for (var interface in interfaces) {
        final name = interface.name.toLowerCase();
        if (name.contains('rmnet') || name.contains('mobile')) continue;
        for (var addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4) {
            return addr.address;
          }
        }
      }
    } catch (e) {
      debugPrint("获取网卡IP异常:$e");
    }
    return null;
  }

  Future<void> startWebService() async {
    if (_webServiceRunning) return;
    // 读本机网卡 IP 无需附近设备权限（那是扫描其他设备用的），直接取 IP：
    final ip = await _getLocalIp();
    if (ip == null) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("未获取到局域网IP，请确认已连接WiFi，并关闭移动数据")));
      return;
    }
    _localIpAddress = ip;
    // ===== 网页门户：批次列表 / 任意批次下载 / 基准CSV上传（原"一律返回当前批次CSV"已升级） =====
    final handler = createCollectWebService(
      csvForBatches: (ids) =>
          _generateCsvText(targetBatchIds: ids.isEmpty ? null : ids),
      currentBatchId: () => _currentBatchId,
    );
    try {
      _webServer = await shelf_io.serve(handler, "0.0.0.0", _webPort);
      setState(() {
        _webServiceRunning = true;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("传输服务已开启，地址：http://${ip}:${_webPort}")));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("端口启动失败：${e.toString()}，请使用复制导出模式")));
      }
      return;
    }
  }

  Future<void> stopWebService() async {
    if (_webServer != null) {
      await _webServer!.close();
      _webServer = null;
    }
    setState(() {
      _webServiceRunning = false;
      _localIpAddress = null;
    });
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text("局域网传输服务已关闭")));
    }
  }

  void _openCameraScan() async {
    final code = await cameraScanDialog(context,
        valid: (c) => labelFormatErr(c) == null);
    if (code != null && code.trim().isNotEmpty) {
      await _saveRecord(code.trim());
    }
  }

  Widget _buildStationPanel() {
    return FutureBuilder<BatchInfo?>(
      future: _getCurrentBatch(),
      builder: (ctx, snapshot) {
        List<String> used = snapshot.data?.usedStation ?? [];
        // ㉖ 12个站台(含启用一二三四号台)，三行每行4个：[1,2,3,4] / [5,6,7,8] / [9,10,11,12]
        final List<List<int>> stationRows = [
          [1, 2, 3, 4],
          [5, 6, 7, 8],
          [9, 10, 11, 12]
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: stationRows
              .map((rowStationList) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: rowStationList
                        .map((num) {
                          String stationCode =
                              "NB02-CK-${num.toString().padLeft(2, "0")}";
                          bool locked = used.contains(stationCode);
                          bool selected = _selectedStation == stationCode;
                          return SizedBox(
                            width: 80,
                            height: 64,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: locked
                                      ? Colors.amber.shade600
                                      : (selected
                                          ? Color(0xFF515BD4)
                                          : Colors.white),
                                  foregroundColor:
                                      selected ? Colors.white : Colors.black87,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                  elevation: 2),
                              onPressed:
                                  locked ? null : () => onStationTap(num),
                              child:
                                  Text("$num号", style: TextStyle(fontSize: 18)),
                            ),
                          );
                        })
                        .toList()
                        .cast<Widget>(),
                  ),
                );
              })
              .toList()
              .cast<Widget>(),
        );
      },
    );
  }

  Widget _buildGroundLocPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        //【A~H区域选择：横向滚动】
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _locGroup
                .map((g) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(g),
                        selected: _curLocGroup == g,
                        onSelected: (s) => setState(() => _curLocGroup = g),
                      ),
                    ))
                .toList()
                .cast<Widget>(),
          ),
        ),
        const SizedBox(height: 8),
        // ========= 货位数字区域：横向滚动 + 两行布局 =========
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 第一行：1~9
              Row(
                children: List.generate(9, (i) {
                  int n = i + 1;
                  String locCode = "$_curLocGroup$n";
                  bool isSelected = _selectedGroundLoc == locCode;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: SizedBox(
                      width: 42,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              isSelected ? Color(0xFF515BD4) : Colors.white,
                          foregroundColor:
                              isSelected ? Colors.white : Colors.black,
                          elevation: 2,
                        ),
                        onPressed: () => _selectGroundLoc(n),
                        child: Text("$n", style: TextStyle(fontSize: 16)),
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 6),
              // 第二行：10~18
              Row(
                children: List.generate(9, (i) {
                  int n = i + 10;
                  String locCode = "$_curLocGroup$n";
                  bool isSelected = _selectedGroundLoc == locCode;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: SizedBox(
                      width: 42,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              isSelected ? Color(0xFF515BD4) : Colors.white,
                          foregroundColor:
                              isSelected ? Colors.white : Colors.black,
                          elevation: 2,
                        ),
                        onPressed: () => _selectGroundLoc(n),
                        child: Text("$n", style: TextStyle(fontSize: 16)),
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text("已选货位：${_selectedGroundLoc ?? "未选择"}")
      ],
    );
  }

  Widget _buildContainerButton(
      {required String showText, required String dbValue}) {
    bool selected = _containerType == dbValue;
    return SizedBox(
      height: 48,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: selected ? Color(0xFF515BD4) : Colors.white,
          foregroundColor: selected ? Colors.white : Colors.black87,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          elevation: 2,
        ),
        onPressed: () {
          setState(() {
            if (_containerType == dbValue) {
              _containerType = null;
            } else {
              _containerType = dbValue;
            }
          });
        },
        child: Text(showText, style: TextStyle(fontSize: 15)),
      ),
    );
  }

  //【㉖v52 本批次采集记录重做：借鉴网页流水的紧凑行 + 全链路状态（在架/已出库/托组/作废）+ 批内搜索筛选】
  String _recStatusOf(ScanRecord r) {
    if (r.isCancel) return "cx";
    final gc = r.goodsCode.toUpperCase();
    // ㉖v201 在架权威=账本（与统计口径 _slot、库存页 v98c/v103 同序）：账本(_recLoc)命中即在架。
    // 旧版先判 _recOut——出库台账只增不减，导致"出过库又重新入库/移回"的框永远显🟧已出库
    // （现场实锤：5 框都带"现NB02-E-xF"当前位置却标橙，误导）。出库历史仅在账本已无此框时才成立。
    if (_recLoc.containsKey(gc)) return "shelf";
    if (_recOut.contains(gc)) return "out";
    return "wait";
  }

  Widget _buildRecordList() {
    if (_recordList.isEmpty) {
      return const Padding(
          padding: EdgeInsets.all(20),
          child: Center(
              child: Text("本批次暂无采集记录", style: TextStyle(color: Colors.grey))));
    }
    final k = _recQ.trim().toLowerCase();
    int nShelf = 0, nOut = 0, nCx = 0, nWait = 0;
    for (final r in _recordList) {
      final s = _recStatusOf(r);
      if (s == "shelf")
        nShelf++;
      else if (s == "out")
        nOut++;
      else if (s == "cx")
        nCx++;
      else
        nWait++;
    }
    var list = _recordList;
    if (k.isNotEmpty) {
      list = list
          .where((r) =>
              r.goodsCode.toLowerCase().contains(k) ||
              (r.mesPartNo ?? "").toLowerCase().contains(k) ||
              r.remark.toLowerCase().contains(k) ||
              (_recEx[r.goodsCode.toUpperCase()]?.mesItemName ?? "")
                  .toLowerCase()
                  .contains(k))
          .toList();
    }
    if (_recF == "shelf")
      list = list.where((r) => _recStatusOf(r) == "shelf").toList();
    else if (_recF == "out")
      list = list.where((r) => _recStatusOf(r) == "out").toList();
    else if (_recF == "cx") list = list.where((r) => r.isCancel).toList();
    Widget chip(String key, String txt, Color c) => ChoiceChip(
        label: Text(txt,
            style: TextStyle(
                fontSize: 10.5, color: _recF == key ? Colors.white : c)),
        selected: _recF == key,
        showCheckmark: false,
        selectedColor: c,
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        onSelected: (_) => setState(() => _recF = _recF == key ? "" : key));
    final shown = list.take(60).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Expanded(
                  child: TextField(
                onChanged: (v) => setState(() => _recQ = v),
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                    hintText: "本批内搜 标签/零件/物料/备注",
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    prefixIcon: const Icon(Icons.search, size: 17),
                    suffixIcon: _recQ.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear, size: 15),
                            onPressed: () => setState(() => _recQ = "")),
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8))),
              )),
            ])),
        Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              chip("shelf", '🟩在架$nShelf', const Color(0xFF2E7D32)),
              chip("out", '🟧已出库$nOut', Colors.deepOrange),
              if (nWait > 0) chip("wait", '⬜未入位$nWait', Colors.blueGrey),
              chip("cx", '✖作废$nCx', Colors.red),
            ])),
        if (shown.isEmpty)
          const Padding(
              padding: EdgeInsets.all(16),
              child: Center(
                  child: Text("没有符合条件的记录",
                      style: TextStyle(color: Colors.grey, fontSize: 12.5))))
        else
          ...shown.map((r) {
            final gc = r.goodsCode.toUpperCase();
            final ex = _recEx[gc];
            final st = _recStatusOf(r);
            final pid = ex?.palletId ?? "";
            final pn = (r.mesPartNo ?? "").trim();
            final nm = ex?.mesItemName ?? "";
            final lot =
                lotFromPrintDate(r.mesCreateTime ?? "", ex?.mesLotNo ?? "");
            final pos = r.workType == 0
                ? (r.stationNo ?? "?")
                : (r.groundLocation ?? "?");
            final curLoc = _recLoc[gc] ?? "";
            final stTag = st == "cx"
                ? const Text("✖作废",
                    style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.red,
                        fontWeight: FontWeight.w600))
                : st == "out"
                    ? const Text("🟧已出库",
                        style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.deepOrange,
                            fontWeight: FontWeight.w600))
                    : st == "shelf"
                        ? const Text("🟩在架",
                            style: TextStyle(
                                fontSize: 10.5,
                                color: Color(0xFF2E7D32),
                                fontWeight: FontWeight.w600))
                        : const Text("⬜待入位",
                            style: TextStyle(
                                fontSize: 10.5, color: Colors.blueGrey));
            return Container(
              margin: const EdgeInsets.symmetric(vertical: 3),
              padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
              decoration: BoxDecoration(
                  color: st == "cx" ? Colors.red.shade50 : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: st == "cx"
                          ? Colors.red.shade200
                          : const Color(0xFFE8EAF2))),
              child: Row(children: [
                Expanded(
                  child: InkWell(
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ScanRecordDetailPage(record: r))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Flexible(
                              child: Text(r.goodsCode,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      decoration: st == "cx"
                                          ? TextDecoration.lineThrough
                                          : null,
                                      color: st == "cx"
                                          ? Colors.red.shade400
                                          : Colors.black87))),
                          const SizedBox(width: 6),
                          stTag,
                        ]),
                        Text(
                            "${pn.isEmpty ? "⚠️MES未查到" : pn + (nm.isEmpty ? "" : " $nm")}" +
                                (r.mesQty != null
                                    ? " · ${_fmtBatchQty(r.mesQty!)}件"
                                    : "") +
                                (lot.isNotEmpty ? " · 批$lot" : "") +
                                (pid.isNotEmpty ? " · 托$pid" : ""),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11,
                                color: pn.isEmpty
                                    ? Colors.orange.shade800
                                    : Colors.blueGrey)),
                        Text(
                            "${r.containerType ?? "未选容器"} · $pos" +
                                (curLoc.isNotEmpty && curLoc != pos
                                    ? " · 现$curLoc"
                                    : "") +
                                (r.remark.isNotEmpty ? " · ${r.remark}" : "") +
                                " · ${r.scanTime.toString().substring(11, 16)}",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10.5, color: Colors.grey.shade600)),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(44, 36),
                      foregroundColor: r.isCancel ? Colors.green : Colors.red),
                  onPressed: () async {
                    if (!r.isCancel) {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text("作废本条采集"),
                          content: Text(
                              "作废 = 业务失效但留痕可恢复（不物理删除）。\n\n若该标签本批次仅此一条生效采集：同步从货位账本拣下（消账）、释放占用站台、解除全局防重（可重新扫码纠错）。\n\n标签 ${r.goodsCode}"),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text("取消")),
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text("确认作废",
                                    style: TextStyle(color: Colors.red))),
                          ],
                        ),
                      );
                      if (confirm != true) return;
                      await scanRecordCancel(_isar, r);
                    } else {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text("恢复本条采集"),
                          content: Text(
                              "恢复为生效记录；若作废期间已消账，将按原货位重新登记账本。\n\n标签 ${r.goodsCode}"),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text("取消")),
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text("确认恢复",
                                    style: TextStyle(color: Colors.green))),
                          ],
                        ),
                      );
                      if (confirm != true) return;
                      await scanRecordRestore(_isar, r);
                    }
                    await _refreshRecord();
                    await _refreshBatchStat();
                  },
                  child: Text(r.isCancel ? "恢复" : "作废",
                      style: const TextStyle(fontSize: 12.5)),
                ),
              ]),
            );
          }),
        if (list.length > 60)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Center(
                  child: Text("仅显示最近 60 条（共 ${list.length}），完整记录点上方批次号进详情",
                      style: TextStyle(
                          fontSize: 11, color: Colors.grey.shade600)))),
      ],
    );
  }

  //====㉖v52 历史批次页重做：一次聚合全链路指标（借鉴网页批次统计），搜索+筛选+KPI，卡片信息密度对齐实际作业====
  Widget _buildHistoryBatchPage() {
    return FutureBuilder<Map<String, dynamic>>(
      future: _loadBatchAgg(),
      builder: (ctx, snap) {
        if (snap.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        if (snap.hasError)
          return Center(
              child: Text("加载失败：${snap.error}",
                  style: const TextStyle(color: Colors.red)));
        final data = snap.data!;
        final aggOf = data["agg"] as Map<String, BatchAgg>;
        var batches = (data["batches"] as List<BatchInfo>)
            .where((b) => b.taskKind == 0)
            .toList();
        batches.sort((a, b) => b.createTime.compareTo(a.createTime)); // 最新在上
        // 搜索 + 状态筛选
        final k = _histQ.trim().toLowerCase();
        if (k.isNotEmpty) {
          batches = batches.where((b) {
            final a = aggOf[b.batchId];
            return b.batchId.toLowerCase().contains(k) ||
                b.batchRemark.toLowerCase().contains(k) ||
                (a != null &&
                    a.partNos.any((p) => p.toLowerCase().contains(k))) ||
                (a != null &&
                    a.records
                        .any((r) => r.goodsCode.toLowerCase().contains(k)));
          }).toList();
        }
        final doing = batches.where((b) => !b.isArchived).length;
        final archAll = batches.where((b) => b.isArchived).length;
        // KPI 随搜索后集合统计（与列表所见一致）；再套状态筛选得 shown
        int tRecords = 0,
            tBoxes = 0,
            tPallets = 0,
            tOnShelf = 0,
            tShipped = 0,
            tNoMes = 0;
        double tQty = 0;
        for (final b in batches) {
          final a = aggOf[b.batchId];
          if (a == null) continue;
          tRecords += a.valid;
          tBoxes += a.boxes;
          tPallets += a.pallets;
          tOnShelf += a.onShelf;
          tShipped += a.shipped;
          tNoMes += a.noMes;
          tQty += a.qtySum;
        }
        if (_histF == "doing")
          batches = batches.where((b) => !b.isArchived).toList();
        else if (_histF == "arch")
          batches = batches.where((b) => b.isArchived).toList();
        final shown = _histExpand ? batches : batches.take(15).toList();
        Widget chip(String key, String txt, Color c) => ChoiceChip(
            label: Text(txt,
                style: TextStyle(
                    fontSize: 11, color: _histF == key ? Colors.white : c)),
            selected: _histF == key,
            showCheckmark: false,
            selectedColor: c,
            labelPadding: const EdgeInsets.symmetric(horizontal: 5),
            onSelected: (_) =>
                setState(() => _histF = _histF == key ? "" : key));
        return Column(
          children: [
            // KPI 汇总条
            Container(
                width: double.infinity,
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                child: Wrap(spacing: 7, runSpacing: 5, children: [
                  _kpiMini(
                      '${batches.length}',
                      '批次${_histQ.isNotEmpty || _histF.isNotEmpty ? "·筛" : ""}',
                      const Color(0xFF515BD4)),
                  _kpiMini('$tRecords', '有效记录', const Color(0xFF00897B)),
                  _kpiMini('$tBoxes', '框', const Color(0xFF3949AB)),
                  if (tPallets > 0)
                    _kpiMini('$tPallets', '整托', const Color(0xFF7B1FA2)),
                  _kpiMini(_fmtBatchQty(tQty), '件数', const Color(0xFF2E7D32)),
                  _kpiMini('$tOnShelf', '在架', const Color(0xFF43A047)),
                  _kpiMini('$tShipped', '已出库', Colors.deepOrange),
                  if (tNoMes > 0)
                    _kpiMini('$tNoMes', 'MES缺失', const Color(0xFFE53935)),
                ])),
            // 搜索 + 筛选 + 全选
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: Row(children: [
                Expanded(
                    child: TextField(
                  onChanged: (v) => setState(() => _histQ = v),
                  decoration: InputDecoration(
                      hintText: "搜批次号/备注/零件号/标签号",
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      prefixIcon: const Icon(Icons.search, size: 19),
                      suffixIcon: _histQ.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear, size: 17),
                              onPressed: () => setState(() => _histQ = "")),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8))),
                )),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Row(children: [
                chip("doing", '进行中 $doing', const Color(0xFF4056D6)),
                const SizedBox(width: 6),
                chip("arch", '已归档 $archAll', Colors.grey),
                const Spacer(),
                Checkbox(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  value: batches.isNotEmpty &&
                      _selectedBatchIds.length == batches.length,
                  onChanged: (sel) => setState(() {
                    _selectedBatchIds = sel == true
                        ? batches.map((b) => b.batchId).toList()
                        : [];
                  }),
                ),
                const Text("全选", style: TextStyle(fontSize: 12.5)),
                SizedBox(width: 6),
                Text("已选:${_selectedBatchIds.length}",
                    style: const TextStyle(fontSize: 12)),
              ]),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Text(
                          k.isNotEmpty || _histF.isNotEmpty
                              ? "没有符合条件的批次"
                              : "暂无采集批次",
                          style: const TextStyle(color: Colors.grey)))
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: shown.length +
                          (_histExpand || batches.length <= 15 ? 0 : 1),
                      itemBuilder: (ctx, idx) {
                        if (idx >= shown.length)
                          return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Center(
                                  child: TextButton.icon(
                                      onPressed: () =>
                                          setState(() => _histExpand = true),
                                      icon: const Icon(Icons.expand_more,
                                          size: 18),
                                      label: Text(
                                          "展开全部 ${batches.length} 个批次（当前显示前 15）"))));
                        final b = shown[idx];
                        final a = aggOf[b.batchId] ?? BatchAgg([], {}, {}, {});
                        Widget statusWidget = Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                              color: b.isArchived
                                  ? Colors.grey.shade200
                                  : const Color(0xFFE8EDFF),
                              borderRadius: BorderRadius.circular(8)),
                          child: Text(b.isArchived ? "已归档" : "进行中",
                              style: TextStyle(
                                  color: b.isArchived
                                      ? Colors.grey
                                      : const Color(0xFF4056D6),
                                  fontSize: 11)),
                        );
                        final ctDist = a.containerDist.entries.toList()
                          ..sort((x, y) => y.value.compareTo(x.value));
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.fromLTRB(6, 10, 12, 10),
                          decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: const [
                                BoxShadow(color: Colors.black12, blurRadius: 3)
                              ]),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Checkbox(
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                value: _selectedBatchIds.contains(b.batchId),
                                onChanged: (sel) => setState(() {
                                  if (sel == true) {
                                    _selectedBatchIds.add(b.batchId);
                                  } else {
                                    _selectedBatchIds.remove(b.batchId);
                                  }
                                }),
                              ),
                              Expanded(
                                child: InkWell(
                                  onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                          builder: (ctx) =>
                                              BatchDetailPage(batch: b))),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(children: [
                                        Flexible(
                                            child: Text(b.batchId,
                                                style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.bold,
                                                    overflow: TextOverflow
                                                        .ellipsis))),
                                        const SizedBox(width: 8),
                                        statusWidget,
                                      ]),
                                      const SizedBox(height: 3),
                                      Text(
                                          "🕒 ${b.createTime.substring(0, 16)}${b.batchRemark.isNotEmpty ? "  📝 ${b.batchRemark}" : ""}",
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 11.5,
                                              color: Colors.black87)),
                                      const SizedBox(height: 3),
                                      // 全链路一行：框/托/件/零件 → 在架/出库/作废
                                      Text(
                                          "📦 ${a.boxes}框" +
                                              (a.pallets > 0
                                                  ? "（${a.pallets}托）"
                                                  : "") +
                                              " · ${_fmtBatchQty(a.qtySum)}件 · ${a.partNos.length}种" +
                                              (a.cancelled > 0
                                                  ? " · 作废${a.cancelled}"
                                                  : "") +
                                              (a.noMes > 0
                                                  ? " · ⚠️MES缺${a.noMes}"
                                                  : ""),
                                          style: const TextStyle(
                                              fontSize: 11.5,
                                              color: Colors.blueGrey)),
                                      Text(
                                          "🟩在架 ${a.onShelf} · 🟧已出库 ${a.shipped}" +
                                              (ctDist.isNotEmpty
                                                  ? " · ${ctDist.take(2).map((e) => "${e.key}×${e.value}").join(" ")}"
                                                  : ""),
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey.shade600)),
                                    ],
                                  ),
                                ),
                              ),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 64,
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 2)),
                                      onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                              builder: (ctx) =>
                                                  BatchDetailPage(batch: b))),
                                      child: const Text("详情",
                                          style: TextStyle(fontSize: 12.5)),
                                    ),
                                  ),
                                  if (!b.isArchived)
                                    SizedBox(
                                      width: 64,
                                      child: TextButton(
                                        style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 2),
                                            foregroundColor:
                                                Colors.grey.shade700),
                                        onPressed: () async {
                                          final ok = await showDialog<bool>(
                                              context: context,
                                              builder: (ctx) => AlertDialog(
                                                      title: const Text("归档批次"),
                                                      content: const Text(
                                                          "归档后无法新增采集记录，确认归档？"),
                                                      actions: [
                                                        TextButton(
                                                            onPressed: () =>
                                                                Navigator.pop(
                                                                    ctx, false),
                                                            child: const Text(
                                                                "取消")),
                                                        TextButton(
                                                            onPressed: () =>
                                                                Navigator.pop(
                                                                    ctx, true),
                                                            child: const Text(
                                                                "确认归档")),
                                                      ]));
                                          if (ok == true) {
                                            await _isar.writeTxn(() async {
                                              b.isArchived = true;
                                              await _isar.batchInfos.put(b);
                                            });
                                            setState(_histInvalidate);
                                          }
                                        },
                                        child: const Text("归档",
                                            style: TextStyle(fontSize: 12.5)),
                                      ),
                                    ),
                                  if (!b.isArchived)
                                    SizedBox(
                                      width: 64,
                                      child: TextButton(
                                        style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 2),
                                            foregroundColor: Colors.red),
                                        onPressed: () async {
                                          final ok = await showDialog<bool>(
                                              context: context,
                                              builder: (ctx) => AlertDialog(
                                                      title: const Text("删除批次"),
                                                      content: Text(
                                                          "警告！会永久删除该批次全部采集数据（${a.records.length} 条），不可恢复！"),
                                                      actions: [
                                                        TextButton(
                                                            onPressed: () =>
                                                                Navigator.pop(
                                                                    ctx, false),
                                                            child: const Text(
                                                                "取消")),
                                                        TextButton(
                                                            onPressed: () =>
                                                                Navigator.pop(
                                                                    ctx, true),
                                                            child: const Text(
                                                                "确认删除",
                                                                style: TextStyle(
                                                                    color: Colors
                                                                        .red))),
                                                      ]));
                                          if (ok == true) {
                                            await _isar.writeTxn(() async {
                                              final delCodes = await _isar
                                                  .scanRecords
                                                  .filter()
                                                  .batchIdEqualTo(b.batchId)
                                                  .findAll();
                                              await _isar.scanRecords
                                                  .filter()
                                                  .batchIdEqualTo(b.batchId)
                                                  .deleteAll();
                                              for (final dr in delCodes) {
                                                await _isar.recordExtras
                                                    .filter()
                                                    .goodsCodeEqualTo(
                                                        dr.goodsCode)
                                                    .deleteAll();
                                              }
                                              await _isar.batchInfos
                                                  .delete(b.id);
                                            });
                                            AuthApi.scanlogDeleteBatch(
                                                b.batchId);
                                            if (_currentBatchId == b.batchId) {
                                              await _loadLastBatch();
                                              await _refreshBatchStat();
                                            }
                                            setState(_histInvalidate);
                                          }
                                        },
                                        child: const Text("删除",
                                            style: TextStyle(fontSize: 12.5)),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.grey.shade200,
                            foregroundColor: Colors.black87),
                        onPressed: _selectedBatchIds.isEmpty
                            ? null
                            : () async {
                                for (var bid in _selectedBatchIds) {
                                  final batch = await _isar.batchInfos
                                      .filter()
                                      .batchIdEqualTo(bid)
                                      .findFirst();
                                  if (batch != null && !batch.isArchived) {
                                    await _isar.writeTxn(() async {
                                      batch.isArchived = true;
                                      await _isar.batchInfos.put(batch);
                                    });
                                  }
                                }
                                setState(() {
                                  _selectedBatchIds.clear();
                                  _histInvalidate();
                                });
                              },
                        child: const Text("批量归档"),
                      ),
                    ),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _selectedBatchIds.isNotEmpty
                              ? Color(0xFF515BD4)
                              : Colors.grey.shade300,
                        ),
                        onPressed: _selectedBatchIds.isEmpty
                            ? null
                            : () async {
                                await _saveCsvToFile(
                                    batchIds: _selectedBatchIds);
                                setState(() => _selectedBatchIds.clear());
                              },
                        child: const Text("批量导出"),
                      ),
                    ),
                  )
                ],
              ),
            )
          ],
        );
      },
    );
  }

  Future<void> _exportCsvFile() async {
    LocalLog.op('导出CSV');
    await _saveCsvToFile();
  }

  Future<void> _toggleWifiServer() async {
    LocalLog.op('WiFi服务', _webServiceRunning ? '关闭' : '开启');
    if (_webServiceRunning) {
      await stopWebService();
    } else {
      await startWebService();
    }
  }

  // ㉖v53 按自定义页签顺序取页（采集页大块自原内联 children 平移至此）
  Widget _tabPage(String k) {
    switch (k) {
      case 'history':
        return _buildHistoryBatchPage();
      case 'inv':
        return const InventoryHomePage();
      case 'direct':
        return const DirectTransferPage();
      case 'stock':
        return const InventoryStockPage();
      case 'req':
        return const RequisitionPage();
      case 'agv':
        return const AgvMonitorPage();
      case 'insp':
        return const InspectPage();
      default:
        return Column(children: [
          Expanded(
              child: SingleChildScrollView(
            controller: _mainScrollCtrl,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                //【MOD‑新增2｜替换为截图样式3个统计卡片】
                Row(
                  children: [
                    Expanded(
                      child: _statItem("正常", "$_normalCount", Color(0xFFE8F5E9),
                          Colors.green),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: _statItem(
                          "作废", "$_cancelCount", Color(0xFFFFEBEE), Colors.red),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: _statItem("本批合计", "${_normalCount + _cancelCount}",
                          Color(0xFFE8EAF6), Color(0xFF515BD4),
                          isCircle: true),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Color(0xFF515BD4),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(
                          vertical: 8), // 增加垂直内边距，防止文字紧贴上下边缘
                    ),
                    onPressed: () => _createNewBatch(),
                    child: const Text(
                      "+ 新建采集批次",
                      style: TextStyle(
                        fontSize: 16,
                        color: Colors.white, // 强制白色文字，提升和紫色背景对比度，解决看不清
                        fontWeight: FontWeight.w500, // 字重加粗，文字更清晰
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),
                const Text("作业模式",
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          // AGV模式点击逻辑写这里
                        },
                        child: _workModeCard(0, "AGV站台模式", "AGV站台扫码采集"),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          // 人工模式点击逻辑写这里
                        },
                        child: _workModeCard(1, "人工地面摆放", "人工地堆托盘扫码"),
                      ),
                    ),
                    // ㉖v120 来料区登记模式：开通 receiving_reg 角色可见；㉖v120b 服务器明确关闭时同步隐藏入口（_recvOn==null 未探到不改变行为，防旧版服务器误隐藏）
                    if (Auth.can("receiving_reg") && _recvOn != 0) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          onTap: () {},
                          child: _workModeCard(2, "来料区登记", "贴标后扫码·自动放格"),
                        ),
                      ),
                    ],
                  ],
                ),

                // ㉖v122 生产退库勾选：选中后本筐按"退库"登记（查重带 ret=1，豁免"标签不可回收复用"拦与来料区源头闸——退料不经一楼）；单次生效，保存成功自动清除，防忘关把普通新料当退料放行
                if (_workType != 2)
                  Container(
                    margin: const EdgeInsets.only(top: 10),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    decoration: BoxDecoration(
                      color: _retMode ? const Color(0xFFFFF3E0) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: _retMode
                              ? Colors.orange.shade300
                              : Colors.grey.shade300),
                    ),
                    child: Row(children: [
                      Checkbox(
                          value: _retMode,
                          activeColor: const Color(0xFFEF6C00),
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              setState(() => _retMode = v == true)),
                      Expanded(
                          child: Text(
                              _retMode
                                  ? "生产退库已开启：本筐将按退料登记，入账成功后自动关闭"
                                  : "生产退库：退料筐扫码前勾选（豁免'标签不可复用'与一楼登记要求）",
                              style: TextStyle(
                                  fontSize: 12,
                                  color: _retMode
                                      ? const Color(0xFFE65100)
                                      : Colors.grey.shade700))),
                    ]),
                  ),

                // ㉖v198 重新上架勾选（仅 AGV 站台模式）：框已被人工搬到 CK 站台，现要由 AGV 重新上货架。
                // 勾选后：①服务器豁免"已在库"拦（只放账本行全在地面格的框，货架/来料区框照拦）；
                // ②自动分配跳过"回吐地面现位"，给这个框分新的货架格；③同框兄弟码整框随动改位。
                // 单次生效，入账成功自动关闭——防忘关把正常新料当重新上架。
                if (_workType == 0)
                  Container(
                    margin: const EdgeInsets.only(top: 10),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    decoration: BoxDecoration(
                      color:
                          _reShelfMode ? const Color(0xFFE8F2FF) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: _reShelfMode
                              ? Colors.blue.shade300
                              : Colors.grey.shade300),
                    ),
                    child: Row(children: [
                      Checkbox(
                          value: _reShelfMode,
                          activeColor: const Color(0xFF1565C0),
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              setState(() => _reShelfMode = v == true)),
                      Expanded(
                          child: Text(
                              _reShelfMode
                                  ? "重新上架已开启：框已从地面搬到站台，连续扫的每一框都分配新货架格由 AGV 上架（回架批次全部传完记得取消勾选）"
                                  : "重新上架：地面框已由人工搬到 CK 站台时勾选（免'已在库'重复拦·自动换新货架格）",
                              style: TextStyle(
                                  fontSize: 12,
                                  color: _reShelfMode
                                      ? const Color(0xFF1565C0)
                                      : Colors.grey.shade700))),
                    ]),
                  ),

// ===== 整托合并模式：开关 + 当前托汇总卡片（㉖v120 来料区登记模式隐藏：逐筐登记无托概念） =====
                if (_workType != 2)
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color:
                          _palletMode ? const Color(0xFFF0FFF4) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: _palletMode
                              ? Colors.green.shade300
                              : Colors.grey.shade300),
                    ),
                    child: Row(
                      children: [
                        const Text("整托合并模式",
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w500)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                              _palletMode
                                  ? (_currentPalletId == null
                                      ? "已开启，扫码自动开托"
                                      : "当前托：$_currentPalletId")
                                  : "一托多码按零件号累加数量",
                              style: TextStyle(
                                  fontSize: 12, color: Colors.grey.shade600),
                              overflow: TextOverflow.ellipsis),
                        ),
                        if (_palletMode && _currentPalletId != null)
                          TextButton(
                              onPressed: _endPallet,
                              child: const Text("结束本托",
                                  style: TextStyle(color: Color(0xFF515BD4)))),
                        Switch(
                            value: _palletMode,
                            activeColor: Colors.green,
                            onChanged: _togglePalletMode),
                      ],
                    ),
                  ),
                if (_palletMode && _palletTotalBoxes > 0)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F8FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFC7CDF0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("当前托汇总（已扫 $_palletTotalBoxes 框）",
                            style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF515BD4))),
                        const SizedBox(height: 6),
                        ..._palletSummary.map((g) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                  "${g["partNo"]}  ${g["itemName"].toString().isNotEmpty ? g["itemName"] : ""}  ${g["boxes"]}框  数量合计：${_fmtQty(g["qty"] as double)}",
                                  style: const TextStyle(fontSize: 13)),
                            )),
                      ],
                    ),
                  ),

                const SizedBox(height: 12),
                Container(
                  key: _keyContainerArea,
                  child: _workType == 2
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text("来料区登记：容器默认「筐」，格位自动分配，直接扫描或输入货物条码即可",
                              style: TextStyle(
                                  fontSize: 13, color: Color(0xFF2E7D32))))
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text("容器类型",
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.w500)),
                            const SizedBox(height: 6),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final m in _containers) ...[
                                    _buildContainerButton(
                                        showText: m["show"] ?? "",
                                        dbValue: m["db"] ?? ""),
                                    const SizedBox(width: 8),
                                  ],
                                  if (Auth.can(
                                      "location_reg")) // ㉖ 容器类型管理（新增框型免发版）
                                    SizedBox(
                                      height: 48,
                                      child: OutlinedButton(
                                        onPressed: _manageContainers,
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.blueGrey,
                                          side: BorderSide(
                                              color: Colors.grey.shade400),
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(12)),
                                        ),
                                        child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.tune, size: 18),
                                              SizedBox(width: 4),
                                              Text("管理",
                                                  style:
                                                      TextStyle(fontSize: 14)),
                                            ]),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 12),

                if (_workType != 2) // ㉖v120 来料区登记模式：格位自动分配，无需选人货位
                  Container(
                    key: _keyLocationArea,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text("选择货位 *",
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w500)),
                        const SizedBox(height: 6),
                        if (_workType == 0) _buildStationPanel(),
                        if (_workType == 1) _buildGroundLocPanel(),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),

                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text("备注标签",
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w500)),
                    Text("可多选 · 冲突项目自动互斥",
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      //第一组 quickRemarkTags
                      ..._quickRemarkTags
                          .map((tag) => Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: FilterChip(
                                  label: Text(tag),
                                  selected: _selectedTags.contains(tag),
                                  onSelected: (sel) {
                                    setState(() {
                                      if (sel) {
                                        _selectedTags.add(tag);
                                      } else {
                                        _selectedTags.remove(tag);
                                      }
                                    });
                                  },
                                ),
                              ))
                          .toList()
                          .cast<Widget>(),
                      //第二组 extraTags，接在同一行后面
                      ..._extraTags
                          .map((tag) => Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: FilterChip(
                                  label:
                                      Text(tag, style: TextStyle(fontSize: 12)),
                                  selected: _selectedTags.contains(tag),
                                  onSelected: (sel) {
                                    setState(() {
                                      if (sel) {
                                        _selectedTags.add(tag);
                                      } else {
                                        _selectedTags.remove(tag);
                                      }
                                    });
                                  },
                                ),
                              ))
                          .toList()
                          .cast<Widget>(),
                    ],
                  ),
                ),

                const SizedBox(height: 12),
                TextField(
                  controller: _remarkInputCtrl,
                  decoration: const InputDecoration(
                      hintText: "自定义补充备注（可选）",
                      border: OutlineInputBorder(),
                      isDense: true),
                ),
                const SizedBox(height: 4),
                if (_workType != 2)
                  _buildLedgerExtras(), // ㉖⑬ 账本登记挪表单底部：输入框整行不再被挤；㉖v120 来料模式隐藏（格位全自动）
                const Divider(),
                InkWell(
                  onTap: () {
                    setState(() {
                      _recordPanelExpanded = !_recordPanelExpanded;
                    });
                  },
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Text("本批次采集记录",
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w500)),
                          SizedBox(width: 8),
                          Text("共 ${_recordList.length}条",
                              style:
                                  TextStyle(fontSize: 13, color: Colors.grey)),
                          const SizedBox(width: 8),
                          ValueListenableBuilder<int>(
                              valueListenable: kScanSync,
                              builder: (_, st, __) => Text(
                                  st == 0
                                      ? "☁ 已同步"
                                      : (st == 1 ? "⏳ 同步中" : "🔄 重试中"),
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: st == 0
                                          ? Colors.green
                                          : Colors.orange))),
                        ],
                      ),
                      Icon(_recordPanelExpanded
                          ? Icons.expand_less
                          : Icons.expand_more),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                // =========【修改：移除固定高度，改用自适应+最大高度约束】 =========
                if (_recordPanelExpanded) _buildRecordList(),

                const SizedBox(height: 16),
              ],
            ),
          )),
          ScanBar(
              ctrl: _goodsInputCtrl,
              focus: _goodsFocusNode,
              hint: "扫描或输入货物条码",
              camera: _openCameraScan,
              onSubmit: (s) => WidgetsBinding.instance
                  .addPostFrameCallback((_) => _saveRecord(s))),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Color(0xFF515BD4),
        toolbarHeight: 5, // 原来标题没了，把顶部栏高度压低
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start, // 7个页签可横滑，标签不再被压成一个字
          labelColor: Colors.white, //选中文字白色
          labelStyle: TextStyle(fontWeight: FontWeight.bold), //选中加粗
          unselectedLabelColor: Color(0xFFD0D4F8), //未选中浅白色
          indicatorColor: Colors.white,
          tabs: [for (final k in _tabKeys) Tab(text: TabCustom.titles[k] ?? k)],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [for (final k in _tabKeys) _tabPage(k)],
      ),
      bottomNavigationBar: ValueListenableBuilder<int>(
          valueListenable: kUnreadMsgs,
          builder: (_, unread, __) => BottomNavigationBar(
                items: [
                  const BottomNavigationBarItem(
                      icon: SizedBox.shrink(), label: "采集"),
                  BottomNavigationBarItem(
                      icon: const SizedBox.shrink(),
                      label: unread > 0 ? "消息·$unread" : "消息"),
                  const BottomNavigationBarItem(
                      icon: SizedBox.shrink(), label: "设置"),
                ],
                currentIndex: 0,
                type: BottomNavigationBarType.fixed,
                showSelectedLabels: true,
                showUnselectedLabels: true,
                onTap: (idx) async {
                  if (idx == 0) {
                    final ci =
                        _tabKeys.indexOf('collect'); // ㉖v53 采集可能被用户挪位，按键定位
                    if (ci >= 0) _tabController.animateTo(ci);
                  } else if (idx == 1) {
                    // ㉑消息中枢：分组卡片流，点消息跳目标页签
                    // ㉖v193f 补 onOpenTab：此构造点此前漏传（nullable+缺失回退领料页），
                    // 车辆告警点击被静默兜到领料页（用户实锤）；统一走 _openTabFrom 带页签隐藏提示
                    await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => MessageHubPage(
                                  onOpenReq: () => _openTabFrom("req"),
                                  onOpenAgv: () => _openTabFrom("agv"),
                                  onOpenTab: _openTabFrom,
                                )));
                    // 已读时间戳落盘后重算未读（进页面看过即消，不再无脑清零）
                    _recountUnread();
                  } else if (idx == 2) {
                    //跳转设置菜单页（导出功能已并入此页顶部）
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (context) => SettingsMenuPage(
                                onWifi: _toggleWifiServer,
                              )),
                    );
                  }
                },
              )),
    );
  }

  //统计卡片组件
  Widget _statItem(String title, String num, Color bg, Color txtColor,
      {bool isCircle = false}) {
    return Container(
      padding: EdgeInsets.all(12),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Column(
        children: [
          isCircle
              ? Container(
                  width: 40,
                  height: 40,
                  decoration:
                      BoxDecoration(color: txtColor, shape: BoxShape.circle),
                  child: Center(
                      child: Text(num,
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold))),
                )
              : Text(num,
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: txtColor)),
          const SizedBox(height: 4),
          Text(title, style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }

  /// ㉖ 容器类型从服务器拉取（失败静默保留默认5项 → ㉖v173 配套 _containersLive 标记：编辑弹窗据此禁保存）
  Future<void> _loadContainers() async {
    final r = await AuthApi.containersGet();
    if (!mounted || r["ok"] != true) return;
    final ts = List<Map>.from(r["types"] ?? []);
    if (ts.isEmpty) return;
    setState(() {
      _containersLive = true;
      _containersLoadedAt = DateTime.now().millisecondsSinceEpoch;
      _containers
        ..clear()
        ..addAll(ts
            .map((t) => {
                  "db": t["db"]?.toString() ?? "",
                  "show": t["show"]?.toString() ?? "",
                  // ㉖v173g 使用统计并入同 map（字符串承载，字段类型不变以免波及采集页按钮）：
                  //   cnt=该类型累计采集次数、led=当前在架数（服务器 60 秒缓存口径）。
                  //   仅管理弹窗显示/排序用；保存时服务端只取 db/show，多余键忽略。
                  "cnt": t["cnt"]?.toString() ?? "",
                  "led": t["onLed"]?.toString() ?? "",
                })
            .where((m) => m["db"]!.isNotEmpty && m["show"]!.isNotEmpty));
    });
    _applyDefaultPallet(); // 配置到手后补跑默认框型（防 initState 竞态：新框型设为默认时首轮列表还是兜底值）
  }

  /// ㉖ 容器类型管理弹层（仓管/管理员）：增删改，保存全端生效
  Future<void> _manageContainers() async {
    // ㉖v173 编辑前强制重新拉取（列表超过10分钟也重拉）：拉不到 = _containersLive=false，
    //   此时列表只是内置默认5项，必须禁止保存——11-12 14:49 就是这么把14项冲成5项的。
    if (!_containersLive ||
        DateTime.now().millisecondsSinceEpoch - _containersLoadedAt >
            10 * 60 * 1000) {
      await _loadContainers();
      if (!mounted) return;
    }
    final bool live = _containersLive;
    // ㉖v173g 统计（cnt=累计采集次数 / led=当前在架）已随 _loadContainers 并入每项 map，
    //   edit 深拷贝自然带上，行内直接读 edit[i]["cnt"]，无需并行数组。
    final edit = _containers.map((m) => Map<String, String>.of(m)).toList();
    // 每行两个 controller（显示名/落库值）：一次建好并随行增删同步维护，避免重建丢焦点与泄漏
    final ctrls = <List<TextEditingController>>[
      for (final m in edit)
        [
          TextEditingController(text: m["show"]),
          TextEditingController(text: m["db"]),
        ]
    ];
    void addRow() {
      edit.add({"db": "", "show": ""});
      ctrls.add([TextEditingController(), TextEditingController()]);
    }

    void rmRow(int i) {
      for (final c in ctrls[i]) {
        c.dispose();
      }
      ctrls.removeAt(i);
      edit.removeAt(i);
    }

    final saved = await showModalBottomSheet<List<Map<String, String>>>(
        context: context,
        isScrollControlled: true,
        builder: (mc) => StatefulBuilder(
            builder: (mc2, setSt) => SafeArea(
                child: Padding(
                    padding: EdgeInsets.fromLTRB(
                        14, 12, 14, MediaQuery.of(mc2).viewInsets.bottom + 12),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text("容器类型管理（保存后全端生效）",
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      const Text("落库值同时用于 WMAS 容器编码匹配（容器编码包含该关键字即命中），请与主档命名对齐",
                          style: TextStyle(fontSize: 11, color: Colors.grey)),
                      const SizedBox(height: 8),
                      // ㉖v173 取数失败 = 下面只是内置默认5项，绝非服务器现状，明写警告并禁保存
                      if (!live)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                              color: const Color(0xFFFFEBEE),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.red)),
                          child: const Text(
                            "⚠ 连不上服务器，下面只是本机内置默认 5 项，不是服务器上的真实清单！\n保存会覆盖全端配置（已导致过一次 14 项被冲成 5 项）。请先恢复网络后重新打开本窗口。",
                            style: TextStyle(
                                fontSize: 12.5,
                                height: 1.5,
                                color: Color(0xFFB71C1C),
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                      Flexible(
                          child: ListView(
                              shrinkWrap: true,
                              children: List.generate(edit.length, (i) {
                                final m = edit[i];
                                final _cnt = int.tryParse(m["cnt"] ?? "") ?? 0,
                                    _led = int.tryParse(m["led"] ?? "") ?? 0;
                                final _stat = (_cnt > 0 || _led > 0)
                                    ? '用$_cnt·在架$_led'
                                    : '未使用';
                                return Row(children: [
                                  // ㉖v173g 自定义顺序：上下移（数组顺序=采集页按钮顺序）
                                  SizedBox(
                                      width: 30,
                                      child: IconButton(
                                          padding: EdgeInsets.zero,
                                          visualDensity: VisualDensity.compact,
                                          tooltip: '上移',
                                          onPressed: i == 0
                                              ? null
                                              : () => setSt(() {
                                                    edit.insert(i - 1,
                                                        edit.removeAt(i));
                                                    ctrls.insert(i - 1,
                                                        ctrls.removeAt(i));
                                                  }),
                                          icon: const Icon(Icons.arrow_upward,
                                              size: 17))),
                                  SizedBox(
                                      width: 30,
                                      child: IconButton(
                                          padding: EdgeInsets.zero,
                                          visualDensity: VisualDensity.compact,
                                          tooltip: '下移',
                                          onPressed: i == edit.length - 1
                                              ? null
                                              : () => setSt(() {
                                                    edit.insert(i + 1,
                                                        edit.removeAt(i));
                                                    ctrls.insert(i + 1,
                                                        ctrls.removeAt(i));
                                                  }),
                                          icon: const Icon(Icons.arrow_downward,
                                              size: 17))),
                                  Expanded(
                                      child: TextField(
                                    controller: ctrls[i][0],
                                    onChanged: (v) => m["show"] = v,
                                    decoration: InputDecoration(
                                        labelText: "显示名",
                                        // ㉖v173g 使用统计显示在标签里（行高不膨胀，PDA 小屏友好）
                                        hintText: _stat,
                                        isDense: true,
                                        border: const OutlineInputBorder()),
                                  )),
                                  const SizedBox(width: 6),
                                  Expanded(
                                      flex: 2,
                                      child: TextField(
                                        controller: ctrls[i][1],
                                        onChanged: (v) => m["db"] = v,
                                        decoration: const InputDecoration(
                                            labelText: "落库值/匹配关键字",
                                            isDense: true,
                                            border: OutlineInputBorder()),
                                      )),
                                  IconButton(
                                      onPressed: () => setSt(() => rmRow(i)),
                                      icon: const Icon(
                                          Icons.remove_circle_outline,
                                          color: Colors.red)),
                                ]);
                              }))),
                      Row(children: [
                        TextButton.icon(
                            onPressed: () => setSt(addRow),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text("加一项")),
                        // ㉖v173g 一键按使用次数排序（累计采集次数降序，同分按在架降序）；
                        //   排序只动本地列表，点"保存"才生效——与手动上下移共存不冲突。
                        TextButton.icon(
                            onPressed: () => setSt(() {
                                  final idx =
                                      List.generate(edit.length, (i) => i)
                                        ..sort((a, b) {
                                          final ca = int.tryParse(
                                                      edit[a]["cnt"] ?? "") ??
                                                  0,
                                              cb = int.tryParse(
                                                      edit[b]["cnt"] ?? "") ??
                                                  0;
                                          if (ca != cb) return cb - ca;
                                          final la = int.tryParse(
                                                      edit[a]["led"] ?? "") ??
                                                  0,
                                              lb = int.tryParse(
                                                      edit[b]["led"] ?? "") ??
                                                  0;
                                          return lb - la;
                                        });
                                  // ★必须先物化再写回：setAll 消费惰性 map 会在覆写过程中读到
                                  //   已被覆盖的元素，部分置换（如 3 项轮转）时顺序直接错乱
                                  final newEdit =
                                      idx.map((i) => edit[i]).toList();
                                  final newCtrls =
                                      idx.map((i) => ctrls[i]).toList();
                                  edit
                                    ..clear()
                                    ..addAll(newEdit);
                                  ctrls
                                    ..clear()
                                    ..addAll(newCtrls);
                                }),
                            icon: const Icon(Icons.sort, size: 18),
                            label: const Text("按次数排")),
                        const Spacer(),
                        TextButton(
                            onPressed: () => Navigator.pop(mc2),
                            child: const Text("取消")),
                        FilledButton(
                            onPressed: live
                                ? () {
                                    final ok = <Map<String, String>>[];
                                    final seen = <String>{};
                                    for (final m in edit) {
                                      final dbv = (m["db"] ?? "").trim(),
                                          sh = (m["show"] ?? "").trim();
                                      if (dbv.isEmpty || sh.isEmpty) continue;
                                      if (!seen.add(dbv.toUpperCase()))
                                        continue;
                                      ok.add({"db": dbv, "show": sh});
                                    }
                                    if (ok.isEmpty) {
                                      ScaffoldMessenger.of(mc2).showSnackBar(
                                          const SnackBar(
                                              content:
                                                  Text("至少保留一项且显示名/落库值不能留空")));
                                      return;
                                    }
                                    Navigator.pop(mc2, ok);
                                  }
                                : null, // ㉖v173 取不到服务器数据 → 列表不可信，保存按钮禁用
                            child: const Text("保存")),
                      ]),
                    ])))));
    for (final pair in ctrls) {
      for (final c in pair) {
        c.dispose();
      }
    } // 弹层关闭统一释放（含保存/取消/下滑关闭所有路径）
    if (saved == null || saved.isEmpty || !mounted) return;
    final r = await AuthApi.containersSet(saved);
    if (!mounted) return;
    if (r["ok"] == true) {
      setState(() {
        _containers
          ..clear()
          ..addAll(saved);
        if (!_containers.any((m) => m["db"] == _containerType)) {
          _containerType = null; // 原选中项被删：清空防脏值
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("容器类型已保存，全端下次进入采集页生效"),
          backgroundColor: Color(0xFF2E7D32)));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text("保存失败：${r["msg"] ?? "?"}"),
          backgroundColor: Colors.red));
    }
  }

  /// ②按登录账号记住/恢复工作模式（0=AGV站台 1=人工地面 2=来料区登记）
  Future<void> _restoreWorkMode() async {
    final sp = await SharedPreferences.getInstance();
    final v = sp.getInt('worktype_' + (Auth.user?.id ?? ''));
    if (v == 1 && mounted) setState(() => _workType = 1);
    if (v == 2 && Auth.can("receiving_reg") && _recvOn != 0 && mounted)
      setState(() =>
          _workType = 2); // ㉖v120 无来料权限不恢复；㉖v120b 服务器明确关闭也不恢复（null=未探到不改变行为）
  }

  /// ㉖v120b 来料区启用开关探测：locs?recv=1 顺带下发 receivingOn，进采集页拉一次即可
  /// （旧版服务器无此字段=_recvOn 保持 null，一切行为与 v120 相同，向后兼容零风险）
  Future<void> _probeReceivingOn() async {
    try {
      final r = await AuthApi.ledgerLocs(recv: true)
          .timeout(const Duration(seconds: 6));
      if (r["ok"] == true && r["receivingOn"] is num && mounted) {
        setState(() => _recvOn = (r["receivingOn"] as num).toInt());
      }
    } catch (_) {} // 离线不改变行为（本机无法判定开关，保守放行由服务器端兜底）
  }

  /// 第3档 按偏好预填默认框型（仅在尚未选择时；全机偏好）㉖ 合法值跟随服务器容器类型配置
  Future<void> _applyDefaultPallet() async {
    final sp = await SharedPreferences.getInstance();
    final p = sp.getString("pd_defPallet") ?? "";
    if (p.isEmpty || _containerType != null || !mounted) return;
    if (_containers.any((m) => m["db"] == p))
      setState(() => _containerType = p);
  }

  void _saveWorkMode(int type) {
    SharedPreferences.getInstance()
        .then((sp) => sp.setInt("worktype_" + (Auth.user?.id ?? ""), type))
        .then((_) => PrefsSync.pushAll()); // ㉖B14 工作模式上云
  }

  /// ㉖B14 服务器偏好回写本地后，刷新工作模式选择
  void _onPrefsChanged() {
    if (!mounted) return;
    _applyCustomTabs(); // ㉖v53 服务器回写的页签布局即时重建
    SharedPreferences.getInstance().then((sp) {
      final v = sp.getInt("worktype_" + (Auth.user?.id ?? ""));
      if (mounted && v != _workType)
        setState(() {
          _workType = (v == 1 || (v == 2 && Auth.can("receiving_reg")))
              ? v!
              : 0; // ㉖v120 三档+权限降级
          _lastScanStation = null;
          _lastScanContainer = null;
          _ledgerLocCtrl.clear(); // ㉖v289 补漏：手动切模式会清货位框，这条服务器偏好回写路径漏清——
          // 残留 NB04 会随地面模式提交（11-28 误提交同源），切模式即视为换意图，旧货位一律作废
          if (_workType != 0) _selectedStation = null;
          if (_workType != 1) _selectedGroundLoc = null;
        });
    });
  }

  //作业模式卡片组件
  Widget _workModeCard(int type, String title, String sub) {
    bool selected = _workType == type;
    return InkWell(
      onTap: () {
        setState(() {
          _workType = type;
          _saveWorkMode(type); // ②记住本账号工作模式
          _lastScanStation = null;
          _lastScanContainer = null;
          _ledgerLocCtrl
              .clear(); // ㉖v69c 切模式清空货位编码输入框：地面NB03残留会流进AGV模式致叫车"库位不在WMAS主档"
          _reShelfMode = false; // ㉖v198 重新上架只在AGV站台模式有意义，切模式即清，防残留勾选流进地面/来料模式
          if (type == 0) {
            _selectedGroundLoc = null;
          } else if (type == 2) {
            _selectedGroundLoc = null; // ㉖v120 来料模式不留地面残留（流水 gl 由自动格位接管）
            _selectedStation = null;
          } else {
            _selectedStation = null;
          }
          _containerType = null;
          // 切换作业模式：结束当前托，防止跨托串号
          _currentPalletId = null;
          _palletSummary = [];
          _palletTotalBoxes = 0;
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: 12, vertical: 10), // ← 改这里，上下内边距缩小
        decoration: BoxDecoration(
            color: selected ? Color(0xFFF0F0FF) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: selected ? Color(0xFF515BD4) : Colors.grey.shade200,
                width: selected ? 2 : 1)),
        child: Column(
          mainAxisSize: MainAxisSize.min, // 关键！让Column高度自适应内容，不自动撑高
          children: [
            Text(title,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                    color: selected ? Color(0xFF515BD4) : Colors.black87)),
            SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class BatchDetailPage extends StatefulWidget {
  final BatchInfo batch;
  const BatchDetailPage({super.key, required this.batch});
  @override
  State<BatchDetailPage> createState() => _BatchDetailPageState();
}

class _BatchDetailPageState extends State<BatchDetailPage> {
  late Isar _isar;
  List<ScanRecord> _records = [];
  BatchAgg? _agg; // ㉖v52 全链路聚合（汇总头+整托表）
  bool _isLoading = true;
  bool _palletOpen = false;
  String _dq = "", _df = "";

  @override
  void initState() {
    super.initState();
    _isar = _globalIsar;
    _loadRecords();
  }

  Future<void> _loadRecords() async {
    setState(() {
      _isLoading = true;
    });
    try {
      final agg = await computeBatchAgg(_isar, widget.batch.batchId,
          issuedExtra: await RequisitionCache.loadIssued());
      _records = agg.records.reversed.toList();
      _agg = agg;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("加载异常: $e")),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _deleteRecord(ScanRecord r) async {
    // ㉖⑭ 物理删除改作废/恢复：留痕可逆，联动消账/重建与全局防重释放
    final cancel = !r.isCancel;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(cancel ? "作废本条采集" : "恢复本条采集"),
        content: Text(cancel
            ? "作废 = 业务失效但留痕可恢复；该标签无其他生效采集时同步消账、释放站台、解除防重。\n\n标签 ${r.goodsCode}"
            : "恢复为生效记录；作废期间已消账的按原货位重新登记。\n\n标签 ${r.goodsCode}"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("取消")),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(cancel ? "确认作废" : "确认恢复",
                  style: TextStyle(color: cancel ? Colors.red : Colors.green))),
        ],
      ),
    );
    if (confirm != true) return;
    if (cancel) {
      await scanRecordCancel(_isar, r);
    } else {
      await scanRecordRestore(_isar, r);
    }
    await _loadRecords();
  }

  Future<void> _exportThisBatch() async {
    String csvField(String v) {
      if (v.contains(",") || v.contains("\""))
        return "\"${v.replaceAll("\"", "\"\"")}\"";
      return v;
    }

    //【修改这里，增加MES三列｜整托：托号列+汇总段】
    String header =
        "采集时间,作业类型,站台编号,地面货位编码,容器类型,货物标签,备注,记录状态,MES零件号,MES数量,MES生产日期,托号\n";
    String content = header;
    List<ScanRecord> targetRecords = _records;
    targetRecords.sort((a, b) => a.scanTime.compareTo(b.scanTime));
    final extras = await _isar.recordExtras.where().findAll();
    final Map<String, RecordExtra> extraMap = {
      for (var e in extras) e.goodsCode: e
    };
    for (var r in targetRecords) {
      String timeStr = r.scanTime.toString().substring(0, 19);
      String wt = r.workType.toString();
      String st = r.stationNo ?? "";
      String gl = r.groundLocation ?? "";
      String container = r.containerType ?? "";
      String code = r.goodsCode;
      String rem = r.remark;
      String statusText = r.isCancel ? "作废" : "正常";
      //新增MES
      String pn = r.mesPartNo ?? "";
      String qty = r.mesQty?.toString() ?? "";
      String pd = r.mesCreateTime ?? "";
      String pid = extraMap[code]?.palletId ?? "";
      content +=
          "$timeStr,$wt,$st,$gl,$container,$code,$rem,$statusText,$pn,$qty,$pd,$pid\n";
    }
    // 整托汇总段：一行 = 托(货位)+零件号
    final Map<String, List<ScanRecord>> palletGroups = {};
    for (final r in targetRecords) {
      if (r.isCancel) continue;
      final pid = extraMap[r.goodsCode]?.palletId ?? "";
      if (pid.isEmpty) continue;
      palletGroups.putIfAbsent(pid, () => []).add(r);
    }
    if (palletGroups.isNotEmpty) {
      content += "\n===整托汇总(一行=托+零件号)===\n";
      content += "托号,作业类型,站台编号,地面货位编码,容器类型,零件号,物料名称,框数,标签号(分号分隔),数量合计\n";
      final keys = palletGroups.keys.toList()..sort();
      for (final pid in keys) {
        final rs = palletGroups[pid]!
          ..sort((a, b) => a.scanTime.compareTo(b.scanTime));
        final Map<String, List<ScanRecord>> byPart = {};
        for (final r in rs) {
          final pn =
              (r.mesPartNo?.isNotEmpty ?? false) ? r.mesPartNo! : "未知(MES未查到)";
          byPart.putIfAbsent(pn, () => []).add(r);
        }
        for (final entry in byPart.entries) {
          final rowsOfPart = entry.value;
          final codes = rowsOfPart.map((e) => e.goodsCode).join("；");
          final names = rowsOfPart
              .map((e) => extraMap[e.goodsCode]?.mesItemName ?? "")
              .where((e) => e.isNotEmpty)
              .toSet()
              .join("；");
          final totalQty =
              rowsOfPart.fold<double>(0, (s, e) => s + (e.mesQty ?? 0));
          final loc0 = rowsOfPart.first;
          content +=
              "${csvField(pid)},${loc0.workType},${csvField(loc0.stationNo ?? "")},${csvField(loc0.groundLocation ?? "")},${csvField(loc0.containerType ?? "")},${csvField(entry.key)},${csvField(names)},${rowsOfPart.length},${csvField(codes)},${_fmtQtyLocal(totalQty)}\n";
        }
      }
    }
    // ===== 整托末段子表：主表同12列，按托聚合一行 =====
    content += _buildPalletAggCsv(targetRecords, extraMap);
    final dir = await getExternalStorageDirectory();
    if (dir == null) return;
    String filePath = "${dir.path}/采集_${widget.batch.batchId}.csv";
    File file = File(filePath);
    await file.writeAsString(content, encoding: utf8);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("文件已保存：$filePath")));
    }
  }

  String _fmtQtyLocal(double q) =>
      q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    bool archived = widget.batch.isArchived;
    return Scaffold(
      appBar: AppBar(
        title:
            Text("${widget.batch.batchId} ${archived ? "【已归档‑只读】" : "【进行中】"}"),
        backgroundColor: const Color(0xFF515BD4),
        actions: [
          TextButton(
            onPressed: _exportThisBatch,
            child: const Text("导出CSV", style: TextStyle(color: Colors.white)),
          )
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadRecords,
        child: _buildBody(archived), // ✅ 把archived传进函数
      ),
    );
  }

  // ✅ 新增参数 bool archived
  Widget _buildBody(bool archived) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_records.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 300),
          Center(child: Text("该批次暂无采集记录")),
        ],
      );
    }
    final a = _agg;
    // ㉖v52 全链路汇总头（借鉴网页批次详情）：指标 + 可展开整托明细表
    final head = a == null
        ? const SizedBox.shrink()
        : Container(
            width: double.infinity,
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 7, runSpacing: 5, children: [
                _kpiMini('${a.valid}', '有效记录', const Color(0xFF00897B)),
                _kpiMini('${a.boxes}', '框', const Color(0xFF3949AB)),
                if (a.pallets > 0)
                  _kpiMini('${a.pallets}', '整托', const Color(0xFF7B1FA2)),
                _kpiMini(_fmtBatchQty(a.qtySum), '件数', const Color(0xFF2E7D32)),
                _kpiMini('${a.partNos.length}', '零件种', const Color(0xFF515BD4)),
                _kpiMini('${a.onShelf}', '在架', const Color(0xFF43A047)),
                _kpiMini('${a.shipped}', '已出库', Colors.deepOrange),
                if (a.cancelled > 0)
                  _kpiMini('${a.cancelled}', '作废', Colors.red),
                if (a.noMes > 0)
                  _kpiMini('${a.noMes}', 'MES缺失', const Color(0xFFE53935)),
              ]),
              if (a.containerDist.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                        "容器：${a.containerDist.entries.map((e) => "${e.key}×${e.value}").join("  ")}",
                        style: TextStyle(
                            fontSize: 11, color: Colors.grey.shade600))),
              if (a.palletRows.isNotEmpty)
                InkWell(
                    onTap: () => setState(() => _palletOpen = !_palletOpen),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          Icon(
                              _palletOpen
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              size: 18,
                              color: const Color(0xFF7B1FA2)),
                          const SizedBox(width: 4),
                          Text("🛢 整托汇总 ${a.palletRows.length} 组（托×零件一行）",
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF7B1FA2))),
                        ]))),
              if (_palletOpen)
                ...a.palletRows.map((p) => Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                        color: const Color(0xFFF3E9FB),
                        borderRadius: BorderRadius.circular(8)),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              "${p["palletId"]} · ${p["partNo"]}${(p["itemName"] as String).isNotEmpty ? " ${p["itemName"]}" : ""}",
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w600)),
                          Text(
                              "${p["n"]}码 · ${_fmtBatchQty((p["qty"] as num).toDouble())}件 · 位置:${p["loc"]}",
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.blueGrey)),
                          Text("${p["codes"]}",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.grey.shade600,
                                  fontFamily: "monospace")),
                        ]))),
            ]));
    var list = _records;
    final dk = _dq.trim().toLowerCase();
    if (dk.isNotEmpty) {
      list = list
          .where((r) =>
              r.goodsCode.toLowerCase().contains(dk) ||
              (r.mesPartNo ?? "").toLowerCase().contains(dk) ||
              (_agg?.extraMap[r.goodsCode.toUpperCase()]?.mesItemName ?? "")
                  .toLowerCase()
                  .contains(dk))
          .toList();
    }
    if (_df == "cx")
      list = list.where((r) => r.isCancel).toList();
    else if (_df == "valid") list = list.where((r) => !r.isCancel).toList();
    return Column(children: [
      head,
      Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
          child: Row(children: [
            Expanded(
                child: TextField(
              onChanged: (v) => setState(() => _dq = v),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                  hintText: "搜标签/零件/物料",
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  prefixIcon: const Icon(Icons.search, size: 17),
                  suffixIcon: _dq.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear, size: 15),
                          onPressed: () => setState(() => _dq = "")),
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8))),
            )),
            const SizedBox(width: 6),
            PopupMenuButton<String>(
                icon: const Icon(Icons.filter_alt_outlined, size: 20),
                tooltip: "按状态筛选",
                onSelected: (v) => setState(() => _df = v == _df ? "" : v),
                itemBuilder: (c) => const [
                      PopupMenuItem(value: "valid", child: Text("仅正常")),
                      PopupMenuItem(value: "cx", child: Text("仅作废")),
                      PopupMenuItem(value: "", child: Text("全部状态")),
                    ]),
          ])),
      Expanded(
        child: list.isEmpty
            ? const Center(
                child: Text("没有符合条件的记录", style: TextStyle(color: Colors.grey)))
            : ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: list.length,
                itemBuilder: (c, idx) {
                  var r = list[idx];
                  String posTxt = r.workType == 0
                      ? "站台${r.stationNo}"
                      : "货位${r.groundLocation}";
                  String timeTxt = r.scanTime.toString().substring(0, 19);
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "货码：${r.goodsCode}",
                                  style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                    "📍 $posTxt｜容器:${r.containerType ?? "未选择"}"),
                                Text("⏱ 采集时间：$timeTxt"),
                                Text(
                                    "📝 备注：${r.remark.isNotEmpty ? r.remark : "无"}"),
                                const SizedBox(height: 4),
                                Text(
                                  r.isCancel ? "⚠️ 已作废" : "✅ 正常",
                                  style: TextStyle(
                                      color: r.isCancel
                                          ? Colors.red
                                          : Colors.green),
                                ),
                              ],
                            ),
                          ),
                          // 右侧按钮区域：【查看】 + 【删除】
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: () {
                                  // 点击查看，打开ScanRecordDetailPage，把r传过去
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (ctx) =>
                                            ScanRecordDetailPage(record: r)),
                                  );
                                },
                                child: const Text("查看"),
                              ),
                              if (!archived)
                                TextButton(
                                  style: TextButton.styleFrom(
                                      foregroundColor: r.isCancel
                                          ? Colors.green
                                          : Colors.red),
                                  onPressed: () => _deleteRecord(r),
                                  child: Text(r.isCancel ? "恢复" : "作废"),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    ]);
  }
}

// ==========【新增页面：ScanRecordDetailPage 放在这里，BatchDetailPage后面】==========
class ScanRecordDetailPage extends StatefulWidget {
  final ScanRecord record;
  const ScanRecordDetailPage({super.key, required this.record});

  @override
  State<ScanRecordDetailPage> createState() => _ScanRecordDetailPageState();
}

class _ScanRecordDetailPageState extends State<ScanRecordDetailPage> {
  @override
  Widget build(BuildContext context) {
    final r = widget.record;
    String posTxt =
        r.workType == 0 ? "站台${r.stationNo}" : "货位${r.groundLocation}";
    String timeTxt = r.scanTime.toString().substring(0, 19);
    return Scaffold(
      appBar: AppBar(
        title: const Text("采集记录详情"),
        backgroundColor: const Color(0xFF515BD4),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "货码：${r.goodsCode}",
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            _detailItem("作业位置", posTxt),
            FutureBuilder<ShelfPlacement?>(
              future: _globalIsar.shelfPlacements
                  .filter()
                  .goodsCodeEqualTo(r.goodsCode.toUpperCase())
                  .findFirst(),
              builder: (ctx, s) => _detailItem(
                  "当前货位(账本)",
                  !s.hasData
                      ? "…"
                      : ((s.data?.loc ?? "").isEmpty ? "未登记" : s.data!.loc)),
            ),
            _detailItem("容器类型", r.containerType ?? "未选择"),
            _detailItem("采集时间", timeTxt),
            _detailItem("备注", r.remark.isNotEmpty ? r.remark : "无"),
            _detailItem("记录状态", r.isCancel ? "⚠️ 已作废" : "✅ 正常"),
            _detailItem("MES零件号", r.mesPartNo ?? "无"),
            _detailItem("MES数量", r.mesQty?.toString() ?? "无"),
            _detailItem("MES生产日期", r.mesCreateTime ?? "无"),
            FutureBuilder<RecordExtra?>(
              future: _globalIsar.recordExtras
                  .filter()
                  .goodsCodeEqualTo(r.goodsCode.toUpperCase())
                  .findFirst(),
              builder: (ctx, ex) {
                if (!ex.hasData) return const SizedBox.shrink();
                final e = ex.data!;
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _detailItem(
                          "托盘号", e.palletId.isEmpty ? "（单件，非整托）" : e.palletId),
                      if (e.palletId.isNotEmpty)
                        FutureBuilder<List<RecordExtra>>(
                          future: _globalIsar.recordExtras
                              .filter()
                              .palletIdEqualTo(e.palletId)
                              .findAll(),
                          builder: (ctx2, s2) => _detailItem(
                              "同托标签",
                              s2.hasData
                                  ? s2.data!.map((x) => x.goodsCode).join("、")
                                  : "…"),
                        ),
                      if ((e.mesItemName ?? "").isNotEmpty)
                        _detailItem("物料名称", e.mesItemName),
                      if (lotFromPrintDate(r.mesCreateTime ?? "", e.mesLotNo)
                          .isNotEmpty)
                        _detailItem(
                            "批次",
                            lotFromPrintDate(
                                r.mesCreateTime ?? "", e.mesLotNo)),
                      if ((e.operator ?? "").isNotEmpty)
                        _detailItem("采集人", e.operator),
                    ]);
              },
            ),
            if (r.workType == 0)
              FutureBuilder<Map>(
                future: _fetchAgvChain(r),
                builder: (ctx, f2) {
                  final d = f2.data;
                  if (d == null)
                    return _detailItem(
                        "AGV搬运链路",
                        f2.connectionState == ConnectionState.done
                            ? "无AGV任务记录（人工搬运或历史已清理）"
                            : "查询中…");
                  if (d.isEmpty)
                    return _detailItem("AGV搬运链路", "无AGV任务记录（人工搬运或历史已清理）");
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _detailItem("搬运路线", "${d["sp"]} → ${d["ep"]}"),
                        _detailItem(
                            "服务车辆",
                            (d["car"] ?? "").isEmpty
                                ? "未分配/未知"
                                : d["car"].toString()),
                        _detailItem("任务状态", (d["state"] ?? "").toString()),
                        if ((d["tl"] ?? "").toString().isNotEmpty)
                          _detailItem("节点时间", d["tl"].toString()),
                        if (d["chain"] is Map && (d["chain"] as Map).isNotEmpty)
                          _detailItem("出库链路", (() {
                            final ch = d["chain"] as Map;
                            final _fm = (Object? v) {
                              final n = v is num ? v.toInt() : 0;
                              if (n == 0) return "";
                              final dt = DateTime.fromMillisecondsSinceEpoch(n);
                              final p = (int x) => x.toString().padLeft(2, "0");
                              return "${p(dt.month)}-${p(dt.day)} ${p(dt.hour)}:${p(dt.minute)}";
                            };
                            const steps = [
                              ["created", "下单"],
                              ["accept", "接单"],
                              ["issue", "发料"],
                              ["call", "叫车"],
                              ["enqueue", "入队"],
                              ["dispatch", "下发"],
                              ["exe", "接令"],
                              ["pick", "叉出"],
                              ["arrive", "到站"],
                              ["transfer", "转MES"],
                              ["confirm", "签收"]
                            ];
                            final parts = <String>[];
                            for (final e in steps) {
                              final s = _fm(ch[e[0]]);
                              if (s.isNotEmpty) parts.add("${e[1]}$s");
                            }
                            return parts.join(" → ");
                          })()),
                      ]);
                },
              ),
          ],
        ),
      ),
    );
  }

  /// 反查该货码的AGV搬运链路：服务器（队列+任务沉淀）查询，失败静默返回空
  Future<Map> _fetchAgvChain(ScanRecord r) async {
    final code = r.goodsCode.toUpperCase();
    final server = await AuthStore.serverUrl();
    final tk = await AuthStore.token();
    if (server.isEmpty || tk.isEmpty) return {};
    try {
      final resp = await http.get(Uri.parse("$server/api/agv/taskOf?c=$code"),
          headers: {
            "Authorization": "Bearer $tk"
          }).timeout(const Duration(seconds: 6));
      final j = jsonDecode(utf8.decode(resp.bodyBytes));
      if (j is Map && j["ok"] == true && j["task"] is Map) {
        final t = j["task"] as Map;
        final carId = t["car"];
        return {
          "sp": t["sp"] ?? "?",
          "ep": t["ep"] ?? "?",
          "car": carId is num
              ? "AGV${carId.toInt().toString().padLeft(2, "0")}"
              : "",
          "state": t["stateText"] ?? "",
          "tl": t["tl"] ?? "",
          "chain": j["chain"] is Map
              ? Map.of(j["chain"] as Map)
              : const <String, dynamic>{}
        };
      }
    } catch (_) {}
    return {};
  }

  Widget _detailItem(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
              width: 90,
              child: Text("$label：",
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 16))),
          Expanded(child: Text(value, style: TextStyle(fontSize: 16))),
        ],
      ),
    );
  }
}

// ===================== 设置菜单主页 =====================
bool get _isWhRole =>
    Auth.user?.role == 'warehouse' ||
    Auth.user?.role == 'admin'; // 设置页系统配置类条目仅仓管/管理员可见

class SettingsMenuPage extends StatelessWidget {
  final Future<void> Function()? onWifi;
  const SettingsMenuPage({super.key, this.onWifi});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("设置"),
        backgroundColor: const Color(0xFF515BD4),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SysStatusCard(),
          if (_isWhRole && onWifi != null)
            _settingTile(context,
                icon: Icons.phone_android_outlined,
                color: Colors.deepOrange,
                title: "WiFi局域网服务",
                subtitle: "开启后电脑浏览器下载采集CSV",
                onTap: () => onWifi!()),
          const Divider(height: 24),
          _settingTile(
            context,
            icon: Icons.person_outline,
            color: const Color(0xFF515BD4),
            title: "账号与权限",
            subtitle: "改名 / 改密 / 我的登录设备 / 用户与功能管理 / 退出登录",
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const AccountPage())),
          ),
          _settingTile(
            context,
            icon: Icons.text_fields,
            color: const Color(0xFF7E57C2),
            title: "显示与扫码偏好",
            subtitle: "字号档位 / 自动聚焦 / 默认框型 / 领料默认值（存服务器换设备跟随）",
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const DisplayPrefsPage())),
          ),
          _settingTile(
            context,
            icon: Icons.dashboard_customize_outlined,
            color: const Color(0xFF00897B),
            title: "首页模块自定义",
            subtitle: "页签排序 / 隐藏 / 按使用习惯自动排（存服务器换设备跟随）",
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const TabCustomPage())),
          ),
          if (Auth.can("location_reg"))
            _settingTile(
              context,
              icon: Icons.shelves,
              color: Colors.teal,
              title: "位置登记",
              subtitle: "上架 / 移库 / 拣下 / 导入WPS货架账本",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const LocationRegPage())),
            )
          else
            _settingTile(
              context,
              icon: Icons.sync,
              color: Colors.teal,
              title: "一键对齐服务器",
              subtitle: "拉最新货位账本+零件全集（库存/领料/预约显示不对时点一下；只刷新不删本机数据，离线未传的扫描记录安全）",
              onTap: () async {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text("正在与服务器对齐…"),
                    backgroundColor: Colors.blueGrey,
                    duration: Duration(seconds: 2)));
                invalidatePartsBacking(); // ㉖v98 零件全集 5 分钟缓存一并强制过期
                final r =
                    await ledgerPullMerge(force: true); // 手动入口强制拉，不受20秒节流跳过
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(r["ok"] == true
                        ? "✅ 已对齐服务器：新增 ${r["added"]} · 更新 ${r["updated"]} · 删除 ${r["deleted"]}（共 ${r["total"]} 行）"
                        : "对齐失败：${r["msg"]}（检查网络或服务器地址）"),
                    backgroundColor:
                        r["ok"] == true ? Colors.green : Colors.red));
              },
            ),
          if (_isWhRole)
            _settingTile(
              context,
              icon: Icons.qr_code_2,
              color: const Color(0xFF00897B),
              title: "物料号补录",
              subtitle: "扫货架标签查MES补物料号（导出表物料号列老数据回补；同零件号自动扩散，重复扫自动去重）",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const MitemBackfillPage())),
            ),
          if (_isWhRole)
            _settingTile(
              context,
              icon: Icons.dns_outlined,
              color: const Color(0xFF3F51B5),
              title: "MES服务器设置",
              subtitle: "服务地址 / 账号登录 / 退出登录",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const MesSettingPage())),
            ),
          _settingTile(
            context,
            icon: Icons.dashboard_outlined,
            color: const Color(0xFF5C6BC0),
            title: "控制台驾驶舱",
            subtitle: "站台看板 / 零件档案 / 流水追溯 / 导出 / 设备异常（内嵌网页全功能）",
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const ConsoleWebPage())),
          ),
          if (_isWhRole)
            _settingTile(
              context,
              icon: Icons.local_shipping_outlined,
              color: const Color(0xFF00897B),
              title: "WMAS(AGV)设置",
              subtitle: "调度服务地址 / 一键建任务账号",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const WmasSettingPage())),
            ),
          if (_isWhRole)
            _settingTile(
              context,
              icon: Icons.smart_toy_outlined,
              color: const Color(0xFF37474F),
              title: "AGV调度系统(哈工库讯)",
              subtitle: "登录账号 / 实时大屏地址（AGV模块数据源）",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const AgvSettingPage())),
            ),
          if (Auth.can("agv_monitor"))
            _settingTile(
              context,
              icon: Icons.insights_outlined,
              color: const Color(0xFF3949AB),
              title: "数据驾驶舱",
              subtitle: "今日出入库/AGV/站台 实时KPI与7日趋势",
              onTap: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => const DashPage())),
            ),
          if (Auth.can("agv_monitor"))
            _settingTile(
              context,
              icon: Icons.speed_outlined,
              color: const Color(0xFF283593),
              title: "AGV效率报表",
              subtitle: "各车任务量/平均耗时/7×24搬运热力",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const AgvReportPage())),
            ),
          if (Auth.can("agv_monitor"))
            _settingTile(
              context,
              icon: Icons.grid_view_outlined,
              color: const Color(0xFF00897B),
              title: "货位占用图",
              subtitle: "AGV货架/地面库位 实时在库热力视图",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const LocMapPage())),
            ),
          if (_isWhRole)
            _settingTile(
              context,
              icon: Icons.monitor_heart_outlined,
              color: const Color(0xFF455A64),
              title: "设备诊断",
              subtitle: "数据库/网络/权限自查 · 异常日志导出",
              onTap: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => const DiagPage())),
            ),
          _settingTile(
            context,
            icon: Icons.volume_up_outlined,
            color: Colors.teal,
            title: "通知与语音",
            subtitle: "系统通知/悬浮横幅/自定义铃声/扫码语音播报(离线包可下载)",
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const SoundVibrationPage())),
          ),
          if (_isWhRole)
            _settingTile(
              context,
              icon: Icons.fact_check_outlined,
              color: const Color(0xFF6D4C41),
              title: "操作审计日志",
              subtitle: "关键操作流水 / 一键导出排查",
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const AuditLogPage())),
            ),
          _settingTile(
            context,
            icon: Icons.system_update_alt,
            color: const Color(0xFF00897B),
            title: "检查更新",
            subtitle:
                "当前 v${AppUpdater.localVersion}+${AppUpdater.localBuild} · 手动查询服务器新版本",
            onTap: () => AppUpdater.checkAtLaunch(manual: true),
          ),
        ],
      ),
    );
  }

  Widget _settingTile(BuildContext context,
      {required IconData icon,
      required Color color,
      required String title,
      required String subtitle,
      required VoidCallback onTap}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: CircleAvatar(
            backgroundColor: color.withOpacity(0.12),
            child: Icon(icon, color: color)),
        title: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
        subtitle: Text(subtitle,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
        trailing: const Icon(Icons.chevron_right, color: Colors.grey),
        onTap: onTap,
      ),
    );
  }
}

// ===================== 声音和震动设置页 =====================
class SoundVibrationPage extends StatefulWidget {
  const SoundVibrationPage({super.key});
  @override
  State<SoundVibrationPage> createState() => _SoundVibrationPageState();
}

class _SoundVibrationPageState extends State<SoundVibrationPage> {
  bool _sound = true;
  bool _vibration = true;
  bool _voice = true;
  bool _voiceNotify = false; // ㉖v332 语音通知（默认关）
  Set<String> _voiceKindsSel = {}; // ㉖v333 语音通知类别白名单（_load 同步；空=全不读）
  // ㉖v53 三档：2=弹横幅+声音 1=静默进中心 0=关闭（默认值在 _load 按 RemindPrefs 兜底）
  int _nNew = 2,
      _nUrge = 2,
      _nArrive = 2,
      _nResult = 1,
      _nWatch = 1,
      _nStock = 2,
      _nCar = 2,
      _nInsp = 2;
  double _rate = 0.55;
  bool _loaded = false;
  bool _notifGranted = false;
  bool? _ttsOk;

  @override
  void initState() {
    super.initState();
    _load();
    PrefsSync.changed.addListener(_load); // ㉖B14 服务器回写后刷新开关状态
  }

  final ValueNotifier<double> _vpProg = ValueNotifier<double>(-1);
  @override
  void dispose() {
    PrefsSync.changed.removeListener(_load);
    _vpProg.dispose();
    super.dispose();
  }

  Future<void> _voicePackAction() async {
    final vid = await VoicePack.voiceId(); // ㊱v348 默认 matcha；可选 Kokoro v1.1 试验档（旧 kokoro0 仍自动回退）
    final kOk = VoicePack.isKokoro(vid); // ㊱v348 文案按档分流（体积/来源如实标注）
    // ㊱v345 停用态先判：ready() 在停用时返回 false，旧版把「已停用」当「未安装」→
    // 下载成功后点行仍弹下载框，重新启用/删除入口永远到不了（12-22 现场实锤入口死锁）。
    final dis = await VoicePack.disabled(vid);
    if (!mounted) return;
    if (dis) {
      final yes = await showDialog<bool>(
          context: context,
          builder: (c2) => AlertDialog(
                title: const Text("离线引擎已停用（崩溃保护）",
                    style: TextStyle(color: Colors.orange)),
                content: const Text(
                    "连续两次在语音合成时异常退出，已临时降级为数字拼播（24小时后自动恢复）。\n\n旧版本遗留的停用标记升级后已自动放开；如确认是断电等偶发问题可立即重新启用；再次连续崩溃会再次自动停用。"),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c2, false),
                      child: const Text("保持停用")),
                  FilledButton(
                      onPressed: () => Navigator.pop(c2, true),
                      child: const Text("重新启用"))
                ],
              ));
      if (yes == true) {
        await VoicePack.setDisabled(false);
        if (mounted) setState(() {});
      }
      return;
    }
    final installed = await VoicePack.ready(); // ㊱v340 过渡期旧包兜底也算已装（与播报口径一致）
    if (!mounted) return;
    if (installed) {
      final yes = await showDialog<bool>(
          context: context,
          builder: (c2) => AlertDialog(
                title: Text(
                    "离线语音包已安装（${VoicePack.voiceName(vid)}）"),
                content: Text(kOk
                    ? "约186MB Kokoro v1.1 官方模型在本地，无系统TTS时自动启用。删除后回落默认女声。"
                    : "约125MB官方原版模型在本地，无系统TTS时自动启用。删除后回落数字拼播。"),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c2, false),
                      child: const Text("关闭")),
                  TextButton(
                      onPressed: () => Navigator.pop(c2, true),
                      child:
                          const Text("删除", style: TextStyle(color: Colors.red)))
                ],
              ));
      if (yes == true) {
        await VoicePack.remove(vid);
        if (mounted) setState(() {});
      }
      return;
    }
    final yes = await showDialog<bool>(
        context: context,
        builder: (c2) => AlertDialog(
              title: Text("下载${VoicePack.voiceName(vid)}语音包？"),
              content: Text(kOk
                  ? "从局域网服务器下载约186MB Kokoro v1.1 官方中文语音模型（仅一次，不耗外网流量）。业务词声调已按词典修正；试验音色，若本机异常退出会自动切回默认女声。"
                  : "从局域网服务器下载约125MB官方原版中文语音模型（仅一次，不耗外网流量）。下载中可继续使用，完成后播报自动升级为真人音色，「单」等字的声调按词典修正。"),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c2, false),
                    child: const Text("取消")),
                FilledButton(
                    onPressed: () => Navigator.pop(c2, true),
                    child: const Text("下载"))
              ],
            ));
    if (yes != true || !mounted) return;
    _vpProg.value = 0;
    final r = await VoicePack.download((p) => _vpProg.value = p, vid);
    _vpProg.value = -1;
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r["ok"] == true
            ? '语音包已安装，点「试听语音播报」验证'
            : '下载失败：' + (r["msg"] ?? "").toString()),
        backgroundColor: r["ok"] == true ? Colors.green : Colors.red));
  }

  /// ㊱v348 音色选择：默认 matcha 不动；Kokoro v1.1 试验档选中即切换，未装先下载，
  /// 崩溃停用档如实提示（重新下载=显式重试）。下载成功后自动切到该档。
  Future<void> _voicePickAction() async {
    final cur = await VoicePack.voiceId();
    if (!mounted) return;
    final pick = await showDialog<String>(
        context: context,
        builder: (c2) => SimpleDialog(
              title: const Text('选择播报音色'),
              children: [
                for (final v in VoicePack.voices)
                  FutureBuilder<bool>(
                      future: VoicePack.installed(v['id']),
                      builder: (cc, ss) => RadioListTile<String>(
                            dense: true,
                            value: v['id']!,
                            groupValue: cur,
                            title: Text(v['name']!,
                                style: const TextStyle(fontSize: 14)),
                            subtitle: Text(
                                v['id'] == 'matcha'
                                    ? '官方原版约125MB，声调词典修正'
                                    : 'Kokoro v1.1 官方包约186MB（试验）${ss.data == true ? '，已下载' : '，未下载'}',
                                style: const TextStyle(fontSize: 11)),
                            onChanged: (x) => Navigator.pop(c2, x),
                          )),
              ],
            ));
    if (pick == null || pick == cur || !mounted) return;
    await VoicePack.setVoiceId(pick);
    if (!mounted) return;
    setState(() {});
    if (!await VoicePack.installed(pick)) {
      if (!mounted) return;
      final yes = await showDialog<bool>(
          context: context,
          builder: (c3) => AlertDialog(
                title: Text('下载${VoicePack.voiceName(pick)}语音包？'),
                content: const Text(
                    '从局域网服务器下载约186MB Kokoro v1.1 官方中文语音模型（仅一次，不耗外网流量）。业务词声调已按词典修正；若本机异常退出会自动切回默认女声。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c3, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c3, true),
                      child: const Text('下载'))
                ],
              ));
      if (yes != true || !mounted) return;
      _vpProg.value = 0;
      final r = await VoicePack.download((p) => _vpProg.value = p, pick);
      _vpProg.value = -1;
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(r["ok"] == true
              ? '音色包已安装，点「试听语音播报」验证'
              : '下载失败：' + (r["msg"] ?? "").toString()),
          backgroundColor: r["ok"] == true ? Colors.green : Colors.red));
      return;
    }
    if (await VoicePack.disabled(pick)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('该音色曾因异常退出被停用；可在离线语音包入口重新下载试用'),
          backgroundColor: Colors.orange));
    }
  }

  Future<void> _load() async {
    final sp = await SharedPreferences.getInstance();
    setState(() {
      _sound = sp.getBool(AppSettings.keySound) ?? true;
      _vibration = sp.getBool(AppSettings.keyVibration) ?? true;
      _voice = sp.getBool(RemindPrefs.kVoice) ?? true;
      _nNew = RemindPrefs.levelOfSp(sp, RemindPrefs.kNew);
      _nUrge = RemindPrefs.levelOfSp(sp, RemindPrefs.kUrge);
      _nArrive = RemindPrefs.levelOfSp(sp, RemindPrefs.kArrive);
      _nResult = RemindPrefs.levelOfSp(sp, RemindPrefs.kResult);
      _nWatch = RemindPrefs.levelOfSp(sp, RemindPrefs.kWatch);
      _nStock = RemindPrefs.levelOfSp(sp, RemindPrefs.kStock);
      _nCar = RemindPrefs.levelOfSp(sp, RemindPrefs.kCar);
      _nInsp = RemindPrefs.levelOfSp(sp, RemindPrefs.kInsp);
      _rate = sp.getDouble('remind_speech_rate') ?? 0.55;
      _voiceNotify =
          sp.getBool(RemindPrefs.kVoiceNotify) ?? false; // ㉖v332 语音通知（默认关）
      _voiceKindsSel = (sp.getStringList(RemindPrefs.kVoiceKinds) ??
              RemindPrefs.voiceKindKeys)
          .toSet(); // ㉖v333 缺省=全类别
      _loaded = true;
    });
    _notifGranted = await NotifyService.notificationsEnabled();
    _ttsOk = await NotifyService.ttsAvailable();
    if (mounted) setState(() {});
  }

  // ㉖v53 三档分级保存：2弹横幅 1静默进中心 0关闭（同步界面绑定字段防弹回）
  Future<void> _setLv(String key, int v) async {
    await RemindPrefs.setLevelKey(key, v);
    PrefsSync.pushAll();
    setState(() {
      if (key == RemindPrefs.kNew)
        _nNew = v;
      else if (key == RemindPrefs.kUrge)
        _nUrge = v;
      else if (key == RemindPrefs.kArrive)
        _nArrive = v;
      else if (key == RemindPrefs.kResult)
        _nResult = v;
      else if (key == RemindPrefs.kWatch)
        _nWatch = v;
      else if (key == RemindPrefs.kStock)
        _nStock = v;
      else if (key == RemindPrefs.kCar)
        _nCar = v;
      else if (key == RemindPrefs.kInsp) _nInsp = v;
    });
  }

  Future<void> _setKey(String key, bool v) async {
    await RemindPrefs.setEnabled(key, v);
    PrefsSync.pushAll(); // ㉖B14 提醒订阅/语音开关上云（fire-and-forget）
    setState(() {
      // 同步界面绑定字段：否则Switch读旧值弹回，表现为关不掉
      if (key == RemindPrefs.kVoice) _voice = v;
      if (key == RemindPrefs.kVoiceNotify) _voiceNotify = v; // ㉖v332
    });
  }

  // ㉖v53 三档选择器：一行类别 + 三个档位 chip（弹横幅/静默/关闭）
  Widget _lvChip(int cur, int v, String label, String key) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: ChoiceChip(
            padding: const EdgeInsets.symmetric(vertical: 7),
            label: Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: cur == v ? FontWeight.w600 : FontWeight.normal,
                    color: cur == v ? Colors.white : Colors.blueGrey)),
            selected: cur == v,
            showCheckmark: false,
            selectedColor: v == 2
                ? const Color(0xFF515BD4)
                : v == 1
                    ? const Color(0xFF78909C)
                    : const Color(0xFF90A4AE),
            backgroundColor: const Color(0xFFF0F2F7),
            onSelected: (_) => _setLv(key, v),
          ),
        ),
      );
  Widget _lvCard(String key, int val, String title, String sub,
          {bool allowOff = true}) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(sub,
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 8),
              Row(children: [
                _lvChip(val, 2, "弹横幅", key),
                _lvChip(val, 1, "静默", key),
                if (allowOff) _lvChip(val, 0, "关闭", key),
              ]),
            ],
          ),
        ),
      );

  Future<void> _askNotifPerm() async {
    final ok = await NotifyService.ensurePermission();
    if (!mounted) return;
    setState(() => _notifGranted = ok);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? "通知权限已开启" : "未获得通知权限：请到系统设置→应用→通知里手动开启"),
        backgroundColor: ok ? Colors.green : Colors.orange));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(
        title: const Text("通知与提醒"),
        backgroundColor: const Color(0xFF515BD4),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: _notifGranted ? null : const Color(0xFFFFF3E0),
            child: ListTile(
              leading: Icon(Icons.notifications_active,
                  color: _notifGranted ? Colors.green : Colors.orange),
              title: Text(_notifGranted ? "系统通知已开启" : "系统通知未开启",
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              subtitle: Text(
                  _notifGranted
                      ? "待接单/催单/到站提醒将以悬浮横幅+锁屏通知送达，铃声为闹钟音量"
                      : "息屏/后台收不到提醒，点此去授权",
                  style: const TextStyle(fontSize: 12)),
              trailing: _notifGranted ? null : const Icon(Icons.chevron_right),
              onTap: _notifGranted ? null : _askNotifPerm,
            ),
          ),
          const SizedBox(height: 8),
          const Padding(
              padding: EdgeInsets.fromLTRB(4, 8, 4, 6),
              child: Text("提醒类别 · 三档分级（弹横幅=悬浮+铃声打扰｜静默=只进消息中心亮角标不打扰｜关闭=不接收）",
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.blueGrey))),
          _lvCard(RemindPrefs.kNew, _nNew, "待接单提醒", "新领料单/超时放开/转派给你"),
          _lvCard(RemindPrefs.kUrge, _nUrge, "催单提醒", "领料员催接单/催备料"),
          _lvCard(RemindPrefs.kArrive, _nArrive, "到站催扫提醒", "货架到站台超时未扫码发料"),
          _lvCard(
              RemindPrefs.kResult, _nResult, "结果动态提醒", "接单/备齐/签收/驳回/取消/归位闭环"),
          _lvCard(
              RemindPrefs.kWatch, _nWatch, "预约到料提醒", "关注的零件入库时通知（库存页·我的预约）"),
          _lvCard(RemindPrefs.kStock, _nStock, "断料预警提醒", "零件在架清零时通知仓管与相关物料员"),
          _lvCard(RemindPrefs.kCar, _nCar, "车辆告警提醒",
              "AGV急停/通讯断开/故障/低电，恢复时复位（安全底线：最低静默，不可关）",
              allowOff: false),
          _lvCard(RemindPrefs.kInsp, _nInsp, "检验协助提醒", "检验员发单/出结论请求协助、超时催办"),
          const SizedBox(height: 8),
          const Padding(
              padding: EdgeInsets.fromLTRB(4, 8, 4, 6),
              child: Text("扫码反馈",
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.blueGrey))),
          Card(
            color: _ttsOk == false ? const Color(0xFFFFF3E0) : null,
            child: SwitchListTile(
              value: _voice,
              activeColor: const Color(0xFF00897B),
              title:
                  const Text("语音播报（零件号后四位+件数）", style: TextStyle(fontSize: 15)),
              subtitle: Text(
                  _ttsOk == false
                      ? "⚠️本机未检测到TTS引擎，将回退提示音"
                      : "例：扫 6608453824 → 播报「三八二四，二十五件」",
                  style: const TextStyle(fontSize: 12)),
              onChanged: (v) async {
                await _setKey(RemindPrefs.kVoice, v);
                if (v) await NotifyService.speak("测试播报");
              },
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        "播报语速：${_rate < 0.45 ? "慢" : _rate > 0.65 ? "快" : "中"}",
                        style: const TextStyle(fontSize: 14)),
                    Slider(
                      value: _rate,
                      min: 0.3,
                      max: 0.9,
                      activeColor: const Color(0xFF00897B),
                      onChanged: (v) => setState(() => _rate = v),
                      onChangeEnd: (v) async {
                        await RemindPrefs.setRate(v);
                        PrefsSync.pushAll(); // ㉖B14 语速上云
                        await NotifyService.speakPartQty("660843824", "25");
                      },
                    ),
                  ]),
            ),
          ),
          Card(
              child: SwitchListTile(
                  value: _sound,
                  activeColor: const Color(0xFF515BD4),
                  title:
                      const Text("提示音（无语音时兜底）", style: TextStyle(fontSize: 15)),
                  subtitle: const Text("语音播报关闭或不可用时，扫码成功播放",
                      style: TextStyle(fontSize: 12)),
                  onChanged: (v) async {
                    await AppSettings.setSoundEnabled(v);
                    setState(() => _sound = v);
                  })),
          Card(
              child: SwitchListTile(
                  value: _vibration,
                  activeColor: const Color(0xFF515BD4),
                  title: const Text("扫码成功震动", style: TextStyle(fontSize: 15)),
                  onChanged: (v) async {
                    await AppSettings.setVibrationEnabled(v);
                    setState(() => _vibration = v);
                    if (v) {
                      try {
                        if ((await Vibration.hasVibrator()) ?? false)
                          await Vibration.vibrate(duration: 120);
                      } catch (_) {}
                    }
                  })),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF515BD4),
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 48)),
            onPressed: () async {
              await NotifyService.test();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text("已发测试通知：看横幅与听铃声（息屏测试请先锁屏再等30秒轮询）"),
                  backgroundColor: Colors.green));
            },
            icon: const Icon(Icons.volume_up),
            label: const Text("发送测试通知（验证铃声/横幅/锁屏）"),
          ),
          const SizedBox(height: 10),
          Card( // ㉖v332 语音通知：消息横幅到达时朗读内容（音色固定为标准女声）
              child: SwitchListTile(
                  value: _voiceNotify,
                  activeColor: const Color(0xFF00897B),
                  title: const Text('语音通知（消息到达时朗读）',
                      style: TextStyle(fontSize: 15)),
                  subtitle: const Text(
                      '新领料单/催单/到站等弹横幅的消息，到达时语音读出标题与内容；播报音色固定为标准女声',
                      style: TextStyle(fontSize: 12)),
                  onChanged: (v) async {
                    await _setKey(RemindPrefs.kVoiceNotify, v);
                    if (v) {
                      // ㉖v333 去卡顿：旧版 await 试听=界面线程同步等引擎加载+合成（数秒假死）。
                      // 改即时回显+后台预热+不等待试听；模型缺失时预热顺带后台补装。
                      unawaited(VoicePack.warmup());
                      unawaited(NotifyService.speak("语音通知已开启")
                          .catchError((Object _) => false));
                      if (mounted)
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                            content: Text("已开启：新消息到达将语音朗读（引擎后台准备中）"),
                            backgroundColor: Colors.green,
                            duration: Duration(seconds: 2)));
                    }
                  })),
          if (_voiceNotify) ...[
            const SizedBox(height: 10),
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('语音通知范围（勾选的类别才朗读）',
                              style: TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          const Text(
                              '与横幅档位独立：静默档消息勾选后也会读；完全关闭的类别不读。不勾=全不读。',
                              style:
                                  TextStyle(fontSize: 11, color: Colors.grey)),
                          const SizedBox(height: 6),
                          Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final e in const [
                                  [RemindPrefs.kNew, '新领料单'],
                                  [RemindPrefs.kUrge, '催单'],
                                  [RemindPrefs.kArrive, '到站催扫'],
                                  [RemindPrefs.kResult, '结果动态'],
                                  [RemindPrefs.kWatch, '预约到料'],
                                  [RemindPrefs.kStock, '断料/缺料'],
                                  [RemindPrefs.kCar, '车辆告警'],
                                  [RemindPrefs.kInsp, '检验协助'],
                                ])
                                  FilterChip(
                                      label: Text(e[1],
                                          style: const TextStyle(fontSize: 12)),
                                      selected: _voiceKindsSel.contains(e[0]),
                                      selectedColor: const Color(0xFFB2DFDB),
                                      onSelected: (on) async {
                                        final s = {..._voiceKindsSel};
                                        if (on)
                                          s.add(e[0]);
                                        else
                                          s.remove(e[0]);
                                        await RemindPrefs.setVoiceKinds(s);
                                        if (mounted)
                                          setState(() => _voiceKindsSel = s);
                                      }),
                              ]),
                        ]))),
          ],
          const SizedBox(height: 10),
          Card(
              child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.cloud_download_outlined,
                      color: Color(0xFF3949AB)),
                  title: const Text('离线语音包（无系统TTS设备可选）',
                      style: TextStyle(fontSize: 14)),
                  subtitle: FutureBuilder<String>(
                      future: NotifyService.engineLabel(),
                      builder: (cc, ss) => Text(
                          ss.hasData ? '当前播报引擎：' + ss.data! : '检测中…',
                          style: const TextStyle(fontSize: 11.5))),
                  trailing: ValueListenableBuilder<double>(
                      valueListenable: _vpProg,
                      builder: (cc, v, __) => v >= 0 && v < 100
                          ? SizedBox(
                              width: 60,
                              child: LinearProgressIndicator(
                                  value: v / 100, minHeight: 6))
                          // ㊱v344 停用态把恢复入口做成可见按钮（旧版藏在一个弹窗里，
                          // 用户不知道点哪→下载后仍数字拼播无人救）
                          : FutureBuilder<bool>(
                              future: VoicePack.disabled(),
                              builder: (c3, ds) => ds.data == true
                                  ? TextButton(
                                      onPressed: () async {
                                        await VoicePack.setDisabled(false);
                                        if (mounted) setState(() {});
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(const SnackBar(
                                                  content: Text(
                                                      '离线语音已重新启用，下一条通知即用真人音色')));
                                        }
                                      },
                                      child: const Text('重新启用',
                                          style: TextStyle(fontSize: 12)))
                                  : const Icon(Icons.chevron_right))),
                  onTap: _voicePackAction)),
          // ㊱v348 音色切换（用户拍板：保留默认 matcha，可切换 Kokoro v1.1 官方 int8 试验档）
          Card(
              child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.record_voice_over_outlined,
                      color: Color(0xFF3949AB)),
                  title: const Text('播报音色', style: TextStyle(fontSize: 14)),
                  subtitle: FutureBuilder<String>(
                      future: VoicePack.voiceId(),
                      builder: (cc, ss) => Text(
                          ss.hasData
                              ? '当前：${VoicePack.voiceName(ss.data!)}'
                              : '检测中…',
                          style: const TextStyle(fontSize: 11.5))),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _voicePickAction)),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.grey.shade200,
                foregroundColor: Colors.black87,
                minimumSize: const Size(double.infinity, 48)),
            onPressed: () => NotifyService.speakPartQty("660843824", "25"),
            icon: const Icon(Icons.record_voice_over),
            label: const Text("试听语音播报"),
          ),
          const SizedBox(height: 8),
          const Text(
              "提醒铃声：把任意 wav 命名为 reminder.wav 放到 APK 的 res/raw/reminder 即为自定义铃声（当前用占位音，可联系管理员替换）。",
              style: TextStyle(fontSize: 11, color: Colors.grey)),
        ],
      ),
    );
  }
}

// ===================== ㉑ 消息中枢：分组卡片流（仿系统信息App会话列表） =====================
// ===================== ㉖ 消息中枢（会话式两级：一级分类列表·二级明细，看过红点消失） =====================
const _kHubGroups = <Map<String, dynamic>>[
  {
    "key": "work",
    "name": "派单与超时",
    // ㉖v199e req_rush（急料提交/催接）一直无人登记→掉"其他与系统"兜底组，
    // 用户点"急料｜胡志文 提交了领料单"跳不了领料页的成因之一
    "types": ["req_new", "req_rush", "req_timeout", "req_reassign"],
    "icon": Icons.assignment_add,
    "color": Color(0xFF515BD4)
  },
  {
    "key": "urge",
    "name": "催单",
    "types": ["req_urge"],
    "icon": Icons.alarm,
    "color": Color(0xFFE65100)
  },
  {
    "key": "flow",
    "name": "接单与进度",
    "types": [
      "req_accept",
      "req_ready",
      "req_ready_wh",
      "req_done",
      "req_confirm",
      "req_reject",
      "req_cancel",
      "req_flow"
    ],
    "icon": Icons.local_shipping,
    "color": Color(0xFF00897B)
  },
  {
    "key": "arrive",
    "name": "到站与移库",
    "types": ["req_arrive", "transfer_done"],
    "icon": Icons.inbox,
    "color": Color(0xFFFF8F00)
  },
  {
    "key": "car",
    "name": "车辆告警",
    "types": ["car_alarm"],
    "icon": Icons.error,
    "color": Color(0xFFD32F2F)
  },
  {
    "key": "insp",
    "name": "检验协助",
    "types": ["inspect"],
    "icon": Icons.fact_check_outlined,
    "color": Color(0xFF7B1FA2)
  },
  {
    "key": "stock",
    "name": "断料与预约",
    "types": [
      "stock_out",
      "watch_in",
      "shortage",
      "shortage_done"
    ], // ㉖v199e 断料闭环两类此前也掉兜底组
    "icon": Icons.inventory_2,
    "color": Color(0xFF546E7A)
  },
  {
    // ㉖v199e 账实与系统告警独立组：ghost_out（幽灵出库/未上账滞留/重复流水）、
    // loc_conflict 位货冲突、wmas_auth 凭证掉线、sys_err 系统异常——此前全堆"其他"
    // 与闲聊消息混在一起，且条目不可点（无 reqId）；本组条目按类型跳库存/流水/诊断页
    "key": "alert",
    "name": "账实与系统告警",
    "types": ["ghost_out", "loc_conflict", "wmas_auth", "sys_err"],
    "icon": Icons.policy_outlined,
    "color": Color(0xFFC62828)
  },
  {
    "key": "other",
    "name": "其他与系统",
    "types": [],
    "icon": Icons.notifications_none,
    "color": Color(0xFF9E9E9E)
  },
];
const _kHubKnown = {
  "req_new",
  "req_rush",
  "req_timeout",
  "req_reassign",
  "req_urge",
  "req_accept",
  "req_ready",
  "req_ready_wh",
  "req_done",
  "req_confirm",
  "req_reject",
  "req_cancel",
  "req_flow",
  "req_arrive",
  "transfer_done",
  "car_alarm",
  "stock_out",
  "watch_in",
  "shortage",
  "shortage_done",
  "ghost_out",
  "loc_conflict",
  "wmas_auth",
  "sys_err",
};

class MessageHubPage extends StatefulWidget {
  final VoidCallback onOpenReq;
  final VoidCallback? onOpenAgv; // ㉖v50 车辆告警一键直达 AGV 看板
  // ㉖v193f 改 required：此前 nullable + "缺失回退领料页"保底，底部导航那个构造点漏传
  // → 车辆告警(onJumpTab('agv'))被静默兜到领料页（用户实锤）。required 后漏传编译期即报错。
  final void Function(String tab) onOpenTab; // ㉖v199e 线程页按消息类型精准跳页签
  const MessageHubPage(
      {super.key,
      required this.onOpenReq,
      required this.onOpenTab,
      this.onOpenAgv});
  @override
  State<MessageHubPage> createState() => _MessageHubPageState();
}

class _MessageHubPageState extends State<MessageHubPage> {
  List<Map> _msgs = [];
  bool _loading = true;
  String _err = "";

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _loading = true;
        _err = "";
      });
    final r = await AuthApi.notificationsHistory(limit: 100);
    if (!mounted) return;
    if (r["ok"] == true) {
      final list = List<Map>.from(r["notifications"] ?? []);
      list.sort((a, b) =>
          (b["time"] ?? "").toString().compareTo((a["time"] ?? "").toString()));
      setState(() {
        _msgs = list;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _err = (r["msg"] ?? "加载失败").toString();
      });
    }
  }

  List<Map> _of(Map g) {
    final ts = List<String>.from(g["types"] ?? []);
    return _msgs.where((m) {
      final tp = m["type"]?.toString() ?? "";
      return ts.isEmpty ? !_kHubKnown.contains(tp) : ts.contains(tp);
    }).toList();
  }

  int _tsOf(Map m) =>
      DateTime.tryParse(m["time"]?.toString() ?? "")?.millisecondsSinceEpoch ??
      0;

  /// ㉖v50 未处理车辆告警：急停/红牌/升级且尚无"恢复/已认领"跟进 → 置顶提醒
  bool _carUnresolved(Map m) {
    if ((m["type"]?.toString() ?? "") != "car_alarm") return false;
    final t = m["text"]?.toString() ?? "";
    if (t.startsWith("✅") || t.contains("已恢复") || t.contains("已认领")) {
      return false;
    }
    final mt = RegExp(r'AGV(\d+)').firstMatch(t)?.group(1);
    for (final x in _msgs) {
      if ((x["type"]?.toString() ?? "") != 'car_alarm') continue;
      final xt = x["text"]?.toString() ?? '';
      if (!(xt.startsWith('✅') || xt.contains('已恢复') || xt.contains('已认领'))) {
        continue;
      }
      if (mt == null || mt.isEmpty || xt.contains('AGV$mt')) {
        if (_tsOf(x) > _tsOf(m)) return false;
      }
    }
    return true;
  }

  String _rel(String t) {
    final d = DateTime.tryParse(t);
    if (d == null) return "";
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return "刚刚";
    if (diff.inMinutes < 60) return "${diff.inMinutes}分钟前";
    if (diff.inHours < 24) return "${diff.inHours}小时前";
    if (diff.inDays < 2) return "昨天";
    if (diff.inDays < 8) return "${diff.inDays}天前";
    return "${d.month}月${d.day}日";
  }

  void _openGroup(Map g) async {
    final ms = _of(g);
    // ㉖v199e 修黑屏（实锤：消息详情一点就黑屏）：_tapMsg 的 jump() 已经弹掉线程页，
    // 本回调再连弹两层（它注释里以为栈顶还是线程页）→ 实际弹掉 消息中心+主页 = 路由栈空 = 黑屏。
    // 职责归位一层不多一层不少：线程页=jump 弹；消息中心=这里弹；主页只切页签不弹。
    void leave(void Function() go) {
      Navigator.of(context).pop(); // 只弹消息中心自己这一层
      go();
    }

    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => _HubThreadPage(
                title: g["name"] as String,
                icon: g["icon"] as IconData,
                color: g["color"] as Color,
                msgs: ms,
                onJumpReq: () => leave(widget.onOpenReq),
                // ㉖v193f onOpenTab 已 required（此前 nullable+缺失回退领料页正是车辆告警进错页根因），直调即可
                onJumpTab: (tab) => leave(() => widget.onOpenTab(tab)))));
    final ts = List<String>.from(g["types"] ?? []);
    if (ts.isNotEmpty) unawaited(AuthApi.notificationsReadGroup(ts));
    if (mounted) _load();
  }

  Future<void> _readAll() async {
    await AuthApi.notificationsReadAll();
    if (mounted) _load();
  }

  /// ㉖v50 未处理车辆告警置顶卡：不管下面堆了多少普通消息，急停/红牌永远第一屏可见
  Widget _hubCarAlert(List<Map> alerts, VoidCallback onTap) {
    final oldest = alerts.map(_tsOf).reduce((a, b) => a < b ? a : b);
    final waitMin =
        ((DateTime.now().millisecondsSinceEpoch - oldest) / 60000).floor();
    final waitTxt = waitMin < 1
        ? '刚刚'
        : waitMin < 60
            ? '已等 ${waitMin} 分钟'
            : '已等 ${(waitMin / 60).floor()} 小时';
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      color: const Color(0xFFFFEBEE),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFD32F2F), width: 1.4)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const Icon(Icons.error, color: Color(0xFFD32F2F), size: 20),
                const SizedBox(width: 6),
                const Text("未处理车辆告警",
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFFB71C1C))),
                const SizedBox(width: 8),
                Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(
                        color: const Color(0xFFD32F2F),
                        borderRadius: BorderRadius.circular(9)),
                    child: Text("${alerts.length} 条 · $waitTxt",
                        style: const TextStyle(
                            fontSize: 10.5, color: Colors.white))),
                const Spacer(),
                const Icon(Icons.chevron_right,
                    size: 18, color: Color(0xFFD32F2F)),
              ]),
              for (final m in alerts.take(3))
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(m["text"]?.toString() ?? "",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5, color: Color(0xFF7f1d1d))),
                ),
              if (alerts.length > 3)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text("…另有 ${alerts.length - 3} 条，点此查看全部",
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF9a3412))),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalUnread = _msgs.where((m) => m["read"] != true).length;
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7FA),
      appBar: AppBar(
          title: Row(mainAxisSize: MainAxisSize.min, children: [
            const Text("消息",
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            if (totalUnread > 0)
              Container(
                  margin: const EdgeInsets.only(left: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                      color: Colors.redAccent,
                      borderRadius: BorderRadius.circular(10)),
                  child: Text("$totalUnread 未读",
                      style:
                          const TextStyle(fontSize: 11, color: Colors.white))),
          ]),
          backgroundColor: const Color(0xFF515BD4),
          foregroundColor: Colors.white,
          actions: [
            if (totalUnread > 0)
              TextButton(
                  onPressed: _readAll,
                  child: const Text("清未读",
                      style: TextStyle(color: Colors.white, fontSize: 13))),
            IconButton(
                tooltip: "刷新",
                icon: const Icon(Icons.refresh),
                onPressed: _load)
          ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Text(_err, style: const TextStyle(color: Colors.red)))
              : _msgs.isEmpty
                  ? const Center(
                      child: Text("暂无消息", style: TextStyle(color: Colors.grey)))
                  : ListView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      children: [
                          // ㉖v50 未处理车辆告警永远置顶：再多的普通消息也不许淹没它
                          if (_of(_kHubGroups[4]).any(_carUnresolved))
                            _hubCarAlert(
                                _of(_kHubGroups[4])
                                    .where(_carUnresolved)
                                    .toList(),
                                _openCarAlarm),
                          for (final g in _kHubGroups)
                            if (_of(g).isNotEmpty)
                              Builder(builder: (_) {
                                final ms = _of(g);
                                final key = g["key"] as String;
                                final color = g["color"] as Color;
                                final un =
                                    ms.where((m) => m["read"] != true).length;
                                final latest = ms.first;
                                return Card(
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  child: ListTile(
                                    onTap: () => _openGroup(g),
                                    leading: Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          CircleAvatar(
                                              backgroundColor:
                                                  color.withOpacity(0.12),
                                              child: Icon(g["icon"] as IconData,
                                                  size: 21, color: color)),
                                          if (un > 0)
                                            Positioned(
                                                right: -4,
                                                top: -4,
                                                child: Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 5,
                                                        vertical: 1),
                                                    decoration: BoxDecoration(
                                                        color: Colors.red,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(9)),
                                                    child: Text("$un",
                                                        style: const TextStyle(
                                                            fontSize: 10,
                                                            color: Colors.white,
                                                            fontWeight:
                                                                FontWeight
                                                                    .bold)))),
                                        ]),
                                    title: Row(children: [
                                      Text(g["name"] as String,
                                          style: TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: un > 0
                                                  ? FontWeight.bold
                                                  : FontWeight.w500,
                                              color: un > 0
                                                  ? Colors.black87
                                                  : Colors.black54)),
                                      const SizedBox(width: 6),
                                      Text("(${ms.length})",
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey)),
                                    ]),
                                    subtitle: Text(
                                        latest["text"]?.toString() ?? "",
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: un > 0
                                                ? Colors.blueGrey.shade700
                                                : Colors.blueGrey)),
                                    trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                              _rel(latest["time"]?.toString() ??
                                                  ""),
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.grey)),
                                          const Icon(Icons.chevron_right,
                                              size: 18, color: Colors.grey),
                                        ]),
                                  ),
                                );
                              }),
                          const SizedBox(height: 6),
                          const Center(
                              child: Text(
                                  "急停/红牌等未处理车辆告警自动置顶；进入分类看过或点右上「清未读」，红点即消失",
                                  style: TextStyle(
                                      fontSize: 11, color: Colors.grey))),
                        ]),
    );
  }

  void _openCarAlarm() {
    Navigator.of(context).pop();
    (widget.onOpenAgv ?? widget.onOpenReq)(); // 与系统通知点击同路由：car_alarm→agv
  }
}

class _HubThreadPage extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color color;
  final List<Map> msgs;
  final VoidCallback onJumpReq;
  final void Function(String tab) onJumpTab; // ㉖v199e 按类型直达主页对应页签（检验/库存/AGV）
  const _HubThreadPage(
      {required this.title,
      required this.icon,
      required this.color,
      required this.msgs,
      required this.onJumpReq,
      required this.onJumpTab});

  /// ㉖v199e 消息→去处精准映射（用户点名"分析消息能否精准进入所说页面"）：
  /// 领料全家桶（含 req_rush 急料）带 reqId→领料单详情；inspect→检验页签；
  /// ghost_out 未上账/幽灵出库→库存页（登记/核对现场）；loc_conflict→库存页；
  /// stock_out/shortage→库存页（断料就在库存语境）；watch_in→观察清单；
  /// transfer_done/car_alarm→AGV页签；wmas_auth/sys_err→诊断页。
  /// 返回 null=不可跳（toast 提示替代"点了没反应"）。
  void _tapMsg(BuildContext context, Map m) {
    final type = m["type"]?.toString() ?? "";
    final rid = (m["reqId"]?.toString() ?? "");
    final text = m["text"]?.toString() ?? "";
    void jump(void Function() go) {
      Navigator.of(context).pop();
      go();
    }

    if (type.startsWith("req") && rid.isNotEmpty) {
      // ㉖v199e 先写跳号再切页签：领料页 kReqJump 监听器（L105）收到即自动打开该单详情，
      // 只切页签不带号=用户还得自己找单（系统通知路由 L1733 同款口径）
      kReqJump.value = "$rid@${DateTime.now().millisecondsSinceEpoch}";
      jump(onJumpReq); // StatelessWidget 字段直取，无 widget 前缀
      return;
    }
    switch (type) {
      case "inspect":
        jump(() => onJumpTab("insp"));
        break;
      case "ghost_out":
      case "loc_conflict":
      case "stock_out":
      case "shortage":
      case "shortage_done":
        jump(() => onJumpTab("inv"));
        break;
      case "watch_in":
        // ㉖v199e 独立页类不弹层：直接压到线程页之上（context 存活），返回回线程页→消息中心，
        // 栈行为自然；旧写法先 pop 再用已卸载 context push=未定义行为（黑屏同族隐患）
        Navigator.push(
            context, MaterialPageRoute(builder: (_) => const WatchListPage()));
        break;
      case "transfer_done":
      case "car_alarm":
        jump(() => onJumpTab("agv"));
        break;
      case "wmas_auth":
      case "sys_err":
        Navigator.push(
            context, MaterialPageRoute(builder: (_) => const DiagPage()));
        break;
      default:
        if (text.isEmpty) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("该消息暂无可跳转页面，请见正文说明"),
            duration: Duration(seconds: 2)));
    }
  }

  // ㉖v232 该消息是否有可去的功能页（决定详情页要不要给"前往处理"按钮）——判据与 _tapMsg 一一对应
  bool _canRoute(String type, String rid) {
    if (type.startsWith("req") && rid.isNotEmpty) return true;
    const ok = {
      "inspect",
      "ghost_out",
      "loc_conflict",
      "stock_out",
      "shortage",
      "shortage_done",
      "watch_in",
      "transfer_done",
      "car_alarm",
      "wmas_auth",
      "sys_err"
    };
    return ok.contains(type);
  }

  // ㉖v232 消息详情（用户点名两端都要：①点消息进详情 ②据内容跳功能）。用 push 独立页而非
  //   bottom sheet：_tapMsg 靠"弹当前栈顶"关线程页，sheet 会占住栈顶使那一次 pop 关错层（黑屏/关不掉同族隐患）。
  //   详情"前往处理"→先 pop 详情(线程页重新成栈顶)，再 _tapMsg(线程页context) 复用已验证路由表跳功能。
  Future<void> _openDetail(BuildContext ctx, Map m) async {
    final id = m["id"]?.toString() ?? "";
    if (id.isNotEmpty) {
      unawaited(AuthApi.notificationsReadOne(id)); // 点开即单条已读（服务端只动本人·幂等）
    }
    final type = m["type"]?.toString() ?? "";
    final rid = m["reqId"]?.toString() ?? "";
    final text = m["text"]?.toString() ?? "";
    final d = DateTime.tryParse(m["time"]?.toString() ?? "");
    final abs = d == null
        ? ""
        : "${d.month}月${d.day}日 ${d.hour.toString().padLeft(2, "0")}:${d.minute.toString().padLeft(2, "0")}";
    final canGo = _canRoute(type, rid);
    await Navigator.push(
        ctx,
        MaterialPageRoute(
            builder: (dc) => Scaffold(
                backgroundColor: const Color(0xFFF7F7FA),
                appBar: AppBar(
                    title: const Text("消息详情", style: TextStyle(fontSize: 16)),
                    backgroundColor: const Color(0xFF515BD4),
                    foregroundColor: Colors.white),
                body: SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(13),
                              decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10)),
                              child: SelectableText(
                                  text.isEmpty ? "（无正文）" : text,
                                  style: const TextStyle(
                                      fontSize: 15, height: 1.6))),
                          const SizedBox(height: 10),
                          if (abs.isNotEmpty)
                            Text("时间：$abs",
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.grey)),
                          if (rid.isNotEmpty)
                            Text("关联单据：$rid",
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.grey)),
                          if (canGo) ...[
                            const SizedBox(height: 18),
                            ElevatedButton.icon(
                                icon: const Icon(Icons.arrow_forward, size: 16),
                                label: const Text("前往处理"),
                                style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF515BD4),
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size.fromHeight(44)),
                                onPressed: () {
                                  Navigator.of(dc).pop(); // 关详情，线程页回栈顶
                                  _tapMsg(ctx, m); // 复用路由表跳功能
                                }),
                          ] else ...[
                            const SizedBox(height: 18),
                            const Text("该消息无关联功能页，请见正文说明",
                                style: TextStyle(
                                    fontSize: 12, color: Colors.blueGrey)),
                          ],
                        ])))));
  }

  String _rel(String t) {
    final d = DateTime.tryParse(t);
    if (d == null) return "";
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return "刚刚";
    if (diff.inMinutes < 60) return "${diff.inMinutes}分钟前";
    if (diff.inHours < 24) return "${diff.inHours}小时前";
    if (diff.inDays < 2) return "昨天";
    if (diff.inDays < 8) return "${diff.inDays}天前";
    return "${d.month}月${d.day}日 ${d.hour.toString().padLeft(2, "0")}:${d.minute.toString().padLeft(2, "0")}";
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7FA),
      appBar: AppBar(
          title: Text("$title（${msgs.length}）",
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          backgroundColor: const Color(0xFF515BD4),
          foregroundColor: Colors.white),
      body: msgs.isEmpty
          ? const Center(
              child: Text("该分类暂无消息", style: TextStyle(color: Colors.grey)))
          : ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                  for (final m in msgs)
                    Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        child: ListTile(
                          leading: CircleAvatar(
                              radius: 16,
                              backgroundColor: color.withOpacity(0.12),
                              child: Icon(icon, size: 17, color: color)),
                          title: Text(m["text"]?.toString() ?? "",
                              style:
                                  const TextStyle(fontSize: 13, height: 1.35)),
                          subtitle: Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(_rel(m["time"]?.toString() ?? ""),
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.grey))),
                          trailing: const Icon(Icons.chevron_right,
                              size: 20, color: Color(0xFF515BD4)),
                          onTap: () => _openDetail(
                              context, m), // ㉖v232 先进详情(全文+关联单据)，页内"前往处理"再跳功能
                        )),
                ]),
    );
  }
}

class MesSettingPage extends StatefulWidget {
  const MesSettingPage({super.key});

  @override
  State<MesSettingPage> createState() => _MesSettingPageState();
}

class _MesSettingPageState extends State<MesSettingPage> {
  final TextEditingController hostCtrl = TextEditingController();
  final TextEditingController portCtrl = TextEditingController();
  final TextEditingController timeoutCtrl = TextEditingController();
  final TextEditingController accountCtrl = TextEditingController();
  final TextEditingController pwdCtrl = TextEditingController();
  //新增
  final TextEditingController moduleIdCtrl = TextEditingController();
  final TextEditingController orgIdCtrl = TextEditingController();
  bool _pwdVisible = false;
  String? _token;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final cfg = await MesConfig.getConfig();
    setState(() {
      hostCtrl.text = cfg["host"];
      portCtrl.text = cfg["port"];
      timeoutCtrl.text = cfg["timeout"].toString();
      accountCtrl.text = cfg["account"];
      pwdCtrl.text = cfg["pwd"];
      //新增
      moduleIdCtrl.text = cfg["moduleId"];
      orgIdCtrl.text = cfg["orgId"];
    });
  }
  // getValidateKey2 / RSA加密 / 三阶段登录 已提取为顶层共用函数（手动登录与静默重登共用）

  // ========== MES登录方法（复用顶层 mesPerformLogin，失败弹窗含诊断详情） ==========
  Future<bool> _testMesLogin() async {
    final int timeoutSec = int.tryParse(timeoutCtrl.text) ?? 10;
    // 先保存表单配置
    await MesConfig.saveConfig(
      host: hostCtrl.text,
      port: portCtrl.text,
      account: accountCtrl.text,
      pwd: pwdCtrl.text,
      token: "",
      timeout: timeoutSec,
      moduleId: moduleIdCtrl.text.trim(),
      orgId: orgIdCtrl.text.trim(),
    );
    try {
      final r = await mesPerformLogin(
        ip: hostCtrl.text.trim(),
        port: portCtrl.text.trim(),
        account: accountCtrl.text.trim(),
        pwd: pwdCtrl.text.trim(),
        timeoutSec: timeoutSec,
      );
      _token = r["token"];
      debugPrint("【阶段3成功】获取token：${r["token"]}");
      await MesConfig.saveLoginInfo(
        token: r["token"]!,
        orgId: r["orgId"]!,
        userId: r["userId"]!,
        userName: r["userName"]!,
        displayName: r["displayName"]!,
        moduleId: r["moduleId"]!,
      );
      await MesConfig.saveConfig(
        host: hostCtrl.text,
        port: portCtrl.text,
        account: accountCtrl.text,
        pwd: pwdCtrl.text,
        token: r["token"]!,
        timeout: timeoutSec,
        moduleId: moduleIdCtrl.text.trim(),
        orgId: orgIdCtrl.text.trim(),
      );
      return true;
    } catch (e) {
      String errMsg = e.toString();
      debugPrint("MES登录异常:$errMsg");
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text("❌ 登录失败"),
            content: SingleChildScrollView(
              child:
                  SelectableText(errMsg, style: const TextStyle(fontSize: 12)),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text("关闭")),
            ],
          ),
        );
      }
      return false;
    }
  }

  @override
  void dispose() {
    hostCtrl.dispose();
    portCtrl.dispose();
    timeoutCtrl.dispose();
    accountCtrl.dispose();
    pwdCtrl.dispose();
    //新增释放
    moduleIdCtrl.dispose();
    orgIdCtrl.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("MES服务器设置"),
        backgroundColor: const Color(0xFF515BD4),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("通信协议：HTTP", style: TextStyle(fontSize: 16)),
            const SizedBox(height: 8),
            TextField(
              controller: hostCtrl,
              decoration: const InputDecoration(
                labelText: "MES服务地址",
                hintText: "例：172.25.1.141",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: portCtrl,
              decoration: const InputDecoration(
                labelText: "端口号",
                hintText: "例：6689",
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: timeoutCtrl,
              decoration: const InputDecoration(
                labelText: "请求超时(秒)",
                hintText: "默认10",
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 16),
            const Divider(),
            const Text(
              "MES账号登录",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: accountCtrl,
              decoration: const InputDecoration(
                labelText: "账号",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: pwdCtrl,
              obscureText: !_pwdVisible,
              decoration: InputDecoration(
                labelText: "密码",
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                      _pwdVisible ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _pwdVisible = !_pwdVisible),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: moduleIdCtrl,
              decoration: const InputDecoration(
                labelText: "ModuleId",
                hintText: "MES接口ModuleId",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: orgIdCtrl,
              decoration: const InputDecoration(
                labelText: "OrgId",
                hintText: "MES接口OrgId",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.grey.shade600,
                    ),
                    onPressed: () async {
                      // 测试连通性
                      try {
                        final int timeoutSec =
                            int.tryParse(timeoutCtrl.text) ?? 10;
                        final uri = Uri.parse(
                            "http://${hostCtrl.text}:${portCtrl.text}");
                        final client = HttpClient();
                        final req = await client
                            .getUrl(uri)
                            .timeout(Duration(seconds: timeoutSec));
                        final resp = await req.close();
                        if (resp.statusCode >= 200 && resp.statusCode < 300) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("✅ 服务器连通成功")),
                            );
                          }
                        } else {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("⚠️ 服务器可达，但返回异常")),
                            );
                          }
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text("❌ 连接失败：$e")),
                          );
                        }
                      }
                    },
                    child: const Text("测试连通"),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF515BD4),
                    ),
                    onPressed: () async {
                      bool loginOk = await _testMesLogin();
                      if (!mounted) return;
                      if (loginOk) {
                        unawaited(mesCredAutoPush(
                            force: true)); // ㉖v266 登录成功顺带上报，三方对账即刻可用
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text("✅ MES登录成功，Token已保存")),
                        );
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text("❌ MES登录失败，请检查账号/地址")),
                        );
                      }
                    },
                    child: const Text("登录MES"),
                  ),
                )
              ],
            ),
            const SizedBox(height: 10),
            // ㉖v266 上报 MES 凭证到服务器：网页控制台「货位账本 → ⚖️三方对账」据此查 MES/SAP 现有量。
            // 只上报连接令牌（不含账号密码）；限仓管/管理员；平时登录/重登会自动上报，此按钮为兜底。
            if (Auth.user?.role == 'warehouse' || Auth.user?.role == 'admin')
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                  label: const Text("上报凭证到服务器（网页三方对账用）"),
                  onPressed: () async {
                    final ok = await mesCredAutoPush(force: true);
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(ok
                            ? "✅ 已上报，网页「货位账本 → ⚖️三方对账」可查 MES/SAP 库存"
                            : "❌ 上报失败：请先登录 MES 拿到 Token，或确认本账号为仓管/管理员")));
                  },
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blueAccent,
                ),
                onPressed: () async {
                  final int timeoutSec = int.tryParse(timeoutCtrl.text) ?? 10;
                  await MesConfig.saveConfig(
                    host: hostCtrl.text,
                    port: portCtrl.text,
                    account: accountCtrl.text,
                    pwd: pwdCtrl.text,
                    token: "",
                    timeout: timeoutSec,
                    moduleId: moduleIdCtrl.text.trim(),
                    orgId: orgIdCtrl.text.trim(),
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("✅ 配置保存成功")),
                    );
                  }
                },
                child: const Text("仅保存配置（不登录）"),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red.shade100,
                  foregroundColor: Colors.red,
                ),
                onPressed: () async {
                  final bool? ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text("退出登录"),
                      content: const Text("确认退出当前 MES 登录吗？退出后需重新登录才能查询标签信息。"),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text("取消")),
                        TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text("确认退出")),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  await MesConfig.clearToken();
                  _token = null;
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("✅ 已退出登录，Token已清除")),
                    );
                  }
                },
                child: const Text("退出登录"),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===================== ㉖ 系统连接状态卡：服务器 / MES / RCS(AGV调度) / WMAS(任务下发) =====================
class SysStatusCard extends StatefulWidget {
  const SysStatusCard({super.key});
  @override
  State<SysStatusCard> createState() => _SysStatusCardState();
}

class _SysStatusCardState extends State<SysStatusCard> {
  bool _busy = false;
  String _srv = "", _mes = "", _rcs = "", _wm = "";
  Color _c(String st) => st.startsWith("✅")
      ? Colors.green
      : (st.startsWith("⚠")
          ? Colors.orange
          : (st.startsWith("❌") ? Colors.red : Colors.grey));

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    setState(() => _busy = true);
    // 服务器 + RCS/WMAS（一次 sysstatus 拿全）
    String srv = "检测中…", rcs = "检测中…", wm = "检测中…";
    try {
      final me = await AuthApi.me();
      srv = me["ok"] == true ? "✅ 已连接（鉴权正常）" : "❌ ${me["msg"] ?? "不可达"}";
    } catch (e) {
      srv = "❌ 不可达";
    }
    try {
      final r = await AuthApi.sysStatus();
      if (r["ok"] == true) {
        final rc = Map.from(r["rcs"] ?? {});
        final wmj = Map.from(r["wmas"] ?? {});
        rcs = rc["cfg"] != true
            ? "⚠ 未配置（任意PDA「AGV调度系统」填账号即同步）"
            : (rc["ok"] == true ? "✅ 在线（轮询中）" : "❌ 已配置但轮询中断（地址不通/账号失效）");
        wm = wmj["cfg"] != true
            ? "⚠ 未配置（检验下架/归位/一键叫车不可用）"
            : (wmj["ok"] == true
                ? "✅ 账号在线，可下发任务"
                : "❌ 登录失败/凭据失效（去「WMAS(AGV)设置」重测）");
      } else {
        rcs = "⚠ 服务器未升级（无状态接口）";
        wm = rcs;
      }
    } catch (_) {
      rcs = "⚠ 查询失败";
      wm = rcs;
    }
    // MES：㉖v335 真实探测（旧版只查本机 token 存在=连不上也绿「已登录」，12-18 用户实锤）。
    // 有票→带票实测会话（GetLableList 空查 length=1，与业务查询同接口同头）；无票→探登录通道可达性。
    String mes = "检测中…";
    try {
      final sp = await SharedPreferences.getInstance();
      final host = sp.getString(MesConfig.keyHost) ?? "";
      final tok = sp.getString(MesConfig.keyToken) ?? "";
      final port = sp.getString(MesConfig.keyPort) ?? "6689";
      if (host.isEmpty) {
        mes = "⚠ 未配置服务地址（去「MES服务器设置」）";
      } else {
        final base = "http://$host:$port";
        if (tok.isEmpty) {
          try {
            final r = await http
                .get(Uri.parse(
                    "$base/platform/sign/getvalidatekey2?u=probe&isweb=Y"))
                .timeout(const Duration(seconds: 4));
            mes = r.statusCode == 200
                ? "⚠ 服务可达但未登录（去「MES服务器设置」登录）"
                : "❌ MES 服务响应异常 HTTP ${r.statusCode}（$host）";
          } catch (_) {
            mes = "❌ MES 不可达（$host，超时/网络不通）";
          }
        } else {
          var moduleId = (sp.getString(MesConfig.keyModuleId) ?? "").trim();
          if (moduleId.isEmpty) moduleId = "CE7F61BD526C424996CF6CE00211B86A";
          final orgId = (sp.getString(MesConfig.keyOrgId) ?? "").trim();
          try {
            final r = await http.get(
                Uri.parse("$base/api/station/label/GetLableList")
                    .replace(queryParameters: {"start": "0", "length": "1"}),
                headers: {
                  "Token": tok,
                  "ModuleId": moduleId,
                  "OrgId": orgId,
                  "EnterpriseId": "*",
                  "Culture": "zh-CN",
                  "X-TZ-Offset": "-480",
                  "Accept": "*/*",
                }).timeout(const Duration(seconds: 5));
            final j = r.statusCode == 200
                ? (jsonDecode(r.body) is Map ? jsonDecode(r.body) as Map : null)
                : null;
            if (r.statusCode == 401 ||
                r.statusCode == 403 ||
                (j != null &&
                    j["success"] == false &&
                    RegExp(r'登录|token|会话|超时|非法客户端')
                        .hasMatch('${j["message"]}'))) {
              mes = "❌ 会话失效（被挤下线/超时，去「MES服务器设置」重登）";
            } else if (r.statusCode == 200 && j != null && j["success"] == true) {
              mes = "✅ 已连接（会话实测正常，$host）";
            } else {
              mes = "❌ MES 响应异常 HTTP ${r.statusCode}（$host）";
            }
          } catch (_) {
            mes = "❌ MES 不可达（$host，超时/网络不通）";
          }
        }
      }
    } catch (_) {
      mes = "⚠ 读取失败";
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _srv = srv;
      _mes = mes;
      _rcs = rcs;
      _wm = wm;
    });
  }

  Widget _row(String icon, String name, String st) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          SizedBox(
              width: 26,
              child: Text(icon, style: const TextStyle(fontSize: 14))),
          SizedBox(
              width: 62,
              child: Text(name,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600))),
          Expanded(
              child: Text(st.isEmpty ? "…" : st,
                  style: TextStyle(fontSize: 12, color: _c(st)))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(
                child: Text("系统连接状态",
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
            _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : IconButton(
                    icon: const Icon(Icons.refresh, size: 20),
                    tooltip: "重新检测",
                    onPressed: _probe),
          ]),
          _row("🖥", "服务器", _srv),
          _row("🏭", "MES", _mes),
          _row("🤖", "RCS", _rcs),
          _row("🚚", "WMAS", _wm),
          const SizedBox(height: 2),
          const Text(
              "RCS=AGV状态监控（地图/站台/告警）；WMAS=任务下发（检验/叫车/移库）。RCS/WMAS 凭据在任意 PDA 配置一次即全端共享。",
              style: TextStyle(fontSize: 10.5, color: Colors.blueGrey)),
        ]),
      ),
    );
  }
}
