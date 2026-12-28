package com.catkeyboard

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.util.LruCache
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** Downloads images and caches them on disk and, as thumbnails, in memory. */
class ImageStore(context: Context) {
    private val dir = File(context.cacheDir, "images").apply { mkdirs() }
    private val thumbs = object : LruCache<String, Bitmap>(24 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }

    fun cachedThumb(combo: Combo): Bitmap? = thumbs.get(combo.fileName)

    /** Blocking. */
    @Throws(IOException::class)
    fun thumb(combo: Combo): Bitmap {
        cachedThumb(combo)?.let { return it }
        val file = png(combo)
        val options = BitmapFactory.Options().apply { inSampleSize = 2 }
        val bitmap = BitmapFactory.decodeFile(file.path, options)
        if (bitmap == null) {
            file.delete()
            throw IOException("Bad image: ${combo.url}")
        }
        thumbs.put(combo.fileName, bitmap)
        return bitmap
    }

    /** Blocking. */
    @Throws(IOException::class)
    fun png(combo: Combo): File {
        val file = File(dir, combo.fileName)
        if (file.exists()) {
            file.setLastModified(System.currentTimeMillis())
            return file
        }
        val connection = URL(combo.url).openConnection() as HttpURLConnection
        connection.connectTimeout = 10_000
        connection.readTimeout = 10_000
        // Write elsewhere first so an interrupted download never looks complete.
        val partial = File.createTempFile("download", ".tmp", dir)
        try {
            if (connection.responseCode != 200) {
                throw IOException("HTTP ${connection.responseCode} for ${combo.url}")
            }
            connection.inputStream.use { input -> partial.outputStream().use { input.copyTo(it) } }
            if (!partial.renameTo(file)) throw IOException("Could not save ${file.name}")
        } finally {
            partial.delete()
            connection.disconnect()
        }
        return file
    }

    /** Blocking. WhatsApp stickers must be 512x512 WebP files under 100 KB. */
    @Throws(IOException::class)
    fun sticker(combo: Combo): File {
        val file = File(dir, combo.fileName.replace(".png", ".webp"))
        if (file.exists()) {
            file.setLastModified(System.currentTimeMillis())
            return file
        }
        val source = BitmapFactory.decodeFile(png(combo).path) ?: throw IOException("Bad image")
        val sticker = Bitmap.createBitmap(512, 512, Bitmap.Config.ARGB_8888)
        val scale = 512f / maxOf(source.width, source.height)
        val w = source.width * scale
        val h = source.height * scale
        val box = RectF((512 - w) / 2, (512 - h) / 2, (512 + w) / 2, (512 + h) / 2)
        Canvas(sticker).drawBitmap(source, null, box, Paint(Paint.FILTER_BITMAP_FLAG))

        @Suppress("DEPRECATION")
        val format = if (Build.VERSION.SDK_INT >= 30) {
            Bitmap.CompressFormat.WEBP_LOSSY
        } else {
            Bitmap.CompressFormat.WEBP
        }
        // Written elsewhere first, so a sticker cut short never looks complete.
        val partial = File.createTempFile("sticker", ".tmp", dir)
        try {
            for (quality in listOf(90, 70, 50, 30)) {
                val written = partial.outputStream().use { sticker.compress(format, quality, it) }
                if (!written) throw IOException("Could not make a sticker of ${combo.fileName}")
                if (partial.length() < 100_000) break
            }
            if (!partial.renameTo(file)) throw IOException("Could not save ${file.name}")
        } finally {
            partial.delete()
        }
        return file
    }

    /** Deletes the least recently used files once the cache passes 100 MB. */
    fun trim() {
        // The times are read once: a download can change one while the list is being sorted.
        val files = dir.listFiles().orEmpty().map { it to it.lastModified() }
            .sortedByDescending { it.second }.map { it.first }
        var total = 0L
        for (f in files) {
            total += f.length()
            if (total > 100L * 1024 * 1024) f.delete()
        }
    }
}
