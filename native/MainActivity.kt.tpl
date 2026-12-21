
import android.Manifest
import android.app.DownloadManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ContentValues
import android.content.Context
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.res.Configuration
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.Rational
import android.view.WindowManager
import android.webkit.MimeTypeMap
import android.webkit.URLUtil
import io.flutter.embedding.android.FlutterFragmentActivity
import java.io.File
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var pendingPick: MethodChannel.Result? = null
    private var doneId = 5000
    private var mediaCh: MethodChannel? = null
    private var dlCh: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // ---- Blokir screenshot (tab privat) ----
        MethodChannel(messenger, "lanfa/secure").setMethodCallHandler { call, result ->
            if (call.method == "secure") {
                val on = call.argument<Boolean>("on") ?: false
                if (on) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                result.success(true)
            } else result.notImplemented()
        }

        // ---- Mesin unduhan (jeda/lanjut dikerjakan di Dart) ----
        val dl2 = MethodChannel(messenger, "lanfa/dl2")
        dlCh = dl2
        DownloadService.onAction = { a -> runOnUiThread { dlCh?.invokeMethod("notifAction", a) } }
        dl2.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "perms" -> {
                        val need = ArrayList<String>()
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                        ) need.add(Manifest.permission.POST_NOTIFICATIONS)
                        if (Build.VERSION.SDK_INT in 23..28 &&
                            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
                        ) need.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                        if (need.isNotEmpty()) requestPermissions(need.toTypedArray(), 7002)
                        result.success(true)
                    }
                    "progress" -> {
                        val text = call.argument<String>("text") ?: "Mengunduh"
                        val pct = call.argument<Int>("pct") ?: -1
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        if (!DownloadService.running) {
                            try {
                                val i = Intent(this, DownloadService::class.java)
                                i.putExtra("text", text)
                                i.putExtra("pct", pct)
                                if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                            } catch (e: Exception) {
                                // service opsional; unduhan tetap jalan
                            }
                        } else {
                            nm.notify(DownloadService.NOTIF_ID, DownloadService.build(this, text, pct))
                        }
                        result.success(true)
                    }
                    "stop" -> {
                        try { stopService(Intent(this, DownloadService::class.java)) } catch (e: Exception) {}
                        result.success(true)
                    }
                    "done" -> {
                        val title = call.argument<String>("title") ?: "Unduhan selesai"
                        val text = call.argument<String>("text") ?: ""
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        nm.notify(doneId++, DownloadService.buildDone(this, title, text))
                        result.success(true)
                    }
                    "publish" -> {
                        val src = call.argument<String>("src")!!
                        val name = call.argument<String>("name") ?: "file"
                        val mime = call.argument<String>("mime") ?: ""
                        val tree = call.argument<String>("tree") ?: ""
                        Thread {
                            try {
                                val uri = publish(File(src), name, mime, tree)
                                runOnUiThread { result.success(uri) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("ERR", e.message ?: e.toString(), null) }
                            }
                        }.start()
                    }
                    "open" -> {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        var mime = call.argument<String>("mime") ?: ""
                        if (mime.isBlank() || mime == "application/octet-stream") {
                            mime = contentResolver.getType(uri) ?: guessMime(call.argument<String>("name") ?: "")
                        }
                        val i = Intent(Intent.ACTION_VIEW)
                        i.setDataAndType(uri, mime)
                        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        try {
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "delete" -> {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        var ok = false
                        try {
                            if (uri.scheme == "content") {
                                if (DocumentsContract.isDocumentUri(this, uri)) {
                                    ok = DocumentsContract.deleteDocument(contentResolver, uri)
                                } else {
                                    ok = contentResolver.delete(uri, null, null) > 0
                                }
                            } else if (uri.scheme == "file") {
                                ok = File(uri.path!!).delete()
                            }
                        } catch (e: Exception) {}
                        result.success(ok)
                    }
                    "free" -> {
                        val path = call.argument<String>("path") ?: filesDir.absolutePath
                        result.success(android.os.StatFs(path).availableBytes)
                    }
                    "charging" -> {
                        val bi = registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                        val st = bi?.getIntExtra(android.os.BatteryManager.EXTRA_STATUS, -1) ?: -1
                        result.success(
                            st == android.os.BatteryManager.BATTERY_STATUS_CHARGING ||
                                st == android.os.BatteryManager.BATTERY_STATUS_FULL
                        )
                    }
                    "share" -> {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        var mime = call.argument<String>("mime") ?: ""
                        if (mime.isBlank() || mime == "application/octet-stream") {
                            mime = contentResolver.getType(uri) ?: guessMime(call.argument<String>("name") ?: "")
                        }
                        val si = Intent(Intent.ACTION_SEND)
                        si.type = mime
                        si.putExtra(Intent.EXTRA_STREAM, uri)
                        si.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        val chooser = Intent.createChooser(si, null)
                        chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        try {
                            startActivity(chooser)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "openFolder" -> {
                        try {
                            val fi = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS)
                            fi.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(fi)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "thumb" -> {
                        val tUri = Uri.parse(call.argument<String>("uri")!!)
                        val tMime = call.argument<String>("mime") ?: ""
                        val tName = call.argument<String>("name") ?: ""
                        val tSize = call.argument<Int>("size") ?: 160
                        Thread {
                            var bytes: ByteArray? = null
                            try {
                                bytes = makeThumb(tUri, tMime, tName, tSize)
                            } catch (e: Throwable) {
                                // tanpa thumbnail: Dart memakai ikon
                            }
                            runOnUiThread { result.success(bytes) }
                        }.start()
                    }
                    "unzip" -> {
                        val zUri = Uri.parse(call.argument<String>("uri")!!)
                        val zRoot = call.argument<String>("root") ?: "zip"
                        val zTree = call.argument<String>("tree") ?: ""
                        Thread {
                            try {
                                val r = unzip(zUri, zRoot, zTree)
                                runOnUiThread { result.success(hashMapOf("count" to r.first, "folder" to r.second)) }
                            } catch (e: Throwable) {
                                runOnUiThread { result.error("ERR", e.message ?: e.toString(), null) }
                            }
                        }.start()
                    }
                    "pickFolder" -> {
                        pendingPick?.success(null)
                        pendingPick = result
                        val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                        i.addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                        )
                        startActivityForResult(i, 7001)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("ERR", e.message, null)
            }
        }

        // ---- Pemutar media: picture-in-picture + putar di latar belakang ----
        val media = MethodChannel(messenger, "lanfa/media")
        mediaCh = media
        MediaService.listener = { action -> runOnUiThread { media.invokeMethod("bgAction", action) } }
        media.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "pipSupported" -> result.success(
                        Build.VERSION.SDK_INT >= 26 &&
                            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                    )
                    "pip" -> {
                        if (Build.VERSION.SDK_INT < 26) {
                            result.success(false)
                        } else {
                            val w = call.argument<Int>("w") ?: 16
                            val h = call.argument<Int>("h") ?: 9
                            var ratio = w.toFloat() / (if (h <= 0) 9 else h).toFloat()
                            if (ratio < 0.45f) ratio = 0.45f
                            if (ratio > 2.3f) ratio = 2.3f
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(Rational((ratio * 1000).toInt(), 1000))
                                .build()
                            result.success(enterPictureInPictureMode(params))
                        }
                    }
                    "bgStart" -> {
                        val i = Intent(this, MediaService::class.java)
                        i.putExtra("title", call.argument<String>("title") ?: "Memutar media")
                        try {
                            if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                        } catch (e: Exception) {
                            // opsional; tanpa service audio mungkin berhenti di latar belakang
                        }
                        result.success(true)
                    }
                    "bgStop" -> {
                        try { stopService(Intent(this, MediaService::class.java)) } catch (e: Exception) {}
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("ERR", e.message, null)
            }
        }

        // ---- Unduhan lama (DownloadManager), hanya untuk daftar lama ----
        MethodChannel(messenger, "lanfa/download")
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

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        mediaCh?.invokeMethod("pip", isInPictureInPictureMode)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 7001) {
            val r = pendingPick
            pendingPick = null
            val uri = data?.data
            if (resultCode == RESULT_OK && uri != null) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (e: Exception) {}
                val id = try { DocumentsContract.getTreeDocumentId(uri) } catch (e: Exception) { "" }
                var label = id.substringAfter(':', id)
                if (label.isEmpty()) label = "Penyimpanan"
                r?.success(mapOf("uri" to uri.toString(), "name" to label))
            } else {
                r?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    // ---- Thumbnail (gambar / video) ----
    private fun makeThumb(uri: Uri, mimeIn: String, name: String, size: Int): ByteArray? {
        var mime = mimeIn
        if (mime.isBlank() || mime == "application/octet-stream") {
            mime = contentResolver.getType(uri) ?: guessMime(name)
        }
        val bmp: android.graphics.Bitmap? = when {
            mime.startsWith("image/") -> {
                val bounds = android.graphics.BitmapFactory.Options()
                bounds.inJustDecodeBounds = true
                contentResolver.openInputStream(uri)?.use { android.graphics.BitmapFactory.decodeStream(it, null, bounds) }
                var sample = 1
                while (bounds.outWidth / (sample * 2) >= size && bounds.outHeight / (sample * 2) >= size) sample *= 2
                val opts = android.graphics.BitmapFactory.Options()
                opts.inSampleSize = sample
                contentResolver.openInputStream(uri)?.use { android.graphics.BitmapFactory.decodeStream(it, null, opts) }
            }
            mime.startsWith("video/") -> {
                val r = android.media.MediaMetadataRetriever()
                try {
                    r.setDataSource(this, uri)
                    r.getFrameAtTime(1000000L) ?: r.getFrameAtTime(0L)
                } finally {
                    try { r.release() } catch (e: Exception) {}
                }
            }
            else -> null
        }
        if (bmp == null) return null
        val longest = maxOf(bmp.width, bmp.height)
        val scale = size.toFloat() / longest
        val thumb = if (scale < 1f) {
            android.graphics.Bitmap.createScaledBitmap(
                bmp, maxOf(1, (bmp.width * scale).toInt()), maxOf(1, (bmp.height * scale).toInt()), true
            )
        } else bmp
        val bos = java.io.ByteArrayOutputStream()
        thumb.compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, bos)
        return bos.toByteArray()
    }

    // ---- Ekstrak zip ----
    private fun zipClean(s: String): String = s.filter { it >= ' ' && it != '/' && it != '\\' }.trim()

    /** Pecah path entri zip jadi segmen aman; null bila mencurigakan (mis. "../" = zip-slip). */
    private fun zipSegs(raw: String): List<String>? {
        val parts = raw.replace('\\', '/').split('/').filter { it.isNotEmpty() && it != "." }
        if (parts.isEmpty() || parts.any { it == ".." }) return null
        val segs = parts.map { zipClean(it) }
        if (segs.any { it.isEmpty() }) return null
        return segs
    }

    /** Ekstrak [zip] ke folder baru bernama [rootName] di folder tujuan. Mengembalikan (jumlah berkas, nama folder). */
    private fun unzip(zip: Uri, rootName: String, tree: String): Pair<Int, String> {
        val resolver = contentResolver
        var root = zipClean(rootName)
        if (root.isEmpty()) root = "zip"
        val maxEntries = 50000
        val maxBytes = 16L shl 30
        var count = 0
        var total = 0L

        val treeUri: Uri? = if (tree.isNotEmpty()) Uri.parse(tree) else null
        val treeParent: Uri? = treeUri?.let {
            DocumentsContract.buildDocumentUriUsingTree(it, DocumentsContract.getTreeDocumentId(it))
        }
        // Android 10+: MediaStore menggabungkan ke folder lama; pilih nama folder yang belum dipakai.
        if (treeUri == null && Build.VERSION.SDK_INT >= 29) {
            fun taken(nm: String): Boolean = try {
                resolver.query(
                    MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                    arrayOf(MediaStore.MediaColumns._ID),
                    MediaStore.MediaColumns.RELATIVE_PATH + " LIKE ?",
                    arrayOf(Environment.DIRECTORY_DOWNLOADS + "/" + nm + "/%"), null
                )?.use { it.moveToFirst() } ?: false
            } catch (e: Exception) { false }
            var cand = root
            var k = 1
            while (taken(cand)) { cand = "$root ($k)"; k++ }
            root = cand
        }
        val legacyRoot: File? = if (treeUri == null && Build.VERSION.SDK_INT < 29) {
            val dl = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            var d = File(dl, root)
            var n = 1
            while (d.exists()) {
                d = File(dl, "$root ($n)")
                n++
            }
            d.mkdirs()
            root = d.name
            d
        } else null
        val dirCache = HashMap<String, Uri>()
        var shown = root
        fun displayName(u: Uri): String? = try {
            resolver.query(u, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (e: Exception) { null }

        fun safDir(segs: List<String>): Uri {
            var cur: Uri = treeParent ?: throw Exception("Folder tujuan tidak valid")
            var key = ""
            for (sg in segs) {
                key += "/$sg"
                val hit = dirCache[key]
                if (hit != null) {
                    cur = hit
                    continue
                }
                val made = DocumentsContract.createDocument(resolver, cur, DocumentsContract.Document.MIME_TYPE_DIR, sg)
                    ?: throw Exception("Tidak bisa membuat folder $sg")
                dirCache[key] = made
                if (key == "/$root") shown = displayName(made) ?: root
                cur = made
            }
            return cur
        }

        val raw = resolver.openInputStream(zip) ?: throw Exception("Tidak bisa membaca berkas zip")
        try {
            java.util.zip.ZipInputStream(java.io.BufferedInputStream(raw, 1 shl 16)).use { zin ->
                val buf = ByteArray(1 shl 18)
                while (true) {
                    val e = zin.nextEntry ?: break
                    if (e.isDirectory) continue
                    val segs = zipSegs(e.name) ?: continue
                    count++
                    if (count > maxEntries) throw Exception("Isi zip terlalu banyak berkas")
                    val fileName = segs.last()
                    val dirs = segs.dropLast(1)
                    val mime = guessMime(fileName)
                    var pending: Uri? = null
                    val out: java.io.OutputStream
                    if (treeParent != null) {
                        val dir = safDir(listOf(root) + dirs)
                        val doc = DocumentsContract.createDocument(resolver, dir, mime, fileName)
                            ?: throw Exception("Tidak bisa membuat $fileName")
                        out = resolver.openOutputStream(doc, "w") ?: throw Exception("Tidak bisa menulis $fileName")
                    } else if (legacyRoot != null) {
                        val f = File(legacyRoot, segs.joinToString("/"))
                        if (!f.canonicalPath.startsWith(legacyRoot.canonicalPath + File.separator)) continue
                        f.parentFile?.mkdirs()
                        out = f.outputStream()
                    } else {
                        val v = ContentValues()
                        v.put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                        v.put(MediaStore.MediaColumns.MIME_TYPE, mime)
                        v.put(
                            MediaStore.MediaColumns.RELATIVE_PATH,
                            Environment.DIRECTORY_DOWNLOADS + "/" + (listOf(root) + dirs).joinToString("/")
                        )
                        v.put(MediaStore.MediaColumns.IS_PENDING, 1)
                        val u = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v)
                            ?: throw Exception("Gagal membuat $fileName")
                        pending = u
                        out = resolver.openOutputStream(u, "w") ?: throw Exception("Tidak bisa menulis $fileName")
                    }
                    try {
                        out.use { o ->
                            while (true) {
                                val n = zin.read(buf)
                                if (n < 0) break
                                total += n
                                if (total > maxBytes) throw Exception("Isi zip terlalu besar")
                                o.write(buf, 0, n)
                            }
                        }
                        val pu = pending
                        if (pu != null) {
                            val done = ContentValues()
                            done.put(MediaStore.MediaColumns.IS_PENDING, 0)
                            resolver.update(pu, done, null, null)
                        }
                    } catch (x: Exception) {
                        val pu = pending
                        if (pu != null) {
                            try { resolver.delete(pu, null, null) } catch (y: Exception) {}
                        }
                        throw x
                    }
                }
            }
        } catch (e: java.util.zip.ZipException) {
            throw Exception("Zip rusak atau terenkripsi (kata sandi belum didukung)")
        }
        return Pair(count, shown)
    }

    private fun guessMime(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }

    /** Salin dengan buffer besar (1 MB). copyTo bawaan memakai 8 KB, sangat lambat di penyimpanan scoped/FUSE. */
    private fun copyBig(src: File, out: java.io.OutputStream) {
        val buf = ByteArray(1 shl 20)
        src.inputStream().use { i ->
            out.use { o ->
                while (true) {
                    val n = i.read(buf)
                    if (n < 0) break
                    o.write(buf, 0, n)
                }
                o.flush()
            }
        }
    }

    /** Salin berkas sementara ke tujuan akhir; hasilnya URI string. */
    private fun publish(src: File, name: String, mime0: String, tree: String): String {
        val mime = if (mime0.isBlank()) guessMime(name) else mime0
        val resolver = contentResolver

        if (tree.isNotEmpty()) {
            val treeUri = Uri.parse(tree)
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val parent = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
            val doc = DocumentsContract.createDocument(resolver, parent, mime, name)
                ?: throw Exception("Tidak bisa membuat file di folder tujuan")
            try {
                val out = resolver.openOutputStream(doc, "w") ?: throw Exception("Tidak bisa menulis ke folder tujuan")
                copyBig(src, out)
            } catch (e: Exception) {
                // Jangan tinggalkan file setengah jadi; "Lanjut" akan membuat salinan baru.
                try { DocumentsContract.deleteDocument(resolver, doc) } catch (x: Exception) {}
                throw e
            }
            return doc.toString()
        }

        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues()
            values.put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            values.put(MediaStore.MediaColumns.MIME_TYPE, mime)
            values.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            values.put(MediaStore.MediaColumns.IS_PENDING, 1)
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw Exception("Gagal membuat berkas di folder Download")
            try {
                val out = resolver.openOutputStream(uri, "w") ?: throw Exception("Tidak bisa menulis berkas")
                copyBig(src, out)
                val done = ContentValues()
                done.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, done, null, null)
            } catch (e: Exception) {
                try { resolver.delete(uri, null, null) } catch (x: Exception) {}
                throw e
            }
            return uri.toString()
        }

        // Android 9 ke bawah: tulis langsung ke folder Download publik
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        dir.mkdirs()
        var f = File(dir, name)
        if (f.exists()) {
            val base = name.substringBeforeLast('.', name)
            val ext = name.substringAfterLast('.', "")
            var n = 1
            while (f.exists()) {
                f = File(dir, if (ext.isEmpty()) "$base ($n)" else "$base ($n).$ext")
                n++
            }
        }
        try {
            copyBig(src, f.outputStream())
        } catch (e: Exception) {
            try { f.delete() } catch (x: Exception) {}
            throw e
        }
        try {
            @Suppress("DEPRECATION")
            val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
            @Suppress("DEPRECATION")
            val id = dm.addCompletedDownload(f.name, f.name, true, mime, f.absolutePath, f.length(), false)
            val u = dm.getUriForDownloadedFile(id)
            if (u != null) return u.toString()
        } catch (e: Exception) {}
        return Uri.fromFile(f).toString()
    }
}
