import 'package:shared_preferences/shared_preferences.dart';

import 'kugou_api/kugou_api_client.dart';

/// 签到逻辑（对齐老仓 KugouProvider 的判定，但不牵 Provider / 设置仓库）。
///
/// - 自动：播放歌曲时触发（PlayerProvider.playUrl），当天只发一次，未登录静默跳过。
/// - 手动：日历页三个按钮，始终发请求、不做本地拦截。
/// - 双签到：claimDayVip(receive_day) → upgradeDayVip()，两步都成功才算签到成功。
/// - 判定码与老仓一致：status==1 / error_code==0 成功；131001 今日已领取；
///   upgrade 的 20030「已升级过」也视为成功；20028 需安全验证。
class SignInService {
  SignInService._();
  static final SignInService instance = SignInService._();

  static const _kSignedDays = 'mini_signed_days_v1';

  final KugouApiClient _api = KugouApiClient();

  bool _autoRunning = false;

  /// 播放 / 登录成功 / 打开日历页都会调；当天已签或未登录直接静默返回。
  Future<(bool, String)> autoSignIfNeeded() async {
    if (_autoRunning) return (false, '');
    _autoRunning = true;
    try {
      if (!await _api.isLoggedInWhenReady()) return (false, '');
      final day = await _serverDay();
      final days = await localSignedDaysRaw();
      if (days.contains(day)) return (true, '');
      return await _signOnce(day);
    } catch (_) {
      return (false, ''); // 自动签到永远不打扰用户
    } finally {
      _autoRunning = false;
    }
  }

  /// 手动签到：不去重、强制走服务端（服务端会回「今日已领取」）。
  Future<(bool, String)> manualSignIn() async {
    if (!await _api.isLoggedInWhenReady()) return (false, '请先登录');
    final day = await _serverDay();
    try {
      return await _signOnce(day);
    } catch (e) {
      return (false, '签到失败，请稍后重试（$e）');
    }
  }

  Future<(bool, String)> _signOnce(String day) async {
    // 1) 领取畅听 VIP
    final claim = await _api.claimDayVip(day);
    if (claim == null) return (false, '签到请求无响应，请稍后重试');

    final claimOk = claim['status'] == 1 || claim['error_code'] == 0;
    final claimAlready = claim['error_code'] == 131001;
    if (!claimOk && !claimAlready) {
      final code = claim['error_code'] as int?;
      if (code == 20028) {
        return (false, '签到需要安全验证，请先在酷狗官方 App 完成一次签到');
      }
      final raw = claim['error_msg']?.toString() ?? claim['msg']?.toString() ?? '';
      return (false, raw.isNotEmpty ? raw : _mapYouthError(code));
    }

    // 2) 升级概念版（老仓特意强调：这步失败不能静默吞，否则虚标「概念版」）
    Map<String, dynamic>? upgrade;
    try {
      upgrade = await _api.upgradeDayVip();
    } catch (_) {}

    final uCode = upgrade?['error_code'] as int?;
    final uMsg = upgrade?['error_msg']?.toString() ?? upgrade?['msg']?.toString() ?? '';
    final upgradeAlready = uCode == 20030 ||
        uCode == 131001 ||
        (uMsg.contains('已升级') || uMsg.contains('已领取'));
    final upgradeOk = upgrade != null &&
        (upgrade['status'] == 1 || uCode == 0 || upgradeAlready);

    if (!upgradeOk) {
      if (uCode == 20028) {
        return (false, '升级需要安全验证，请先在酷狗官方 App 完成一次签到');
      }
      final tail = uMsg.isNotEmpty ? uMsg : _mapYouthError(uCode);
      return (false, '畅听VIP已领取，但升级概念版失败：$tail');
    }

    await _markSigned(day);
    return (true, '签到成功（概念版会员）');
  }

  /// 听歌领取（独立按钮，不影响自动签到）。130012 = 今日已领取。
  Future<(bool, String)> listenClaim() async {
    if (!await _api.isLoggedInWhenReady()) return (false, '请先登录');
    try {
      final r = await _api.listenSong();
      if (r == null) return (false, '请求无响应，请稍后重试');
      if (r['status'] == 1) return (true, '听歌领取成功');
      final code = r['error_code'] as int?;
      if (code == 130012) return (true, '今日已领取');
      return (false, _mapListenAdError(code));
    } catch (e) {
      return (false, '领取失败，请稍后重试（$e）');
    }
  }

  /// 广告领取：最多 8 次，成功且非最后一次间隔 30 秒（对齐老仓 / kgcheckin）。
  /// 30002 = 今日次数已用光，正常提前结束。
  Future<(bool, String)> adClaim({void Function(String msg)? onProgress}) async {
    if (!await _api.isLoggedInWhenReady()) return (false, '请先登录');
    var success = 0;
    try {
      for (var i = 1; i <= 8; i++) {
        final r = await _api.claimAdVip();
        if (r?['status'] == 1) {
          success++;
          onProgress?.call('广告领取 $success/8 次…');
          if (i != 8) {
            await Future<void>.delayed(const Duration(seconds: 30));
          }
        } else if (r?['error_code'] == 30002) {
          return (true, success > 0
              ? '广告领取 $success/8 次，今日次数已用光'
              : '今日广告次数已用光');
        } else {
          final code = r?['error_code'] as int?;
          return (false, success > 0
              ? '领取 $success/8 次后失败：${_mapListenAdError(code)}'
              : '领取失败：${_mapListenAdError(code)}');
        }
      }
      return (true, '广告领取 $success/8 次');
    } catch (e) {
      return (false, success > 0
          ? '领取 $success/8 次后中断：$e'
          : '领取失败：$e');
    }
  }

  /// 本月打卡记录（日历页用）。必须传 month，否则服务端默认返回最早月份。
  Future<Map<String, dynamic>?> monthRecord() async {
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    try {
      return await _api.getYouthMonthVipRecord(month: month);
    } catch (_) {
      return null;
    }
  }

  /// 本地已签日期（服务端记录不及时时给日历兜底打勾）。
  Future<Set<String>> localSignedDays() async => (await localSignedDaysRaw()).toSet();

  Future<List<String>> localSignedDaysRaw() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getStringList(_kSignedDays) ?? <String>[];
  }

  Future<void> _markSigned(String day) async {
    final sp = await SharedPreferences.getInstance();
    final list = sp.getStringList(_kSignedDays) ?? <String>[];
    if (!list.contains(day)) {
      list.add(day);
      await sp.setStringList(_kSignedDays, list);
    }
  }

  /// 服务器时间优先，拿不到就降级本地时间（老仓同款）。
  Future<String> _serverDay() async {
    int ts;
    try {
      final r = await _api.getServerNow();
      final v = (r?['data'] as Map?)?['timestamp'] as int? ??
          r?['timestamp'] as int?;
      ts = (v != null && v > 0)
          ? v
          : DateTime.now().millisecondsSinceEpoch ~/ 1000;
    } catch (_) {
      ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    }
    final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  String _mapYouthError(int? code) {
    const m = <int, String>{
      20006: '签名错误，请重新登录后重试',
      20010: '参数错误（领取日期格式有误）',
      20018: '登录已过期，请重新登录',
      20028: '酷狗拒绝领取：账号可能不符合资格，或该功能已停用',
      20030: '已升级过概念版，无需重复领取',
      20033: '今日已签到，无需重复领取',
      20034: '领取失败：领取次数已达上限',
      131001: '今日已签到，无需重复领取',
    };
    return m[code] ?? '签到失败，请稍后重试（错误码：${code ?? '未知'}）';
  }

  String _mapListenAdError(int? code) {
    const m = <int, String>{
      130012: '今日已领取',
      30002: '今日广告次数已用光',
      20006: '签名错误，请重新登录后重试',
      20010: '参数错误',
      20018: '登录已过期，请重新登录',
      20028: '酷狗拒绝领取：账号可能不符合资格，或该功能已停用',
    };
    return m[code] ?? '领取失败，请稍后重试（错误码：${code ?? '未知'}）';
  }
}
