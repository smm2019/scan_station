part of 'main.dart';

// ㉖v327 播放操作串行队列：同一播放器的 stop/setReleaseMode/play 原生侧不许重入——
// 两路播报交错（扫码连发/通知叠扫码）时后一条命令打在非法态上报 MEDIA_ERROR(-38)，
// 且错误从插件内部事件流抛出、调用点 catch 接不住（12-15 PDA-17977 实锤）。串行化从根上消竞态。
Future<void> _audioChain = Future<void>.value();
Future<T> _audioSerial<T>(Future<T> Function() fn) {
  final run = _audioChain.then((_) => fn());
  _audioChain = run.then<void>((_) {}, onError: (Object _) {}); // 链只排队不传错：前单失败不堵后单
  return run;
}
// ㉖v327 可恢复音频异常统一留痕：不再逃逸成「未捕获」，现场可查、App 不崩
void _audioErr(Object e) {
  try {
    LocalLog.err('音频', e, StackTrace.current);
  } catch (_) {}
}

// ㊵v350 同类原生错误30秒节流留痕：一次原生失败会沿多条异步链重复上报同一错误
// （12-23 PDA-75948 同秒4条 -38 实锤：事件流/命令回调各报一遍）。首条必记，
// 30秒内同类只累计数，窗口过后连计数补记一条——现场可见频次，异常明细不再刷屏。
int _audioErrAt = 0;
int _audioErrSup = 0;
void _audioErrThrottled(Object e) {
  final now = DateTime.now().millisecondsSinceEpoch;
  if (now - _audioErrAt > 30000) {
    if (_audioErrSup > 0) {
      try {
        LocalLog.op('音频', '30秒内同类原生错误另有$_audioErrSup条（已合并留痕）');
      } catch (_) {}
      _audioErrSup = 0;
    }
    _audioErrAt = now;
    _audioErr(e);
  } else {
    _audioErrSup++;
  }
}

// ㊵v350 丢弃坏播放器：先摘事件流接收者再销毁——dispose 打在原生错误态上自身也可能
// 再吐一条迟到错误，旧实例若仍挂着置坏接收者会把刚重建的新播放器误标坏，形成
// 「报错→重建→又标坏」循环（12-23 同秒4连报的另一半根因）。
void _vpDiscard(AudioPlayer old, StreamSubscription<void>? sub) {
  try {
    sub?.cancel(); // 真取消旧订阅（仅再挂监听摘不掉旧接收者），dispose 迟到错误无人再置坏
  } catch (_) {}
  unawaited(old.dispose().catchError((Object _) {}));
}

// ===================== ⑭ 系统通知 + 语音播报 =====================
// 通知：flutter_local_notifications 高优先级渠道（悬浮横幅/锁屏/息屏可见），
//       铃声用 res/raw/reminder.wav（可自行替换同名文件，无需改代码）。
// 语音四级兜底：系统TTS → 离线引擎(sherpa-onnx+局域网语音包) → 预置数字拼播(APK自带) → 提示音。
// 提醒开关按类别持久化在 SharedPreferences，关闭=不发系统通知（应用内横幅保留）。

final ValueNotifier<String> kNotifTap =
    ValueNotifier<String>(''); // 通知点击 → 携带 类型|单号，主页精准直达
final ValueNotifier<String> kReqJump =
    ValueNotifier<String>(''); // 领料单id → 领料页监听开详情
final ValueNotifier<String> kReqAgain =
    ValueNotifier<String>(''); // ㉖v76 一键续领：零件号|件数|时间戳 → 领料页监听开建单弹层预填

// ㉖v289 数据驾驶舱下钻（对齐网页概览点击跳转）：驾驶舱是 push 出来的独立路由，不在 TabBarView 内，
// 点击卡片 → 写 kDashNav(目标tab@时间戳) → 主页监听切 tab → pop 驾驶舱；领料类另写 kReqFilter 带状态筛选。
final ValueNotifier<String> kDashNav =
    ValueNotifier<String>(''); // 目标 tab 键（stock/req/agv/insp…）@时间戳 → 主页监听切页签
final ValueNotifier<String> kReqFilter =
    ValueNotifier<String>(''); // 领料页状态筛选码（pending/accepted/ready…）@时间戳 → 领料页监听设置 _fltSt

// ㉖v291 消息推送中心配置（服务端 me/login 下发 pushCfg：{on,url,key}）。
// on=1 且 url 非空 → 消息中心走推送中心 SSE 秒级收；否则回退既有 30 秒轮询（行为同旧版）。
Map<String, dynamic> kPushCfg = {};

// 推送配置变化（心跳发现 on/url 变了）→ MainPage 重连 SSE。值=变化时刻戳
final ValueNotifier<int> kPushCfgChanged = ValueNotifier<int>(0);

class NotifyService {
  static final FlutterLocalNotificationsPlugin _n =
      FlutterLocalNotificationsPlugin();
  static final FlutterTts _tts = FlutterTts();
  static AudioPlayer? _digPlayer; // 拼播复用单例
  static bool _digBroken = false; // ㊱v342 原生已进错误态标记：下次拼播先重建播放器自愈
  // ㉖v335 拼播改常驻：旧 ReleaseMode.release 播完即释放原生播放器，下次 stop 打在已释放态
  // 必报 -38（12-18 PDA-17977 现场实锤）。改 stop 模式：播完原生保持 prepared，stop/重播永远合法态。
  // ㊱v342 常驻只堵「播完释放」一类 -38；工业机 mediaserver 瞬时错误会把原生打进 Error 态
  // （prepared=false，12-21 20:01 审计日志同分钟 4 连报实锤），此后每条命令都非法、错误刷屏且条条无声。
  // 创建即挂接收者：留痕 + 置坏标记，下次拼播丢弃重建（Error 态唯一可靠恢复手段是 release 重建）。
  static AudioPlayer _newDigPlayer() {
    final p = AudioPlayer();
    // 插件内部事件流的迟到原生错误在调用点 catchError 接不住——创建即挂接收者，只留痕不逃逸
    p.onPlayerComplete.listen((_) {}, onError: (Object e) {
      _digBroken = true;
      _audioErrThrottled(e); // ㊵v350 节流留痕（同离线路径口径）
    });
    return p;
  }
  static bool _ttsReady = false;
  static bool _ttsTried = false;
  static int _nid = 0;

  static const String chId = 'req_remind';
  static const String chName = '领料提醒';

  static Future<void> init() async {
    try {
      await _n.initialize(
        const InitializationSettings(
            android: AndroidInitializationSettings('@mipmap/ic_launcher')),
        onDidReceiveNotificationResponse: (r) {
          final p = r.payload ?? '';
          if (p.isNotEmpty)
            kNotifTap.value = '$p@${DateTime.now().millisecondsSinceEpoch}';
        },
      );
      await (await _n.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>())
          ?.createNotificationChannel(
        const AndroidNotificationChannel(chId, chName,
            description: '待接单/催单/到站等领料提醒，悬浮横幅+锁屏+提示音',
            importance: Importance.max),
      );
    } catch (e) {
      debugPrint('[notify] 初始化失败：$e');
    }
    // ㊱v342 清历史拼播残留：旧版每条通知一个 sp_*.wav 只写不删（工业机缓存无限膨胀）；
    // 现固定 sp_last.wav 复用，启动把旧随机名一次清掉。离线 vp_*.wav 已有30秒延删不动。
    unawaited(() async {
      try {
        final dir = await getTemporaryDirectory();
        for (final e in Directory(dir.path).listSync()) {
          if (e is File) {
            final nm = e.path.split(Platform.pathSeparator).last;
            if (nm.startsWith('sp_') && nm.endsWith('.wav') && nm != 'sp_last.wav') {
              try {
                e.deleteSync();
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
    }());
  }

  static AndroidNotificationDetails _android(
          String id, String name, String desc,
          {required bool playSound}) =>
      AndroidNotificationDetails(
        id,
        name,
        channelDescription: desc,
        importance: Importance.max,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        visibility: NotificationVisibility.public, // 锁屏显示内容
        playSound: playSound,
        sound: playSound
            ? const RawResourceAndroidNotificationSound('reminder')
            : null,
        enableVibration: true,
        audioAttributesUsage: AudioAttributesUsage.alarm, // 走闹钟音量通道，车间更听得见
        styleInformation: const BigTextStyleInformation(''),
      );

  /// 申请 Android13+ 通知权限；返回是否已授权
  static Future<bool> ensurePermission() async {
    try {
      final p = await _n.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await p?.areNotificationsEnabled();
      if (granted == true) return true;
      final ok = await p?.requestNotificationsPermission();
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> notificationsEnabled() async {
    try {
      final p = await _n.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await p?.areNotificationsEnabled() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 发一条系统通知（按类别开关决定是否发声/是否发出）
  static Future<void> push(String kind, String title, String body,
      {String payload = ''}) async {
    if (!await RemindPrefs.banner(kind)) return; // ㉖v53 仅"弹横幅"档才发系统通知；静默档只进消息中心
    try {
      await _n.show(
          ++_nid % 100000,
          title,
          body,
          NotificationDetails(
              android: _android(chId, chName, '领料提醒', playSound: true)),
          payload: payload);
    } catch (e) {
      debugPrint('[notify] 发送失败：$e');
    }
  }

  /// 测试通知（设置页验证铃声与横幅效果）
  static Future<void> test() async {
    try {
      await _n.show(
          99001,
          '🔔 提醒音测试',
          '收到这条说明通知与铃声正常。车间里能听见就OK。',
          NotificationDetails(
              android: _android(chId, chName, '领料提醒', playSound: true)));
    } catch (e) {
      debugPrint('[notify] 测试失败：$e');
    }
  }

  // ---------- 语音播报（四级兜底） ----------
  /// 播报引擎状态文案：系统TTS / 离线引擎 / 数字拼播 / 无
  static Future<String> engineLabel() async {
    if (await ttsAvailable()) return "系统语音引擎";
    if (await VoicePack.disabled()) return "离线引擎已停用（崩溃保护）· 数字拼播";
    if (await VoicePack.ready()) {
      // ㊱v346 隔离回退态如实告知，别让用户以为还在用新包
      return await VoicePack.matchaQuarantined()
          ? "离线语音引擎（新包本机不稳定，已回退旧引擎）"
          : "离线语音引擎";
    }
    return "数字拼播（自带）";
  }

  /// 播报一段文本；四级兜底，全失败返回false由调用方回退提示音
  static Future<bool> speak(String text) async {
    // ㊱v340 matcha 词典键区分大小写：大写缩写（AGV/WMAS/零件号尾缀A）查不到词会导致
    // 整句合成失败甚至原生崩溃（实测 Segfault）。词典已含小写字母/缩写读音，此处统一小写。
    // 系统TTS/piper 对大小写不敏感，归一无副作用。
    text = text.toLowerCase();
    text = _lettersZh(text); // ㊶v356 字母转中文谐音（服务端voice已转，此处兜底旧服务端回退文本与本地文案）
    // ① 系统TTS
    if (await ttsAvailable()) {
      try {
        VoicePack.stop(); // v308防双播：清离线真人音残留
        // ㉖v312 同步 try 接不住异步错误：stop 的 Future 必须自带守卫。
        //   ㉖v335 拼播已改 ReleaseMode.stop 常驻（播完不释放），stop 不再打在已释放态；守卫保留兜底
        _digPlayer?.stop().catchError((Object _) {});
        await _tts.setSpeechRate(await Reminds.speechRate());
        await _tts.stop();
        await _tts.speak(text);
        return true;
      } catch (_) {}
    }
    // ② 离线引擎（sherpa-onnx，模型包从局域网服务器下载一次）
    // v308防双播：先清拼播残留——连点试听/语速滑杆时上一条数字音还在放，真人音一起头即两路同响
    _digPlayer?.stop().catchError((Object _) {}); // ㉖v312 同上行：异步错误须由 Future 自带守卫接收
    final off = await VoicePack.speak(text);
    if (off) return true;
    // ③ 预置数字拼播（APK自带wav，数字/件/十百千逐字连播）
    return await _speakDigits(text);
  }

  /// ㉖v333 通知语音精简：去表情/括注/长数字串（单号零件号念出来又长又无用），
  /// 取首行压空白截40字——车间听「什么事」即可，详情看消息中心。
  static String briefVoice(String text) {
    var s = text
        .replaceAll(RegExp(r'[^\u4e00-\u9fa5A-Za-z0-9，。：、%/\- ]'), '')
        .replaceAll(RegExp(r'（[^）]*）|\([^)]*\)'), '')
        .replaceAll(RegExp(r'\d{6,}'), '')
        .split('\n')
        .first
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s.length > 40) s = '${s.substring(0, 40)}…';
    return s;
  }

  // ---------- v309 零件号读法：逐位读 + 尾缀读「杠X」 ----------
  static const _zhDigit = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];

  /// ㊶v356 英文字母→中文谐音（matcha 词典 v 读"微"、AGV 读"诶记微"，12-24 用户实锤）。
  /// 转汉字后三级引擎（真人音/系统TTS/数字拼播兜底）都不再依赖词典字母条目，无需重下语音包。
  static const _letterZh = {
    'A': '诶', 'B': '必', 'C': '西', 'D': '迪', 'E': '意', 'F': '艾弗', 'G': '记',
    'H': '艾尺', 'I': '爱', 'J': '杰', 'K': '克一', 'L': '艾路', 'M': '艾姆', 'N': '恩',
    'O': '欧', 'P': '批', 'Q': '丘', 'R': '阿', 'S': '艾丝', 'T': '提', 'U': '优',
    'V': '维', 'W': '达布溜', 'X': '艾克丝', 'Y': '歪', 'Z': '贼',
  };
  static String _lettersZh(String s) => s.replaceAllMapped(
      RegExp(r'[A-Za-z]+'),
      (m) => m[0]!
          .toUpperCase()
          .split('')
          .map((ch) => _letterZh[ch] ?? ch)
          .join(''));

  /// 零件号+件数播报：后四位逐位读(3824→三八二四，防被真人音色读成"三千八百二十四")，
  /// 带字母尾缀读「杠X」(6608482086-A→二零八六杠A)，件数按中文整读(90→九十件)。
  /// 构造为汉字串后走 speak()，真人音色/系统TTS/数字拼播三级都逐字念不再归一化。
  static Future<bool> speakPartQty(String partNo, String qtyStr) async {
    final m = RegExp(r'(\d+)[-\s]*([A-Za-z]+)?$').firstMatch(partNo);
    final numBody = m?.group(1) ?? partNo.replaceAll(RegExp(r'\D'), '');
    final suffix = m?.group(2)?.toUpperCase() ?? '';
    final tail4 = numBody.length > 4 ? numBody.substring(numBody.length - 4) : numBody;
    final partZh = tail4.split('').map((c) => _zhDigit[int.tryParse(c) ?? 0]).join('');
    final suffixZh = suffix.isNotEmpty ? '杠${_lettersZh(suffix)}' : ''; // ㊶v356 尾缀A读"杠诶"不读"杠微"类错音
    final qtyZh = _zhQtyStr(qtyStr);
    return speak('$partZh$suffixZh，$qtyZh件');
  }

  /// 件数中文整读："25"→二十五、"90"→九十、"660"→六百六十、"25.5"→二十五点五
  static String _zhQtyStr(String s) {
    final dot = s.indexOf('.');
    final intPart = dot < 0 ? s : s.substring(0, dot);
    var out = _zhNum(int.tryParse(intPart.isEmpty ? '0' : intPart) ?? 0);
    if (dot >= 0) {
      final frac = s.substring(dot + 1);
      if (frac.isNotEmpty) {
        out += '点${frac.split('').map((c) => _zhDigit[int.tryParse(c) ?? 0]).join('')}';
      }
    }
    return out;
  }

  /// 0~9999 整数转中文（件数量级）；越界退化为逐位读，绝不读错量级
  static String _zhNum(int n) {
    if (n < 0) return '负${_zhNum(-n)}';
    if (n > 9999) {
      return n.toString().split('').map((c) => _zhDigit[int.tryParse(c) ?? 0]).join('');
    }
    if (n == 0) return '零';
    const unit = ['', '十', '百', '千'];
    final ds = n.toString();
    final len = ds.length;
    var s = '';
    for (var i = 0; i < len; i++) {
      final dv = int.parse(ds[i]);
      final pos = len - 1 - i;
      if (dv == 0) {
        final restHasNum = ds.substring(i + 1).contains(RegExp(r'[1-9]'));
        if (s.isNotEmpty && !s.endsWith('零') && restHasNum) s += '零';
      } else {
        s += _zhDigit[dv] + unit[pos];
      }
    }
    if (s.startsWith('一十')) s = s.substring(1); // 10→十、15→十五（符合中文习惯，与真人音色整读一致）
    return s;
  }

  static Future<bool> ttsAvailable() async {
    if (_ttsTried) return _ttsReady;
    _ttsTried = true;
    try {
      // ㊱v340 收紧：只查「有语言列表」会把无中文的工业机系统TTS误判可用——
      // setLanguage 静默失败后 speak 返回成功却不出声/出怪声，且抢占离线引擎优先级。
      // 必须 isLanguageAvailable 显式确认中文，且 setLanguage 返回值==1 才算真可用。
      final langs = await _tts.getLanguages;
      var ok = langs != null && langs.isNotEmpty;
      if (ok) {
        var zhOk = false;
        try {
          zhOk = (await _tts.isLanguageAvailable('zh-CN')) == true;
          if (!zhOk) zhOk = (await _tts.isLanguageAvailable('zh')) == true;
        } catch (_) {
          zhOk = false;
        }
        if (zhOk) {
          final r = await _tts.setLanguage('zh-CN');
          ok = r == 1;
        } else {
          ok = false;
        }
      }
      _ttsReady = ok;
      if (_ttsReady) {
        await _tts.setSpeechRate(await Reminds.speechRate());
        await _tts.setVolume(1.0);
        await _tts.setPitch(1.0);
      }
    } catch (_) {
      _ttsReady = false;
    }
    return _ttsReady;
  }

  /// 数字拼播：全部字符可映射为自带样本才播；含无法念的字返回false（交给上层）
  static final Map<String, String> _digMap = {
    '0': 'assets/voice/d0.wav',
    '1': 'assets/voice/d1.wav',
    '2': 'assets/voice/d2.wav',
    '3': 'assets/voice/d3.wav',
    '4': 'assets/voice/d4.wav',
    '5': 'assets/voice/d5.wav',
    '6': 'assets/voice/d6.wav',
    '7': 'assets/voice/d7.wav',
    '8': 'assets/voice/d8.wav',
    '9': 'assets/voice/d9.wav',
    '零': 'assets/voice/d0.wav',
    '一': 'assets/voice/d1.wav',
    '二': 'assets/voice/d2.wav',
    '三': 'assets/voice/d3.wav',
    '四': 'assets/voice/d4.wav',
    '五': 'assets/voice/d5.wav',
    '六': 'assets/voice/d6.wav',
    '七': 'assets/voice/d7.wav',
    '八': 'assets/voice/d8.wav',
    '九': 'assets/voice/d9.wav',
    '十': 'assets/voice/d10.wav',
    '百': 'assets/voice/d100.wav',
    '千': 'assets/voice/d1000.wav',
    '件': 'assets/voice/jian.wav',
    '点': 'assets/voice/dot.wav',
  };

  static Future<bool> _speakDigits(String text) async {
    final clips = <String>[];
    var skipped = '';
    for (final cu in text.runes) {
      final ch = String.fromCharCode(cu);
      if (ch == '，' || ch == ',' || ch == '、' || ch == ' ' || ch == '.') {
        if (clips.isNotEmpty && clips.last != '#') clips.add('#');
        continue; // 小数点按停顿处理（25.5→二五·五）
      }
      final f = _digMap[ch];
      if (f == null) {
        skipped += ch; // 字母等不可念字符：跳过不整体放弃
        continue;
      }
      clips.add(f);
    }
    if (skipped.isNotEmpty) LocalLog.op('拼播跳字', '$text 跳过「$skipped」');
    if (clips.isEmpty) return false;
    try {
      // 一次性拼接成整段WAV播放：无逐段循环、无完成事件竞态（旧逐段法在短样本上卡死致只播一字/按钮无响应）
      const rate = 22050;
      final pcm = BytesBuilder();
      for (final c in clips) {
        if (c == '#') {
          pcm.add(List.filled((rate * 0.16) ~/ 1 * 2, 0)); // 停顿160ms静音
          continue;
        }
        final byteData = await rootBundle.load(c);
        final w = byteData.buffer
            .asByteData(byteData.offsetInBytes, byteData.lengthInBytes);
        // 定位data块（跳过RIFF头与各fmt块）
        int off = 12;
        int len = 0;
        while (off + 8 <= w.lengthInBytes) {
          final id = String.fromCharCodes([
            w.getUint8(off),
            w.getUint8(off + 1),
            w.getUint8(off + 2),
            w.getUint8(off + 3)
          ]);
          final sz = w.getUint32(off + 4, Endian.little);
          if (id == 'data') {
            off += 8;
            len = sz > w.lengthInBytes - off ? w.lengthInBytes - off : sz;
            break;
          }
          off += 8 + sz + (sz & 1);
        }
        if (len == 0) return false;
        pcm.add(w.buffer.asUint8List(w.offsetInBytes + off, len));
      }
      final speed = (0.5 + (await RemindPrefs.rateVal()) * 1.1)
          .clamp(0.6, 2.0); // 语速滑杆→PCM重采样变速（不依赖播放器setRate，5.x兼容）
      final body = _resamplePcm16(pcm.toBytes(), speed);
      final head = ByteData(44);
      void hs(int o, String t) {
        for (var i = 0; i < t.length; i++)
          head.setUint8(o + i, t.codeUnitAt(i));
      }

      hs(0, 'RIFF');
      head.setUint32(4, 36 + body.length, Endian.little);
      hs(8, 'WAVE');
      hs(12, 'fmt ');
      head.setUint32(16, 16, Endian.little);
      head.setUint16(20, 1, Endian.little);
      head.setUint16(22, 1, Endian.little);
      head.setUint32(24, rate, Endian.little);
      head.setUint32(28, rate * 2, Endian.little);
      head.setUint16(32, 2, Endian.little);
      head.setUint16(34, 16, Endian.little);
      hs(36, 'data');
      head.setUint32(40, body.length, Endian.little);
      final dir = await getTemporaryDirectory();
      // ㊱v342 固定文件名复用：每条一个 sp_*.wav 只写不删，工业机缓存目录无限膨胀；
      // 覆写在串行队列内与播完不交错（同离线路径口径），旧随机名残留启动时清一次。
      final wav = '${dir.path}/sp_last.wav';
      final p = _digPlayer ??= _newDigPlayer();
      // ㉖v312 同离线路径：stop 报 -38（已释放播放器）不得中断本次拼播（旧写法掉外层 catch 致整段静默）
      // ㉖v327 三步入串行队列+异步守卫：setReleaseMode 裸奔与重入竞态是 -38 逃逸源
      // ㊱v342 队列内先自愈：原生错误态（-38 后 prepared=false）一切命令皆非法，
      // 唯一可靠恢复=丢弃重建；重建后才写文件+播，坏实例不再接收任何命令（消同分钟错误刷屏）。
      await _audioSerial(() async {
        if (_digBroken) {
          _digPlayer = null;
          _digBroken = false;
          unawaited(p.dispose().catchError((Object _) {})); // 旧实例异步销毁，失败不堵队列
        }
        final pl = _digPlayer ??= _newDigPlayer();
        File(wav).writeAsBytesSync([...head.buffer.asUint8List(), ...body]);
        await pl.stop().catchError((Object _) {});
        await pl.setReleaseMode(ReleaseMode.stop).catchError((Object e) { // ㉖v335 常驻不释放（旧 release 是 -38 根因）
          _audioErrThrottled(e); // ㊵v350 节流留痕
        });
        unawaited(pl.play(DeviceFileSource(wav)).catchError((Object e) {
          _digBroken = true; // ㊱v342 命令路径的 -38 同样置坏，下次拼播重建
          _audioErrThrottled(e); // ㊵v350 即发即播：迟到原生错误也有接收者；节流留痕
        }));
      });
      return true; // 即发即播：不await完成事件，UI按钮不再被卡
    } catch (e) {
      debugPrint('[拼播失败] $e');
      return false;
    }
  }

  /// 16bit PCM 线性插值重采样：speed>1 加速（样本变少），speed<1 减速
  static Uint8List _resamplePcm16(Uint8List src, double speed) {
    final n = src.length ~/ 2;
    if (n < 2 || (speed - 1.0).abs() < 0.01) return src;
    final outN = (n / speed).floor();
    final outBuf = Uint8List(outN * 2);
    final bd = ByteData.sublistView(outBuf);
    final sd = ByteData.sublistView(src);
    for (var i = 0; i < outN; i++) {
      final pos = i * speed;
      final i0 = pos.floor();
      final i1 = (i0 + 1 < n) ? i0 + 1 : n - 1;
      final f = pos - i0;
      final v = sd.getInt16(i0 * 2, Endian.little) * (1 - f) +
          sd.getInt16(i1 * 2, Endian.little) * f;
      bd.setInt16(i * 2, v.round().clamp(-32768, 32767), Endian.little);
    }
    return outBuf;
  }

  static Future<void> stopTts() async {
    try {
      await _tts.stop();
    } catch (_) {}
    VoicePack.stop();
  }
}

/// ⑯离线语音包：模型放局域网服务器，PDA 下载一次解压即用
/// ㊱v340 默认引擎换 matcha（词典拼音+jieba 分词）：piper 的 espeak 前端把「单」折成四声
/// 且实测 lexicon 覆盖被无视；matcha 声调由词典决定（单 dan1/行号 hang2 hao4/重新 chong2 xin1），
/// 业务词组已入包内 lexicon.txt。㊱v347 分发换芯保名：模型换官方 fp32 原版（zip 约125MB），
/// 文件名沿用旧约定（258-260 存量设备零改动直接识别）；自量化 int8 缩包在部分 ARM 工业机
/// 原生层崩溃已弃用；旧 piper 67MB 兜底仍在。
class VoicePack {
  // ㉖v310 多音色：默认=piper(旧目录tts_model，已安装设备零迁移)，可选Kokoro(新目录tts_model_kokoro)
  static const _dirPiper = 'tts_model';
  static const _dirKokoro = 'tts_model_kokoro';
  static const _dirMatcha = 'tts_model_matcha'; // ㊱v340 新默认目录（与旧包并存过渡）
  static const _voiceKey = 'vp_voice'; // 选中音色：matcha（历史 piper | kokoro0 …自动迁移）
  static const _flagPiper = 'vp_disabled'; // 旧key沿用：默认女声离线禁用位
  static const _flagKokoro = 'vp_dis_kokoro'; // Kokoro独立崩溃禁用位（崩只回退Kokoro，不牵连默认）
  static const _sentFile = '.vp_trying'; // 哨兵前缀：合成中崩溃则残留，后缀带音色id
  static const _kCrashN = 'vp_crash_n'; // ㊱v340 连续崩溃计数（断电/杀进程的偶发残留不再一次判死刑）
  static const _kDisAt = 'vp_dis_at'; // ㊱v340 自动停用时刻：24小时后自动放开重试
  static const _kBadMatcha = 'vp_bad_matcha'; // ㊱v346 matcha 崩过一次即隔离，回退缩包前 piper

  /// ㉖v332 音色只保留默认（用户拍板）：Kokoro 档位下架（合成慢、弱机崩溃源），
  /// 已选 Kokoro 的老设备由 voiceId() 自动回退默认并清理其模型目录；底层多音色机制保留不拆。
  /// ㊱v340 默认档 id 改 matcha（显示名不变），老设备 piper/kokoro 一律迁移。
  static const voices = <Map<String, String>>[
    {'id': 'matcha', 'name': '标准女声（默认）'},
  ];
  static String voiceName(String id) =>
      voices.firstWhere((v) => v['id'] == id, orElse: () => voices.first)['name']!;

  static bool isKokoro(String vid) => vid.startsWith('kokoro');
  static bool isMatcha(String vid) => vid == 'matcha';
  static int sidOf(String vid) {
    final m = RegExp(r'(\d+)$').firstMatch(vid);
    return m != null ? int.parse(m.group(1)!) : 0;
  }
  static String _dirOf(String vid) => isKokoro(vid)
      ? _dirKokoro
      : isMatcha(vid)
          ? _dirMatcha
          : _dirPiper;

  static Future<String> voiceId() async {
    final sp = await SharedPreferences.getInstance();
    final v = sp.getString(_voiceKey) ?? 'matcha';
    // ㊱v340 老音色一律迁移到 matcha：piper 声调缺陷（单=四声）/kokoro 已下架。
    // Kokoro 旧目录立即异步清理；piper 旧目录留作过渡兜底（_engineVid），matcha 装好后再清。
    if (v != 'matcha') {
      await sp.setString(_voiceKey, 'matcha');
      if (isKokoro(v)) {
        unawaited(() async {
          try {
            final b = await getApplicationDocumentsDirectory();
            final d = Directory('${b.path}/$_dirKokoro');
            if (await d.exists()) await d.delete(recursive: true); // ㉖v333 异步删：178MB 同步删曾卡界面线程
          } catch (_) {}
        }());
      }
      return 'matcha';
    }
    return v;
  }

  /// ㊱v340 实际发声引擎档：matcha 未装且旧 piper 包在 → 继续用 piper 出声（不掉数字拼播），
  /// 同时后台补装 matcha；装好后旧包异步清理。引擎实例按 _engVoice（实际档）管理。
  static Future<String> _engineVid() async {
    final vid = await voiceId();
    // ㊱v346 matcha 在本机崩过（哨兵实证）→ 隔离该档，改用缩包前的 piper 出声。
    // 现场 259 仍崩、而 PC 同版本引擎 24 条真实文本全过：差异在缩包本身（自量化 int8
    // 声学模型 + matcha 才需要的 jieba 词典），不能再让设备反复试崩。
    if (isMatcha(vid)) {
      final sp = await SharedPreferences.getInstance();
      if (sp.getBool(_kBadMatcha) == true) {
        if (await installed('piper')) return 'piper';
        _maybeAutoDownload('piper'); // 旧包已被清理的设备：后台补回，本条先走兜底
        return 'piper';
      }
    }
    if (await installed(vid)) return vid;
    if (isMatcha(vid) && await installed('piper')) return 'piper';
    return vid;
  }

  /// ㊱v346 是否处于「新包崩溃隔离、已回退旧引擎」态（设置页如实展示）
  static Future<bool> matchaQuarantined() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kBadMatcha) == true;
  }

  /// ㊱v346 用户显式重试 matcha（设置页/重新下载新包）：解除隔离，从零再试
  static Future<void> clearMatchaQuarantine() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kBadMatcha);
  }

  /// ㊱v340 曾用于 matcha 装好后清理旧 piper 包（约67MB）。
  /// ㊱v346 改为**保留旧包不删**：它是 matcha 在本机崩溃时唯一的真人音兜底
  /// （缩包前设备一直用 piper 不崩）。67MB 磁盘换「不掉数字拼播、不反复闪退」划算；
  /// 用户可在设置页显式删除。函数保留为空实现，调用点与测试锚不变。
  static void _cleanupOldPiper() {}

  /// 切换音色：持久化并丢弃当前引擎实例（下次播报按新音色重建）
  static Future<void> setVoiceId(String v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_voiceKey, v);
    try {
      _tts?.free();
    } catch (_) {}
    _tts = null;
    _inited = false;
    _broken = false;
    _engVoice = null;
  }

  static Future<String> _sentPath(String vid) async {
    final b = await getApplicationDocumentsDirectory();
    return '${b.path}/$_sentFile$vid'; // 历史无后缀文件=旧默认(piper)
  }

  static Future<bool> disabled([String? vid]) async {
    vid ??= await voiceId();
    final sp = await SharedPreferences.getInstance();
    final flag = isKokoro(vid) ? _flagKokoro : _flagPiper;
    // ㊱v341 旧版（v340 前）崩溃保护一次残留即永久停用、且无停用时刻——升级上来带着
    // flag=true/无时刻的设备会永远数字拼播、24h 自动恢复无从触发（12-21 现场实锤）。
    // 一次性迁移：无时刻的旧停用标记一律放开重试；真有问题由新逻辑（连续2次+24h）重新接管。
    if (sp.getBool(_flagPiper) == true && (sp.getInt(_kDisAt) ?? 0) == 0) {
      await sp.setBool(_flagPiper, false);
      await sp.setInt(_kCrashN, 0);
      LocalLog.op('语音包自动恢复', '旧版崩溃保护无停用时刻（一次残留即永久停用），升级后一次性放开重试');
    }
    final dis = sp.getBool(flag) ?? false;
    // ㊱v340 自动停用满24小时自动放开重试：偶发崩溃（断电/杀进程/低内存）不该永久降级
    // 数字拼播等人进设置页手动救；放开后若再次连续崩溃会重新停用（crashGuard 计数）。
    if (dis && !isKokoro(vid)) {
      final at = sp.getInt(_kDisAt) ?? 0;
      if (at > 0 &&
          DateTime.now().millisecondsSinceEpoch - at > 24 * 3600 * 1000) {
        await sp.setBool(flag, false);
        await sp.setInt(_kCrashN, 0);
        LocalLog.op('语音包自动恢复', '崩溃保护满24小时，自动重新启用离线语音引擎');
        return false;
      }
    }
    return dis;
  }

  /// 设置某音色禁用位（默认当前音色）：重新启用只放开该音色，不波及另一音色
  static Future<void> setDisabled(bool v, [String? vid]) async {
    vid ??= await voiceId();
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(isKokoro(vid) ? _flagKokoro : _flagPiper, v);
    if (!v) {
      await sp.setInt(_kCrashN, 0); // ㊱v340 手动重新启用=清零崩溃计数
      await sp.remove(_kDisAt);
      _vpBroken = false; // ㊱v344 重新启用一并重置播放器错误态，下次播报干净重建
    }
    _broken = false;
    _inited = false;
    try {
      _tts?.free();
    } catch (_) {}
    _tts = null;
    _engVoice = null;
  }

  /// 启动时调用：哨兵残留=上次进程在语音合成中原生崩溃(Dart捕获不到)。
  /// v310 按音色分流：崩在Kokoro→仅禁用Kokoro并把音色切回默认女声（默认用户不受累）；
  /// ㊱v340 崩在默认档（piper/matcha/历史无后缀哨兵）→连续第2次才停用（计数 vp_crash_n）：
  /// 哨兵残留也可能来自整机断电/用户杀进程而非引擎崩溃，一次就永久降级数字拼播过严
  /// （用户投诉「有时降为数字语音」主因之一）；停用后 disabled() 24小时自动放开。
  static Future<void> crashGuard() async {
    try {
      final b = await getApplicationDocumentsDirectory();
      final hits = <String>[];
      try {
        for (final e in Directory(b.path).listSync()) {
          if (e is File) {
            final nm = e.path.split(Platform.pathSeparator).last;
            if (nm.startsWith(_sentFile)) hits.add(nm);
          }
        }
      } catch (_) {}
      if (hits.isEmpty) return;
      var kokoroCrashed = false, piperCrashed = false, matchaCrashed = false;
      for (final nm in hits) {
        // ㊱v344 哨兵新鲜度：内容=合成开始时刻（speak 写入 ISO 时间）。真原生崩溃后用户
        // 几乎立即重开 App（分钟级）；残留过老（>10分钟）=合成成功后进程被杀/断电、删哨兵
        // 没跑完，属假阳性不计崩溃（12-22 现场实锤：两次杀进程误判「连续两次异常退出」停用24h）。
        var fresh = true;
        try {
          final t = DateTime.tryParse(File('${b.path}/$nm').readAsStringSync().trim());
          if (t != null &&
              DateTime.now().difference(t) > const Duration(minutes: 10)) {
            fresh = false;
          }
        } catch (_) {} // 无内容/解析失败（历史版本哨兵）按真崩溃保守计
        try {
          File('${b.path}/$nm').deleteSync();
        } catch (_) {}
        if (!fresh) {
          LocalLog.op('语音异常退出', '上次合成后进程被外部结束（哨兵残留过老，按杀进程/断电处理），不计崩溃、继续尝试离线语音');
          continue;
        }
        final vid = nm.substring(_sentFile.length); // '' = 历史默认
        if (vid.isNotEmpty && isKokoro(vid)) {
          kokoroCrashed = true;
        } else if (isMatcha(vid)) {
          matchaCrashed = true; // ㊱v346 崩在 matcha 只隔离 matcha，不牵连缩包前的 piper
        } else {
          piperCrashed = true;
        }
      }
      final sp = await SharedPreferences.getInstance();
      if (kokoroCrashed) {
        await sp.setBool(_flagKokoro, true);
        if (isKokoro(sp.getString(_voiceKey) ?? 'matcha')) {
          await sp.setString(_voiceKey, 'matcha');
        }
        LocalLog.op('音色已回退', 'Kokoro 音色上次导致异常退出，已切回默认女声（该音色已下架，模型目录将自动清理）');
      }
      // ㊱v346 崩在 matcha：一次即隔离该档并回退缩包前的 piper（真人音保住、不再反复闪退）。
      // 隔离只针对 matcha，piper 不受影响；设置页/重新下载新包可解除隔离重试。
      if (matchaCrashed) {
        await sp.setBool(_kBadMatcha, true);
        await sp.setInt(_kCrashN, 0);
        _inited = false;
        _engVoice = null;
        try {
          _tts?.free();
        } catch (_) {}
        _tts = null;
        if (!await installed('piper')) _maybeAutoDownload('piper');
        LocalLog.op('语音引擎已回退',
            '新语音包在本机合成时异常退出，已自动回退缩包前的旧语音引擎（真人音继续可用）；如需重试新包可在设置页重新下载');
      }
      if (piperCrashed && sp.getBool(_flagPiper) != true) {
        final n = (sp.getInt(_kCrashN) ?? 0) + 1;
        await sp.setInt(_kCrashN, n);
        if (n >= 2) {
          await sp.setBool(_flagPiper, true);
          await sp.setInt(_kDisAt, DateTime.now().millisecondsSinceEpoch);
          LocalLog.op('语音包停用', '连续两次在离线语音合成中异常退出，已临时降级数字拼播（24小时后自动恢复，也可在设置页立即重新启用）');
        } else {
          LocalLog.op('语音异常退出', '上次退出发生在语音合成中（可能是断电或杀进程），本次继续尝试离线语音；若再次发生将临时停用');
        }
      }
    } catch (_) {}
  }

  static dynamic _tts; // OfflineTts（避免未装包设备启动即崩，全部 try/catch 内使用）
  static bool _inited = false;
  static bool _broken = false;
  static int _brokenAt = 0; // ㉖v333 标坏时刻：60秒后允许重试（瞬时抖动不该判死刑到重启）
  static String? _engVoice; // 当前引擎实例对应的音色（音色变化需重建）
  static AudioPlayer _player = _newOfflinePlayer();
  static bool _vpBroken = false; // ㊱v342 离线播放器原生错误态：下次播报先重建（同拼播自愈口径）
  static StreamSubscription<void>? _vpSub; // ㊵v350 当前实例事件订阅：丢弃重建前真取消
  // ㉖v335 同拼播：插件内部事件流迟到原生错误调用点接不住，创建即挂接收者
  // ㊱v342 错误即置坏：mediaserver 瞬时错误进 Error 态后每条命令皆非法（-38 刷屏），重建才恢复
  static AudioPlayer _newOfflinePlayer() {
    final p = AudioPlayer();
    _vpSub = p.onPlayerComplete.listen((_) {}, onError: (Object e) {
      _vpBroken = true;
      _audioErrThrottled(e); // ㊵v350 同错30秒节流：一次原生失败多链路重复上报不再刷屏
    });
    return p;
  }

  static Future<String> dirPath([String? vid]) async {
    vid ??= await voiceId();
    final base = await getApplicationDocumentsDirectory();
    return '${base.path}/${_dirOf(vid)}';
  }

  /// 模型文件是否就位（按音色查对应关键文件，不依赖引擎加载）
  static Future<bool> installed([String? vid]) async {
    try {
      vid ??= await voiceId();
      final d = await dirPath(vid);
      if (isKokoro(vid)) {
        return File('$d/model.int8.onnx').existsSync() &&
            File('$d/voices.bin').existsSync() &&
            File('$d/tokens.txt').existsSync();
      }
      if (isMatcha(vid)) {
        // ㊱v340 词典与分词数据是 matcha 出声的硬前提，缺一即视为未装（防半包出声怪调）
        return File('$d/model-steps-3.int8.onnx').existsSync() &&
            File('$d/vocos-22khz-univ.int8.onnx').existsSync() &&
            File('$d/lexicon.txt').existsSync() &&
            File('$d/tokens.txt').existsSync() &&
            Directory('$d/dict').existsSync();
      }
      return File('$d/model.onnx').existsSync() &&
          File('$d/tokens.txt').existsSync();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> ready() async {
    final vid = await _engineVid(); // ㊱v340 过渡期旧 piper 包也算可用
    if (_broken && _engVoice == vid && !_brokenRetryOk()) return false; // ㉖v333 限时重试
    if (await disabled(vid)) return false;
    return await installed(vid);
  }

  /// 引擎懒加载；失败标记 _broken 不再重试（本次进程内）
  /// ㊱v340 按实际档构建：matcha（词典拼音）/piper（过渡兜底）/kokoro（历史机制保留）
  static Future<bool> _ensureEngine() async {
    final vid = await _engineVid();
    if (_inited && _engVoice == vid) return _tts != null;
    if (_broken && _engVoice == vid && !_brokenRetryOk()) return false; // ㉖v333 限时重试
    if (await disabled(vid) || !await installed(vid)) return false;
    try {
      sherpa.initBindings();
      final d = await dirPath(vid);
      final kokoro = isKokoro(vid);
      final matcha = isMatcha(vid);
      final tts = sherpa.OfflineTts(
        sherpa.OfflineTtsConfig(
          // ㊱v340 matcha 数字折读规则：阿拉伯数字/日期/电话按中文读出（3号→三号）
          ruleFsts: matcha ? '$d/number.fst,$d/date.fst,$d/phone.fst' : '',
          model: sherpa.OfflineTtsModelConfig(
            vits: (kokoro || matcha)
                ? const sherpa.OfflineTtsVitsModelConfig()
                : sherpa.OfflineTtsVitsModelConfig(
                    model: '$d/model.onnx',
                    tokens: '$d/tokens.txt',
                    dataDir: '$d/espeak-ng-data'),
            matcha: matcha
                ? sherpa.OfflineTtsMatchaModelConfig(
                    acousticModel: '$d/model-steps-3.int8.onnx',
                    vocoder: '$d/vocos-22khz-univ.int8.onnx',
                    lexicon: '$d/lexicon.txt',
                    tokens: '$d/tokens.txt',
                    dictDir: '$d/dict')
                : const sherpa.OfflineTtsMatchaModelConfig(),
            kokoro: kokoro
                ? sherpa.OfflineTtsKokoroModelConfig(
                    model: '$d/model.int8.onnx',
                    voices: '$d/voices.bin',
                    tokens: '$d/tokens.txt',
                    lexicon: '$d/lexicon-all.txt',
                    dictDir: '$d/dict',
                    dataDir: '$d/espeak-ng-data')
                : const sherpa.OfflineTtsKokoroModelConfig(),
            numThreads: kokoro ? 4 : 2,
          ),
        ),
      );
      _tts = tts;
      _engVoice = vid;
      _inited = true;
      _broken = false;
      // ㊱v340 成功发声即清崩溃计数（偶发残留不累积成永久停用）；matcha 就位后清旧 piper 包
      unawaited(() async {
        try {
          final sp = await SharedPreferences.getInstance();
          if ((sp.getInt(_kCrashN) ?? 0) != 0) await sp.setInt(_kCrashN, 0);
        } catch (_) {}
      }());
      if (matcha) _cleanupOldPiper();
      return true;
    } catch (e) {
      debugPrint('[voicepack] 引擎加载失败：$e');
      _broken = true;
      _brokenAt = DateTime.now().millisecondsSinceEpoch; // ㉖v333
      _engVoice = vid;
      return false;
    }
  }

  /// ㉖v333 标坏限时重试：加载失败/合成异常只判60秒死刑——瞬时抖动（低内存/文件占用）
  /// 过后自动再试，不再「一次失败、本进程永远数字拼播」；真崩溃由启动哨兵禁用位兜底，不靠此位。
  static bool _brokenRetryOk() =>
      DateTime.now().millisecondsSinceEpoch - _brokenAt > 60000;

  static bool _autoDlBusy = false; // ㉖v333 模型缺失后台补装：单飞+每进程一次
  static bool _autoDlTried = false;

  /// ㉖v333 模型未装时后台静默补装一次（登录态+服务器有包才下）：本条消息先走兜底，
  /// 下条即真人声——修「有时退回数字语音」的主因（新装/清数据设备模型缺失只静默回退）。
  static void _maybeAutoDownload([String? wantVid]) {
    if (_autoDlBusy || _autoDlTried) return;
    _autoDlBusy = true;
    _autoDlTried = true;
    unawaited(() async {
      try {
        final r = await download(null, wantVid); // ㊱v346 可指定档：隔离后补回 piper
        LocalLog.op('语音包自动补装', r["ok"] == true ? '成功' : '${r["msg"]}');
      } catch (e) {
        LocalLog.op('语音包自动补装', '$e');
      } finally {
        _autoDlBusy = false;
      }
    }());
  }

  /// ㉖v333 开关开启/启动后预热：后台建好引擎，首条真消息不再等加载（修开启卡顿）。
  /// 只建引擎不出声；失败静默（真播报时四级兜底仍在）。
  static Future<void> warmup() async {
    try {
      if (await disabled()) return;
      if (!await installed()) {
        _maybeAutoDownload();
        return;
      }
      await _ensureEngine();
    } catch (_) {}
  }

  static Future<bool> speak(String text) async {
    final vid = await _engineVid(); // ㊱v340 实际档：matcha 未装时旧 piper 兜底发声
    if ((_broken && _engVoice == vid && !_brokenRetryOk()) ||
        await disabled(vid)) return false; // ㉖v333 标坏限时重试
    // ㊱v343 空/全OOV文本硬闸：matcha 原生 Generate 对空串、纯空白、全OOV（如"---"、"℃±×…"）
    // 转 token 失败后不判空直接越界 → 原生崩溃（12-22 同版引擎子进程实测 status=3221225477，
    // Dart 捕获不到、进程直接没了=用户报「新语音包导致软件崩溃」根因）。
    // 闸放最前：任何引擎档都不该为空文本发声；拦下返回 false 走数字拼播→提示音兜底，绝不进原生。
    text = text.trim();
    if (text.isEmpty || !RegExp(r'[\u4e00-\u9fa5A-Za-z0-9]').hasMatch(text)) {
      return false;
    }
    if (!await installed(vid)) {
      _maybeAutoDownload(); // ㉖v333 模型缺失：后台补装，本条走兜底
      return false;
    }
    if (!isMatcha(vid)) {
      _maybeAutoDownload(); // ㊱v340 过渡期旧 piper 发声：后台补装 matcha，装好后声调自动修正
    }
    File? sent;
    try {
      sent = File(await _sentPath(vid));
      sent.writeAsStringSync(
          DateTime.now().toIso8601String()); // 哨兵先行：引擎加载阶段崩溃（低内存设备）也能被下次启动识别
      LocalLog.op('语音合成', text);
    } catch (_) {}
    if (!await _ensureEngine()) {
      try {
        sent?.deleteSync();
      } catch (_) {} // Dart层可恢复的加载失败：撤哨兵不误判
      return false;
    }
    // v308 双播根因修复：合成成功并发起播放后【即算播报成功】，绝不 await「播放完成事件」。
    // 旧写法 await onPlayerComplete.first，而本工业机上该事件不可靠（同文件旧注释实锤"完成事件竞态"）：
    // 真人音频正在放、事件却不来 → 后续清理步骤出错 → 掉进 catch 误判"合成失败"返回 false
    // → 上层再放一遍数字拼播 = 真人音色与数字音色同时响。改为与数字拼播同款"即发即播"。
    bool started = false; // 一旦发起播放，本次即视为播成，不再回退数字拼播（防叠音）
    try {
      final speed = (0.5 + (await RemindPrefs.rateVal()) * 1.1).clamp(0.6, 2.0);
      final audio = _tts.generate(
              text: text, sid: sidOf(vid), speed: speed)
          as sherpa.GeneratedAudio; // v310 sid：Kokoro按音色选内置说话人，piper单说话人传0无影响
      final samples = (audio.samples as List).cast<double>();
      if (samples.isEmpty) {
        try {
          sent?.deleteSync();
        } catch (_) {}
        return false;
      }
      final dir = await getTemporaryDirectory();
      final wav = '${dir.path}/vp_${DateTime.now().millisecondsSinceEpoch}.wav';
      File(wav)
          .writeAsBytesSync(_pcmToWav16(samples, (_tts.sampleRate as int)));
      // ㉖v327 三步整体入串行队列（与拼播/停止互斥，消重入竞态）；队列内仍保持
      // 「先挂守卫再 await 超时」：timeout 丢弃等待后迟到原生错误仍有 catchError 接收（v312 语义不变）
      // ㊵v350 当条闭环：旧版坏态只「下次播报再重建」，本条 play 照打必失败却按成功返回
      // →本条无声、下一条还失败（12-23 PDA-75948 同秒4条 -38 实锤）。改为队内失败即重建
      // 重试一次；仍失败返回 false 交上层数字拼播兜底——本条必有声，错误不再逐条刷屏。
      final okPlay = await _audioSerial(() async {
        // ㊱v342 原生错误态先重建（同拼播）：Error 态一切命令皆非法，重建是唯一可靠恢复
        if (_vpBroken) {
          final old = _player;
          final oldSub = _vpSub;
          _vpBroken = false;
          _player = _newOfflinePlayer();
          _vpDiscard(old, oldSub); // ㊵v350 先摘监听再销毁：dispose 的迟到错误不再误标坏新实例
        }
        await _player.stop().catchError((Object _) {}); // ㉖v312 已释放播放器的 stop 报 -38 不中断本次播报
        await _player.setReleaseMode(ReleaseMode.stop).catchError((Object e) {
          _audioErrThrottled(e); // ㊵v350 节流留痕
        });
        // 只等「发起播放」本身（3秒兜底防卡死），不等播完：播完事件在本机不可靠
        final pf = _player.play(DeviceFileSource(wav));
        pf.catchError((Object e) {
          _vpBroken = true; // ㊱v342 命令路径错误同样置坏，下次重建
          _audioErrThrottled(e); // ㊵v350 守卫先挂（v312 语义不变）；留痕节流
        });
        var ok = true;
        try {
          await pf.timeout(const Duration(seconds: 3));
        } on TimeoutException {
          // ㊵v350 超时≠失败：本机完成事件不可靠（v308 实锤），play 可能在放只是事件不来
          // ——保持旧语义按成功返回，不重建不叠数字音；真错误才走下方重建重试
        } catch (_) {
          ok = false; // play 被原生拒绝（-38 等真错误）：重建重试
        }
        if (ok) return true;
        // ㊵v350 即时重建重试一次：原生 Error 态丢弃重建后当场重播，不等下一条
        final old = _player;
        final oldSub = _vpSub;
        _vpBroken = false;
        _player = _newOfflinePlayer();
        _vpDiscard(old, oldSub);
        await _player.setReleaseMode(ReleaseMode.stop).catchError((Object _) {});
        final pf2 = _player.play(DeviceFileSource(wav));
        pf2.catchError((Object e) {
          _vpBroken = true;
          _audioErrThrottled(e);
        });
        try {
          await pf2.timeout(const Duration(seconds: 3));
          return true;
        } on TimeoutException {
          return true; // 同上：超时不算失败，可能在放只是事件不来
        } catch (_) {
          return false; // 重建仍失败：本条交数字拼播兜底，不再按成功返回无声
        }
      });
      if (!okPlay) {
        try {
          sent?.deleteSync();
        } catch (_) {} // 未出声：撤哨兵，交上层数字拼播
        return false;
      }
      started = true;
      try {
        sent?.deleteSync();
      } catch (_) {} // 已出声：撤哨兵
      unawaited(Future<void>.delayed(const Duration(seconds: 30), () {
        try {
          File(wav).deleteSync(); // 延后清理临时音频，避免边播边删
        } catch (_) {}
      }));
      return true;
    } catch (e) {
      try {
        sent?.deleteSync();
      } catch (_) {} // Dart异常可恢复：撤哨兵，不误判崩溃
      debugPrint('[voicepack] 合成失败：$e');
      LocalLog.op('语音合成失败', '$e');
      return started; // v308：已出声则按成功返回，绝不再叠一层数字拼播
    }
  }

  static void stop() {
    try {
      // ㉖v312 同步 try 接不住异步错误：stop() 的 Future 必须自带守卫，
      //   否则已释放播放器报 -38 时错误无人接收，逃逸成「未捕获」上报（12-03 实锤第二条路径）
      // ㉖v327 入串行队列：停止不得与在途 play 交错（交错即原生非法态 -38）
      unawaited(_audioSerial(() => _player.stop()).catchError((Object e) {
        _vpBroken = true; // ㊵v350 stop 打在错误态=原生已坏，置坏下次播报干净重建
        _audioErrThrottled(e);
      }));
    } catch (_) {}
  }

  /// Float32采样 → 16bit PCM WAV 字节
  static List<int> _pcmToWav16(List<double> samples, int rate) {
    final n = samples.length;
    final buf = ByteData(44 + n * 2);
    void wstr(int off, String s) {
      for (var i = 0; i < s.length; i++) {
        buf.setUint8(off + i, s.codeUnitAt(i));
      }
    }

    wstr(0, 'RIFF');
    buf.setUint32(4, 36 + n * 2, Endian.little);
    wstr(8, 'WAVE');
    wstr(12, 'fmt ');
    buf.setUint32(16, 16, Endian.little);
    buf.setUint16(20, 1, Endian.little);
    buf.setUint16(22, 1, Endian.little);
    buf.setUint32(24, rate, Endian.little);
    buf.setUint32(28, rate * 2, Endian.little);
    buf.setUint16(32, 2, Endian.little);
    buf.setUint16(34, 16, Endian.little);
    wstr(36, 'data');
    buf.setUint32(40, n * 2, Endian.little);
    for (var i = 0; i < n; i++) {
      var v = (samples[i] * 32767).round();
      if (v > 32767) v = 32767;
      if (v < -32768) v = -32768;
      buf.setInt16(44 + i * 2, v, Endian.little);
    }
    return buf.buffer.asUint8List();
  }

  /// 从服务器下载语音包zip并解压（进度回调0~100）；vid 默认当前音色
  static Future<Map> download(void Function(double p)? onProgress,
      [String? vid]) async {
    try {
      vid ??= await voiceId();
      final kokoro = isKokoro(vid);
      final matcha = isMatcha(vid); // ㊱v340 声调修正包独立端点
      final server = await AuthStore.serverUrl();
      final tk = await AuthStore.token();
      if (server.isEmpty || tk.isEmpty) return {"ok": false, "msg": "未登录"};
      var info = kokoro
          ? await AuthApi.ttsModelInfoKokoro()
          : matcha
              ? await AuthApi.ttsModelInfoMatcha()
              : await AuthApi.ttsModelInfo();
      // ㊱v341 服务端尚未升级（无 matcha 端点=404）→ 回退旧默认包端点：声调修正待服务端
      // 升级后自动生效，过渡期先保真人音、不掉数字拼播（12-21 现场「服务器未放置语音包」实锤）。
      var legacyPack = false;
      if (matcha && info["_status"] == 404) {
        info = await AuthApi.ttsModelInfo();
        legacyPack = true;
      }
      if (info["ok"] != true) {
        return {
          "ok": false,
          "msg": info["net"] == true
              ? "无法连接服务器，请检查局域网后重试"
              : legacyPack
                  ? "服务端程序待升级且未放置旧语音包，请联系管理员"
                  : "服务器未放置语音包，请联系管理员放置后重试"
        };
      }
      final total = (info["size"] as num?)?.toDouble() ?? 0;
      final client = http.Client();
      final req = http.Request(
          "GET",
          Uri.parse(
              "$server/api/tts/model${kokoro ? '/kokoro' : matcha && !legacyPack ? '/matcha' : ''}")) // v310 Kokoro独立端点；㊱v340 matcha 独立端点；㊱v341 旧服务回退旧包
        ..headers["Authorization"] = "Bearer $tk";
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        client.close();
        return {"ok": false, "msg": "HTTP ${resp.statusCode}"};
      }
      final base = await getApplicationDocumentsDirectory();
      final zipPath =
          '${base.path}/${kokoro ? 'tts-model-kokoro' : matcha && !legacyPack ? 'tts-model-matcha' : 'tts-model'}.zip'; // ㊱v340；㊱v341 回退旧包名
      final f = File(zipPath);
      if (f.existsSync()) f.deleteSync();
      final sink = f.openWrite();
      var got = 0;
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0 && onProgress != null) onProgress(got * 100.0 / total);
      }
      await sink.flush();
      await sink.close();
      client.close();
      // 解压到对应音色目录（先清旧目录）；㊱v341 旧服务回退包解到 piper 目录供兜底引擎加载
      final dir = '${base.path}/${_dirOf(legacyPack ? 'piper' : vid)}';
      try {
        Directory(dir).deleteSync(recursive: true);
      } catch (_) {}
      final bytes = await f.readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      for (final e in archive) {
        if (!e.isFile) continue;
        final name = e.name.replaceAll('\\', '/');
        if (name.isEmpty || name.contains('..')) continue;
        final outFile = File('$dir/$name');
        await outFile.create(recursive: true);
        await outFile.writeAsBytes(e.content as List<int>);
      }
      try {
        f.deleteSync();
      } catch (_) {}
      // 换包后引擎需按新目录重建
      _inited = false;
      _broken = false;
      _engVoice = null;
      try {
        _tts?.free();
      } catch (_) {}
      _tts = null;
      if (matcha && !legacyPack) _cleanupOldPiper(); // ㊱v340 新包就位即清旧 piper 包（约67MB）；㊱v341 回退包不清
      // ㊱v344 下载/换包=用户显式修复动作：崩溃保护停用标记一并清除（新包从零重试），
      // 修「下载之后还是数字拼播」——旧包停用位不清，装好新包仍被 disabled() 挡回拼播
      // （12-22 现场实锤）。真有问题由新哨兵逻辑重新接管，不会无限崩溃。
      if (await disabled(vid)) {
        await setDisabled(false, vid);
        LocalLog.op('语音包自动恢复', '语音包重新下载成功，崩溃保护停用标记已清除，离线语音恢复');
      }
      // ㊱v346 显式重新下载 matcha = 用户要再试新包：解除崩溃隔离（崩了会再次自动回退旧引擎）
      if (matcha && !legacyPack) await clearMatchaQuarantine();
      return {"ok": true, "msg": "语音包已安装"};
    } catch (e) {
      return {"ok": false, "msg": "$e"};
    }
  }

  static Future<void> remove([String? vid]) async {
    try {
      final d = await dirPath(vid);
      Directory(d).deleteSync(recursive: true);
      // ㊱v340 删 matcha 时连过渡旧 piper 包一起删（否则设置页显示已删、播报却仍出旧声）
      if (isMatcha(vid ?? await voiceId())) {
        final b = await getApplicationDocumentsDirectory();
        final old = Directory('${b.path}/$_dirPiper');
        if (await old.exists()) await old.delete(recursive: true);
      }
    } catch (_) {}
    _tts = null;
    _inited = false;
    _broken = false;
    _engVoice = null;
  }
}

/// 提醒开关与语速持久化
class RemindPrefs {
  static const _kVoice = 'remind_voice_scan'; // 扫码语音播报
  static const _kVoiceNotify = 'remind_voice_notify'; // ㉖v332 语音通知：消息到达时朗读（默认关）
  static const _kVoiceKinds = 'remind_voice_kinds'; // ㉖v333 语音通知类别白名单（StringList；空/缺省=全类别）
  static const _kRate = 'remind_speech_rate'; // 语速
  static const _kNew = 'remind_req_new'; // 待接单
  static const _kUrge = 'remind_req_urge'; // 催单
  static const _kArrive = 'remind_req_arrive'; // 到站催扫
  static const _kResult = 'remind_req_result'; // 结果动态（接单/备齐/签收/驳回/取消/转派）
  static const _kWatch = 'remind_watch_in'; // ⑮预约到料
  static const _kStock = 'remind_stock_out'; // ⑮断料预警
  static const _kCar = 'remind_car_alarm'; // ⑱车辆告警
  static const _kInsp = 'remind_inspect'; // ㉖检验协助

  /// 通知类型 → 开关键（未列出的类型默认不弹系统通知）
  static String? keyOf(String type) => switch (type) {
        'req_new' || 'req_rush' || 'req_timeout' || 'req_reassign' => _kNew, // ㊱v337 补 req_rush：急料单通知此前 keyOf=null 被语音/横幅当"未订阅"跳过——最该响的反而不响
        'req_urge' => _kUrge,
        'req_arrive' => _kArrive,
        'req_accept' ||
        'req_ready' ||
        'req_ready_wh' ||
        'req_done' ||
        'req_reject' ||
        'req_cancel' ||
        'req_flow' ||
        'transfer_done' =>
          _kResult,
        'watch_in' => _kWatch,
        'stock_out' => _kStock,
        'ghost_out' => _kStock, // ㉖v151 幽灵出库（MES已出库但本地无入库记录）复用断料预警档：未知类型 _ => null 会被判"不订阅"，关键账实告警不许静默
        'shortage' || 'shortage_done' => _kStock, // ㉖v178 缺料反馈/认领/核销回执复用断料预警档（同为库存语义；未知类型默认不弹=反馈人收不到闭环回执）
        'car_alarm' => _kCar,
        'wmas_auth' => _kCar, // ㉖v160 WMAS凭证失效：车辆/调度类，复用 _kCar 使 PDA 能弹横幅
        'inspect' => _kInsp,
        _ => null,
      };

  /// ㉖v53 通知三档分级：2=弹横幅+声音 1=静默进消息中心(仅角标) 0=完全关闭
  /// 旧版布尔开关向后兼容：true→该类别默认档，false→0
  static String _lvKey(String k) => '${k}_lv';
  static String lvKeyOf(String k) => _lvKey(k);
  static int defaultLevelOfKey(String k) =>
      (k == _kResult || k == _kWatch) ? 1 : 2; // 结果动态/预约到料默认静默，其余弹横幅
  static int levelOfSp(SharedPreferences sp, String k) {
    final lv = sp.getInt(_lvKey(k));
    if (lv != null) return lv;
    final legacy = sp.getBool(k);
    return legacy != null ? (legacy ? defaultLevelOfKey(k) : 0) : defaultLevelOfKey(k);
  }

  static Future<int> levelOfKey(String k) async {
    final sp = await SharedPreferences.getInstance();
    return levelOfSp(sp, k);
  }

  static Future<void> setLevelKey(String k, int v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setInt(_lvKey(k), v);
  }

  static Future<bool> enabled(String kind) async {
    final k = keyOf(kind);
    if (k == null) return false;
    return await levelOfKey(k) >= 1; // 订阅（弹或静默）=服务器要发；关闭=不发
  }

  static Future<bool> banner(String kind) async {
    final k = keyOf(kind);
    if (k == null) return false;
    return await levelOfKey(k) == 2; // 仅"弹横幅"档才打扰（系统通知/底部横幅）
  }

  static Future<bool> enabledByKey(String key) async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(key) ?? true;
  }

  /// ㉖v332 语音通知总开关（默认关：朗读会打扰，用户显式开启才生效）
  static Future<bool> voiceNotifyOn() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kVoiceNotify) ?? false;
  }

  /// ㉖v333 语音类别白名单（仅本地SP不上云：服务端 prefsFor 对列表值会截断）。
  /// 空/缺省=全类别（兼容老设备）；显式空列表=全不读。
  static const voiceKindKeys = <String>[
    _kNew, _kUrge, _kArrive, _kResult, _kWatch, _kStock, _kCar, _kInsp
  ];
  static Future<Set<String>> voiceKinds() async {
    final sp = await SharedPreferences.getInstance();
    final l = sp.getStringList(_kVoiceKinds);
    if (l == null) return voiceKindKeys.toSet();
    return l.toSet();
  }

  static Future<void> setVoiceKinds(Set<String> s) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(_kVoiceKinds, s.toList());
  }

  /// ㉖v333 该类别是否朗读：总开关&&白名单&&订阅未关（0档=用户明确关闭，语音也不读）
  static Future<bool> voiceKindOn(String? key) async {
    if (key == null) return false;
    if (!await voiceNotifyOn()) return false;
    if (await levelOfKey(key) == 0) return false;
    return (await voiceKinds()).contains(key);
  }

  static Future<void> setEnabled(String key, bool v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(key, v);
  }

  static const kVoice = _kVoice;
  static const kVoiceNotify = _kVoiceNotify; // ㉖v332 语音通知开关
  static const kVoiceKinds = _kVoiceKinds; // ㉖v333 语音类别白名单
  static const kNew = _kNew;
  static const kUrge = _kUrge;
  static const kArrive = _kArrive;
  static const kResult = _kResult;
  static const kWatch = _kWatch;
  static const kStock = _kStock;
  static const kCar = _kCar;
  static const kInsp = _kInsp;

  static Future<double> rateVal() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getDouble(_kRate) ?? 0.55;
  }

  static Future<void> setRate(double v) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setDouble(_kRate, v);
  }
}

/// 供 NotifyService 读取语速（0.0~1.0，FlutterTts 用）
class Reminds {
  static Future<double> speechRate() async => RemindPrefs.rateVal();
}
