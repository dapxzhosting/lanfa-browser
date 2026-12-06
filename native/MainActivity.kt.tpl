
import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.webkit.URLUtil
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lanfa/download")
            .setMethodCallHandler { call, result ->
                val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                try {
                    when (call.method) {
                        "enqueue" -> {
                            val url = call.argument<String>("url")!!
                            val ua = call.argument<String>("ua")
                            val cookie = call.argument<String>("cookie")
                            val referer = call.argument<String>("referer")
                            val mime = call.argument<String>("mime")
                            var name = call.argument<String>("name")
                            if (name.isNullOrEmpty()) name = URLUtil.guessFileName(url, null, mime)
                            val req = DownloadManager.Request(Uri.parse(url))
                            if (!ua.isNullOrEmpty()) req.addRequestHeader("User-Agent", ua)
                            if (!cookie.isNullOrEmpty()) req.addRequestHeader("Cookie", cookie)
                            if (!referer.isNullOrEmpty()) req.addRequestHeader("Referer", referer)
                            req.setTitle(name)
                            req.setNotificationVisibility(
                                DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED
                            )
                            req.setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, name)
                            req.setAllowedOverMetered(true)
                            result.success(dm.enqueue(req))
                        }
                        "list" -> {
                            val out = ArrayList<Map<String, Any?>>()
                            val c = dm.query(DownloadManager.Query())
                            c.use {
                                while (it.moveToNext()) {
                                    out.add(
                                        mapOf(
                                            "id" to it.getLong(it.getColumnIndexOrThrow(DownloadManager.COLUMN_ID)),
                                            "title" to it.getString(it.getColumnIndexOrThrow(DownloadManager.COLUMN_TITLE)),
                                            "status" to it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)),
                                            "bytes" to it.getLong(it.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                                            "total" to it.getLong(it.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)),
                                            "mime" to it.getString(it.getColumnIndexOrThrow(DownloadManager.COLUMN_MEDIA_TYPE)),
                                            "time" to it.getLong(it.getColumnIndexOrThrow(DownloadManager.COLUMN_LAST_MODIFIED_TIMESTAMP))
                                        )
                                    )
                                }
                            }
                            result.success(out)
                        }
                        "open" -> {
                            val id = call.argument<Number>("id")!!.toLong()
                            val uri = dm.getUriForDownloadedFile(id)
                            if (uri == null) {
                                result.success(false)
                            } else {
                                val mime = dm.getMimeTypeForDownloadedFile(id) ?: "*/*"
                                val i = Intent(Intent.ACTION_VIEW)
                                i.setDataAndType(uri, mime)
                                i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(i)
                                result.success(true)
                            }
                        }
                        "remove" -> {
                            val id = call.argument<Number>("id")!!.toLong()
                            dm.remove(id)
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("ERR", e.message, null)
                }
            }
    }
}
