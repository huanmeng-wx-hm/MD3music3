import 'package:flutter/material.dart';

import '../services/sign_in_service.dart';

/// 签到日历（按老项目那页重做，但只用 flutter/material，不引
/// material_ui / m3e_core / intl / KugouProvider，避免把整张网牵回来）。
///
/// - 月份 + 三个胶囊（签到 / 听歌领取 / 广告领取）+「仅签到异常时点击」
/// - 周一开头、已签蓝圆带右下角勾、今天描边、未来日淡显
/// - 数据来源：服务端本月 svip 记录 ∪ 本地已签（服务端不及时时兜底）
/// - 全程 SafeArea + 可滚，底部不会被三键导航 / 手势条压住
class SignInCalendarPage extends StatefulWidget {
  const SignInCalendarPage({super.key});

  @override
  State<SignInCalendarPage> createState() => _SignInCalendarPageState();
}

class _SignInCalendarPageState extends State<SignInCalendarPage> {
  final SignInService _service = SignInService.instance;

  Map<String, dynamic>? _record;
  Set<String> _localDays = <String>{};
  String _busy = '';
  String _tip = '';

  @override
  void initState() {
    super.initState();
    _load();
    // 打开页面也补一次（与播放触发共用同一「当天去重」，不会重复请求）。
    SignInService.instance.autoSignIfNeeded().then((r) async {
      if (r.$2.isNotEmpty && mounted) {
        setState(() => _tip = r.$2);
      }
      await _load();
    });
  }

  Future<void> _load() async {
    final record = await _service.monthRecord();
    final days = await _service.localSignedDays();
    if (mounted) {
      setState(() {
        _record = record;
        _localDays = days;
      });
    }
  }

  Set<int> _receivedDays(int year, int month) {
    final out = <int>{};
    final record = _record;
    if (record != null) {
      final data = record['data'] as Map<String, dynamic>?;
      final list = data?['list'] ?? data?['record_list'] ?? record['list'];
      if (list is List) {
        for (final item in list) {
          if (item is! Map) continue;
          // 只显示概念版(svip)签到记录，过滤畅听(tvip) —— 与老仓一致。
          if (item['vip_type']?.toString() != 'svip') continue;
          final d = _parseDay(item['day']);
          if (d != null && d.year == year && d.month == month) {
            out.add(d.day);
          }
        }
      }
    }
    for (final key in _localDays) {
      final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(key);
      if (m != null &&
          int.parse(m.group(1)!) == year &&
          int.parse(m.group(2)!) == month) {
        out.add(int.parse(m.group(3)!));
      }
    }
    return out;
  }

  DateTime? _parseDay(dynamic day) {
    if (day is String) {
      final m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(day);
      if (m != null) {
        return DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!),
            int.parse(m.group(3)!));
      }
    }
    if (day is int && day > 1000000000) {
      return DateTime.fromMillisecondsSinceEpoch(
          day > 1e12 ? day : day * 1000);
    }
    return null;
  }

  Future<void> _run(
      String key, Future<(bool, String)> Function() fn) async {
    if (_busy.isNotEmpty) return;
    setState(() {
      _busy = key;
      _tip = '请求中…';
    });
    try {
      final r = await fn();
      if (mounted) setState(() => _tip = r.$2);
    } finally {
      if (mounted) {
        setState(() => _busy = '');
        await _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final now = DateTime.now();
    final year = now.year;
    final month = now.month;
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leading = DateTime(year, month, 1).weekday - 1;
    final received = _receivedDays(year, month);

    return Scaffold(
      appBar: AppBar(title: const Text('签到日历')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('$year 年 $month 月',
                          textAlign: TextAlign.center,
                          style: tt.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 16),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _chip('签到', Icons.check_circle_outline,
                              _busy == 'manual',
                              () => _run('manual', _service.manualSignIn)),
                          _chip('听歌领取', Icons.headphones, _busy == 'listen',
                              () => _run('listen', _service.listenClaim)),
                          _chip(
                            '广告领取',
                            Icons.monetization_on_outlined,
                            _busy == 'ad',
                            () => _run(
                              'ad',
                              () => _service.adClaim(
                                onProgress: (m) {
                                  if (mounted) setState(() => _tip = m);
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text('仅签到异常时点击',
                          textAlign: TextAlign.center,
                          style: tt.labelSmall
                              ?.copyWith(color: cs.onSurfaceVariant)),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          for (final l in const ['一', '二', '三', '四', '五', '六', '日'])
                            Expanded(
                              child: Center(
                                child: Text(l,
                                    style: tt.labelSmall?.copyWith(
                                        color: cs.onSurfaceVariant
                                            .withValues(alpha: 0.6))),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _grid(cs, tt, year, month, leading, daysInMonth,
                          received, now),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.local_fire_department,
                                size: 20, color: cs.primary),
                            const SizedBox(width: 10),
                            Text('本月已打卡 ${received.length} / $daysInMonth 天',
                                style: tt.bodyMedium),
                          ],
                        ),
                      ),
                      if (_tip.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(_tip,
                            textAlign: TextAlign.center,
                            style: tt.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant)),
                      ],
                      // SafeArea 已吃掉 viewPadding.bottom，这里只补呼吸空间。
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String label, IconData icon, bool busy, VoidCallback? onTap) {
    return ActionChip(
      avatar: busy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      onPressed: busy ? null : onTap,
    );
  }

  Widget _grid(
    ColorScheme cs,
    TextTheme tt,
    int year,
    int month,
    int leading,
    int daysInMonth,
    Set<int> received,
    DateTime now,
  ) {
    final cells = <Widget>[];
    final rows = <Widget>[];

    void add(Widget w) {
      cells.add(w);
      if (cells.length == 7) {
        rows.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: List<Widget>.from(cells)),
        ));
        cells.clear();
      }
    }

    Widget empty() => const Expanded(
          child: AspectRatio(aspectRatio: 1, child: SizedBox()),
        );

    for (var i = 0; i < leading; i++) {
      add(empty());
    }
    for (var day = 1; day <= daysInMonth; day++) {
      final isReceived = received.contains(day);
      final isToday = day == now.day;
      final isFuture = day > now.day;
      add(Expanded(
        child: AspectRatio(
          aspectRatio: 1,
          child: Center(
            child: SizedBox(
              width: 32,
              height: 32,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isReceived
                          ? cs.primary
                          : (isToday
                              ? cs.primary.withValues(alpha: 0.1)
                              : Colors.transparent),
                      border: isToday && !isReceived
                          ? Border.all(color: cs.primary, width: 2)
                          : null,
                    ),
                  ),
                  if (isReceived)
                    Positioned(
                      bottom: -2,
                      right: -2,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: cs.secondary,
                          border:
                              Border.all(color: cs.surface, width: 1.5),
                        ),
                        child: Icon(Icons.check,
                            size: 9, color: cs.onSecondary),
                      ),
                    ),
                  Text('$day',
                      style: tt.bodySmall?.copyWith(
                        fontWeight: isToday || isReceived
                            ? FontWeight.w700
                            : null,
                        color: isReceived
                            ? cs.onPrimary
                            : (isToday
                                ? cs.primary
                                : (isFuture
                                    ? cs.onSurfaceVariant
                                        .withValues(alpha: 0.35)
                                    : cs.onSurface)),
                      )),
                ],
              ),
            ),
          ),
        ),
      ));
    }
    while (cells.isNotEmpty && cells.length < 7) {
      add(empty());
    }

    return Column(children: rows);
  }
}
