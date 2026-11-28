import 'package:shared_preferences/shared_preferences.dart';

import 'kugou_api/kugou_models.dart';

/// 只存用户选的「目标音质」，不存播放链接、不存实际回写音质。
/// 实际音质由 KugouPlayUrl.quality 决定（上游可能降级），存在 Provider 里。
class QualityPref {
  QualityPref._();
  static final QualityPref instance = QualityPref._();

  static const _key = 'mini_quality_v1';

  Future<String> load() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_key) ?? KugouQuality.standard;
  }

  Future<void> save(String quality) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_key, quality);
  }
}
