package com.huanmengwxhm.md3music3

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// 继承 AudioServiceActivity 以复用 audio_service 的共享 FlutterEngine，
/// 同时挂一个 MethodChannel 做系统目录选择（SAF）与导出，不需要额外依赖。
@Suppress("DEPRECATION")
class MainActivity : AudioServiceActivity() {

    companion object {
        private const val CHANNEL = "com.huanmengwxhm.md3music3/saf"
        private const val REQ_PICK_DIR = 2026
    }

    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickDirectory" -> pickDirectory(result)
                    "exportFile" -> exportFile(
                        call.argument<String>("src"),
                        call.argument<String>("treeUri"),
                        call.argument<String>("name"),
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    /// ACTION_OPEN_DOCUMENT_TREE：系统文件选择器即授权，不需要运行时权限。
    /// persistable 授权让重启后仍可写；授权结果由 Dart 侧存 SharedPreferences。
    private fun pickDirectory(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "directory picker already open", null)
            return
        }
        pending = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        try {
            startActivityForResult(intent, REQ_PICK_DIR)
        } catch (e: Exception) {
            pending = null
            result.error("unavailable", e.message, null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_DIR) {
            val result = pending ?: return
            pending = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            } catch (_: Exception) {
                // 个别 ROM 不返回 persistable grant，本次仍可用，不致命。
            }
            result.success(uri.toString())
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    /// 用 DocumentsContract 在用户选的 tree 下建文件并复制，纯 framework API，
    /// 不用 androidx.documentfile，避免新增 gradle 依赖。
    private fun exportFile(
        src: String?,
        tree: String?,
        name: String?,
        result: MethodChannel.Result,
    ) {
        if (src == null || tree == null || name == null) {
            result.success(false)
            return
        }
        try {
            val treeUri = Uri.parse(tree)
            val parent = DocumentsContract.buildDocumentUriUsingTree(
                treeUri, DocumentsContract.getTreeDocumentId(treeUri)
            )
            val ext = name.substringAfterLast('.', "").lowercase()
            val mime = when (ext) {
                "mp3" -> "audio/mpeg"
                "flac" -> "audio/flac"
                "m4a", "aac" -> "audio/mp4"
                "ogg" -> "audio/ogg"
                "wav" -> "audio/wav"
                else -> "application/octet-stream"
            }
            val doc = DocumentsContract.createDocument(contentResolver, parent, mime, name)
                ?: return result.success(false)
            contentResolver.openOutputStream(doc)?.use { out ->
                File(src).inputStream().use { input -> input.copyTo(out) }
            } ?: return result.success(false)
            result.success(true)
        } catch (e: Exception) {
            result.error("export_failed", e.message, null)
        }
    }
}
