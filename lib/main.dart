import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'pages/player_page.dart';
import 'providers/player_provider.dart';
import 'services/kugou_server.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 后台播放 / 系统媒体通知。必须在任何 AudioPlayer 创建之前初始化。
  // 关键：androidNotificationOngoing=false 才不会 setOngoing(true)，
  // 通知卡片因此可划掉；划掉后 audio_service 回调 onNotificationDeleted
  // -> BaseAudioHandler.stop()（停播并收起通知，再点歌可重新播）。
  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.huanmengwxhm.md3music3.audio',
      androidNotificationChannelName: '播放',
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: true,
      // 改 1：不用彩色启动图标当通知小图标（会被 alpha 蒙版压成空块），
      //       换成合规的透明底纯白 vector。
      androidNotificationIcon: 'drawable/ic_notif_mono',
      // 改 2：把通知底压深，纯白 action 图标才不会「白画白」。
      notificationColor: const Color(0xFF1B1B1F),
    );
  } catch (e) {
    debugPrint('[mini] background audio init failed: $e');
  }

  final player = PlayerProvider();

  // 点通知卡片：系统先拉起 Activity，audio_service 在 notificationClicked
  // 上发 true。用全局 navigatorKey 压到播放页，而不是只回两栏首页。
  // 冷启动（进程已被杀）时 currentSong 为 null，只能回首页，属系统限制。
  AudioService.notificationClicked.listen((clicked) {
    if (!clicked) return;
    final song = player.currentSong;
    final nav = appNavigatorKey.currentState;
    if (song == null || nav == null) return;
    nav.pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => PlayerPage(song: song)),
      (route) => route.isFirst,
    );
  });

  try {
    await KugouApiServer.start();
  } catch (e) {
    debugPrint('[mini] kugou server start failed: $e');
  }

  runApp(
    ChangeNotifierProvider.value(
      value: player,
      child: const MiniApp(),
    ),
  );
}