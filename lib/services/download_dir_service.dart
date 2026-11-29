import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 自选下载目录：调系统 ACTION_OPEN_DOCUMENT_TREE，拿持久化 tree URI，
/// 下载完成后把私有目录里的成品复制一份过去。
///
/// 不申请 READ/WRITE_EXTERNAL_STORAGE —— SAF 由用户在系统选择器里授权，
/// 重启后靠 persistable grant 继续有效；tree URI 存 SharedPreferences。
class DownloadDirService {
  DownloadDirService._();
  static final DownloadDirService instance = DownloadDirService._();

  static const _channel = MethodChannel('com.huanmengwxhm.md3music3/saf');
  static const _key = 'download_tree_uri';

  Future<String?> get saved async =>
      (await SharedPreferences.getInstance()).getString(_key);

  Future<String?> pick() async {
    try {
      final uri = await _channel.invokeMethod<String>('pickDirectory');
      if (uri != null) {
        await (await SharedPreferences.getInstance()).setString(_key, uri);
      }
      return uri;
    } on PlatformException catch (e) {
      debugPrint('[saf] pickDirectory: ${e.message}');
      return null;
    }
  }

  Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(_key);

  /// 把 [srcPath] 复制进已选目录；未设置目录时返回 false。
  Future<bool> copyOut(String srcPath) async {
    final tree = await saved;
    if (tree == null) return false;
    final name = srcPath
        .split(Platform.pathSeparator)
        .last
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    try {
      return await _channel.invokeMethod<bool>('exportFile', <String, String>{
            'src': srcPath,
            'treeUri': tree,
            'name': name,
          }) ??
          false;
    } on PlatformException catch (e) {
      debugPrint('[saf] exportFile: ${e.message}');
      return false;
    }
  }

  /// tree URI 长得像 content://.../tree/primary%3AMusic，取末段显示。
  String displayName(String uri) {
    try {
      final last = Uri.decodeComponent(Uri.parse(uri).pathSegments.last);
      final tail = last.split(':').last;
      return tail.isEmpty ? '已选目录' : tail;
    } catch (_) {
      return '已选目录';
    }
  }
}
