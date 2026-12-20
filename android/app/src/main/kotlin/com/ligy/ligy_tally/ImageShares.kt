package com.ligy.ligy_tally

import android.app.Activity
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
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

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "take") {
                result.notImplemented()
            } else {
                val uris = queue.removeFirstOrNull()
                if (uris == null) result.success(null) else prepare(uris, result)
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
        closed = true
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }
}
