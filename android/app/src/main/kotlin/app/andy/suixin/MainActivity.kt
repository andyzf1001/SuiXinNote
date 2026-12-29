package app.andy.suixin

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterFragmentActivity() {
    private var pickResult: MethodChannel.Result? = null
    private var pickFileResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "suixin/export")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        try {
                            val name = call.argument<String>("name")!!
                            val bytes = call.argument<ByteArray>("bytes")!!
                            val mime = call.argument<String>("mime") ?: "application/octet-stream"
                            val subdir = call.argument<String>("subdir") ?: "data"
                            result.success(saveToDownloads(name, bytes, mime, subdir))
                        } catch (e: Exception) {
                            result.error("export_failed", e.message, null)
                        }
                    }
                    "saveToTree" -> {
                        try {
                            val uri = Uri.parse(call.argument<String>("uri")!!)
                            val name = call.argument<String>("name")!!
                            val bytes = call.argument<ByteArray>("bytes")!!
                            val mime = call.argument<String>("mime") ?: "application/octet-stream"
                            val subdir = call.argument<String>("subdir") ?: "data"
                            result.success(saveToTree(uri, name, bytes, mime, subdir))
                        } catch (e: Exception) {
                            result.error("export_failed", e.message, null)
                        }
                    }
                    "pickDirectory" -> {
                        pickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, 4101)
                    }
                    "pickBackupFile" -> {
                        pickFileResult = result
                        val treeUri = call.argument<String>("uri")?.let { Uri.parse(it) }
                        // 默认从 setting/ 找备份: 自定义根目录下 setting, 否则 Download/SuiXinNote/setting
                        val initial: Uri = if (treeUri != null) {
                            val docId = DocumentsContract.getTreeDocumentId(treeUri)
                            DocumentsContract.buildDocumentUriUsingTree(treeUri, "$docId/setting")
                        } else {
                            DocumentsContract.buildDocumentUri(
                                "com.android.externalstorage.documents",
                                "primary:Download/SuiXinNote/setting"
                            )
                        }
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/json"
                            putExtra(DocumentsContract.EXTRA_INITIAL_URI, initial)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, 4102)
                    }
                    "openUrl" -> {
                        try {
                            val url = call.argument<String>("url")!!
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success("opened")
                        } catch (e: Exception) {
                            result.error("open_url_failed", e.message, null)
                        }
                    }
                    "installApk" -> {
                        try {
                            val path = call.argument<String>("path")!!
                            result.success(installApk(path))
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 4102) {
            val result = pickFileResult
            pickFileResult = null
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result?.success(null)
                return
            }
            try {
                val bytes = contentResolver.openInputStream(data.data!!)?.readBytes()
                    ?: throw IllegalStateException("read failed")
                result?.success(mapOf("name" to data.data!!.lastPathSegment, "bytes" to bytes))
            } catch (e: Exception) {
                result?.error("read_failed", e.message, null)
            }
            return
        }
        if (requestCode != 4101) return
        val result = pickResult
        pickResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result?.success(null)
            return
        }
        val uri = data.data!!
        // SAF 授权持久化, 改路径后记住
        contentResolver.takePersistableUriPermission(
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        )
        val docId = DocumentsContract.getTreeDocumentId(uri)
        val displayName = docId.substringAfterLast(':').ifEmpty { docId }
        result?.success(mapOf("uri" to uri.toString(), "name" to displayName))
    }

    /**
     * 打开已下载的更新包安装 (照 IMChat 升级: 下载后引导安装)。
     * 没给「安装未知应用」权限时先跳系统设置页, 返回 "permission",
     * Dart 侧保留已下载包并弹窗「继续安装」手动重试; 已打开安装器返回 "installing"。
     */
    private fun installApk(path: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            return "permission"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", File(path))
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return "installing"
    }

    /** 默认根目录 Download/SuiXinNote/, 子目录分类 setting/(备份) data/(普通导出) */
    private fun saveToDownloads(name: String, bytes: ByteArray, mime: String, subdir: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/SuiXinNote/" + subdir)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert failed")
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("openOutputStream failed")
            return "Download/SuiXinNote/$subdir/$name"
        }
        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            "SuiXinNote/$subdir"
        )
        dir.mkdirs()
        val file = File(dir, name)
        FileOutputStream(file).use { it.write(bytes) }
        return file.absolutePath
    }

    /** SAF 已授权根目录下按子目录分类 (setting/data) 新建文件, 子目录不存在先建 */
    private fun saveToTree(treeUri: Uri, name: String, bytes: ByteArray, mime: String, subdir: String): String {
        val docId = DocumentsContract.getTreeDocumentId(treeUri)
        val root = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        var parent = root
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
        contentResolver.query(
            childrenUri,
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                if (cursor.getString(1) == subdir) {
                    parent = DocumentsContract.buildDocumentUriUsingTree(treeUri, cursor.getString(0))
                    break
                }
            }
        }
        if (parent == root) {
            parent = DocumentsContract.createDocument(
                contentResolver, root, DocumentsContract.Document.MIME_TYPE_DIR, subdir
            ) ?: root
        }
        val created = DocumentsContract.createDocument(contentResolver, parent, mime, name)
            ?: throw IllegalStateException("createDocument failed")
        contentResolver.openOutputStream(created)?.use { it.write(bytes) }
            ?: throw IllegalStateException("openOutputStream failed")
        return "$subdir/$name"
    }
}
