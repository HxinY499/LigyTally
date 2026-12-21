package com.ligy.ligy_tally

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** 只读取分享方授予的 content URI。冷启动时先排队，Flutter 就绪后逐次取走。 */
internal class ImageShares(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.ligy.ligy_tally/image_shares")
    private val queue = ArrayDeque<List<Uri>>()
    private val worker = Executors.newSingleThreadExecutor()
    private var closed = false
    private var pendingSave: Pair<ByteArray, MethodChannel.Result>? = null

    companion object {
        const val SAVE_IMAGE = 4729
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> {
                    val uris = queue.removeFirstOrNull()
                    if (uris == null) result.success(null) else prepare(uris, result)
                }
                "save" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val name = call.argument<String>("name")
                    if (bytes == null || bytes.isEmpty() || name.isNullOrBlank()) {
                        result.error("INVALID_IMAGE", "缺少图片", null)
                    } else {
                        save(name, bytes, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Android 10 起直接写入本应用创建的相册条目。旧版本让用户选择目标文件。 */
    @Suppress("DEPRECATION")
    private fun save(name: String, bytes: ByteArray, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            if (pendingSave != null) {
                result.error("BUSY", "正在保存图片", null)
                return
            }
            pendingSave = bytes to result
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/png"
                putExtra(Intent.EXTRA_TITLE, name)
            }
            try {
                activity.startActivityForResult(intent, SAVE_IMAGE)
            } catch (e: Exception) {
                pendingSave = null
                result.error("SAVE_FAILED", e.message, null)
            }
            return
        }

        writeImage(result) {
            val resolver = activity.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/LigyTally")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: error("无法创建图片")
            try {
                resolver.openOutputStream(uri)?.use { it.write(bytes) } ?: error("无法写入图片")
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                check(resolver.update(uri, values, null, null) > 0)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        }
    }

    fun finishSave(uri: Uri?) {
        val (bytes, result) = pendingSave ?: return
        pendingSave = null
        if (uri == null) {
            result.success(false)
            return
        }
        writeImage(result) {
            activity.contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: error("无法写入图片")
        }
    }

    private fun writeImage(result: MethodChannel.Result, write: () -> Unit) {
        worker.execute {
            val error = runCatching(write).exceptionOrNull()
            activity.runOnUiThread {
                if (!closed) {
                    if (error == null) result.success(true)
                    else result.error("SAVE_FAILED", error.message, null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    fun receive(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return
        if (intent.type?.startsWith("image/") != true) return
        val uris = runCatching {
            val streams = if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            } else {
                listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            }
            val clip = intent.clipData
            if (streams.isNotEmpty() || clip == null) streams
            else (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        }.getOrDefault(emptyList())
        queue.addLast(uris)
        channel.invokeMethod("available", null)
    }

    private fun prepare(uris: List<Uri>, result: MethodChannel.Result) {
        worker.execute {
            val files = mutableListOf<File>()
            val failure = runCatching {
                require(uris.size in 1..4) { "请分享 1 到 4 张图片" }
                for (uri in uris) {
                    require(uri.scheme == "content") { "图片来源不可用" }
                    val file = File.createTempFile("ai-share-", ".img", activity.cacheDir)
                    files.add(file)
                    val source = activity.contentResolver.openInputStream(uri) ?: error("无法读取图片")
                    source.use { input ->
                        file.outputStream().use { output ->
                            val buffer = ByteArray(32768)
                            var size = 0
                            while (true) {
                                val n = input.read(buffer)
                                if (n < 0) break
                                size += n
                                require(size <= 20 * 1024 * 1024) { "单张图片不能超过 20 MB" }
                                output.write(buffer, 0, n)
                            }
                        }
                    }
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(file.path, bounds)
                    require(bounds.outWidth > 0 && bounds.outHeight > 0 &&
                        bounds.outWidth.toLong() * bounds.outHeight <= 64000000
                    ) { "图片尺寸或格式不支持" }
                }
            }.exceptionOrNull()
            activity.runOnUiThread {
                if (closed || failure != null) files.forEach { it.delete() }
                if (!closed) {
                    if (failure == null) result.success(files.map { it.absolutePath })
                    else result.error("SHARE_FAILED",
                        if (failure is IllegalArgumentException) failure.message else "无法读取分享的图片", null)
                }
            }
        }
    }

    fun close() {
        pendingSave = null
        closed = true
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }
}
