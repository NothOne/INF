package app.inf.flutter

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.ImageView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Native Android ImageView backed by API 34+ ImageDecoder so Ultra HDR (ISO 21496-1 / Gain Map)
 * images retain their gain map and trigger hardware HDR headroom when the window is in
 * COLOR_MODE_HDR — bypassing Flutter's SDR texture compositor.
 *
 * The view stays full-viewport and applies destination rects from Dart via [ImageView.imageMatrix],
 * so zoom, pan, long-image scroll, and dismiss drags keep HDR active with zero dual-layer jitter.
 */
class HdrImageViewFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val params = args as? Map<String, Any?> ?: emptyMap()
        val path = params["path"] as? String ?: ""
        val fit = params["fit"] as? String ?: "contain"
        val topAligned = params["topAligned"] as? Boolean ?: false
        val maxWidth = (params["maxWidth"] as? Number)?.toInt() ?: 0
        val initialRect = (params["rect"] as? DoubleArray)
            ?: (params["rect"] as? List<*>)?.mapNotNull { (it as? Number)?.toDouble() }?.toDoubleArray()
        return HdrImageView(messenger, viewId, context, path, fit, topAligned, maxWidth, initialRect)
    }
}

class HdrImageView(
    messenger: BinaryMessenger,
    viewId: Int,
    context: Context,
    path: String,
    private val fit: String,
    private val topAligned: Boolean,
    maxWidth: Int,
    initialRect: DoubleArray?,
) : PlatformView {

    private val channel = MethodChannel(messenger, "${VIEW_TYPE}_$viewId")
    private val imageView = object : ImageView(context) {
        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            super.onSizeChanged(w, h, oldw, oldh)
            applyMatrix()
        }
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val matrix = Matrix()
    @Volatile private var disposed = false
    private var bitmap: Bitmap? = null
    private var dstRect: DoubleArray? = if (initialRect != null && initialRect.size == 4) initialRect.copyOf() else null

    init {
        imageView.scaleType = ImageView.ScaleType.MATRIX
        imageView.adjustViewBounds = false
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setRect" -> {
                    val rect = (call.arguments as? DoubleArray)
                        ?: (call.arguments as? List<*>)?.mapNotNull { (it as? Number)?.toDouble() }?.toDoubleArray()
                    if (rect != null && rect.size == 4) {
                        dstRect = rect
                        applyMatrix()
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        if (path.isNotEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val file = File(path)
            if (file.exists()) {
                executor.execute { decodeAndShow(file, maxWidth) }
            }
        }
    }

    private fun decodeAndShow(file: File, maxWidth: Int) {
        if (disposed || Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
        val decoded = try {
            val source = ImageDecoder.createSource(file)
            ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                val width = info.size.width
                val height = info.size.height
                if (width > 0 && height > 0) {
                    var targetW = width
                    var targetH = height
                    if (maxWidth > 0 && targetW > maxWidth) {
                        val scale = maxWidth.toDouble() / targetW.toDouble()
                        targetW = maxWidth
                        targetH = floor(targetH * scale).toInt().coerceAtLeast(1)
                    }
                    val maxTex = 16384 * 0.95
                    if (targetW > maxTex || targetH > maxTex) {
                        val scale = min(maxTex / targetW.toDouble(), maxTex / targetH.toDouble())
                        targetW = floor(targetW * scale).toInt().coerceAtLeast(1)
                        targetH = floor(targetH * scale).toInt().coerceAtLeast(1)
                    }
                    if (targetW != width || targetH != height) {
                        decoder.setTargetSize(targetW, targetH)
                    }
                }
            }
        } catch (_: Throwable) {
            null
        } ?: return

        mainHandler.post {
            if (disposed || !decoded.hasGainmap()) {
                decoded.recycle()
                return@post
            }
            bitmap?.recycle()
            bitmap = decoded
            imageView.setImageBitmap(decoded)
            applyMatrix()
            channel.invokeMethod("onReady", null)
        }
    }

    private fun applyMatrix() {
        val drawable = imageView.drawable ?: return
        val dw = drawable.intrinsicWidth.toFloat()
        val dh = drawable.intrinsicHeight.toFloat()
        if (dw <= 0f || dh <= 0f) return

        val rect = dstRect
        val dstX: Float
        val dstY: Float
        val dstW: Float
        val dstH: Float
        if (rect != null) {
            dstX = rect[0].toFloat()
            dstY = rect[1].toFloat()
            dstW = rect[2].toFloat()
            dstH = rect[3].toFloat()
        } else {
            val vw = imageView.width.toFloat()
            val vh = imageView.height.toFloat()
            if (vw <= 0f || vh <= 0f) return
            dstX = 0f
            dstY = 0f
            dstW = vw
            dstH = vh
        }
        if (dstW <= 0f || dstH <= 0f) return

        val scale = if (fit == "cover") {
            max(dstW / dw, dstH / dh)
        } else {
            min(dstW / dw, dstH / dh)
        }
        val drawW = dw * scale
        val drawH = dh * scale
        val dx = dstX + (dstW - drawW) * 0.5f
        // Match Flutter SmartImage's Alignment.topCenter for cover / long top-aligned images.
        val dy = if (topAligned || fit == "cover") dstY else dstY + (dstH - drawH) * 0.5f

        matrix.reset()
        matrix.setScale(scale, scale)
        matrix.postTranslate(dx, dy)
        imageView.imageMatrix = matrix
    }

    override fun getView(): View = imageView

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        mainHandler.removeCallbacksAndMessages(null)
        imageView.setImageDrawable(null)
        bitmap?.recycle()
        bitmap = null
    }

    companion object {
        const val VIEW_TYPE = "app.inf.flutter/hdr_image"
        private val executor = Executors.newSingleThreadExecutor()

        private val ISO_GAINMAP_MARKER = "urn:iso:std:iso:ts:21496".toByteArray(Charsets.US_ASCII)
        private val HDRGM_MARKER = "hdrgm:".toByteArray(Charsets.US_ASCII)
        private val APPLE_HDR_MARKER = "HDRGainMap".toByteArray(Charsets.US_ASCII)
        private val MPF_MARKER = byteArrayOf('M'.code.toByte(), 'P'.code.toByte(), 'F'.code.toByte(), 0)

        /**
         * Fast check whether [file] contains an HDR Gain Map readable by Android 14+ ImageDecoder.
         * Scans JPEG bytes directly for standard markers to avoid decoding ordinary SDR pictures.
         */
        fun hasGainmapFile(file: File): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE || !file.exists()) {
                return false
            }
            val length = file.length()
            if (length <= 4 || length > 64L * 1024L * 1024L) return false
            return try {
                val bytes = file.readBytes()
                val isJpeg = bytes.size > 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte()
                if (isJpeg) {
                    if (contains(bytes, ISO_GAINMAP_MARKER) ||
                        contains(bytes, HDRGM_MARKER) ||
                        contains(bytes, APPLE_HDR_MARKER)
                    ) {
                        return true
                    }
                    if (!contains(bytes, MPF_MARKER)) {
                        return false
                    }
                }
                val source = ImageDecoder.createSource(file)
                val probe = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    val maxSide = maxOf(info.size.width, info.size.height)
                    if (maxSide > 512) {
                        val scale = 512.0 / maxSide.toDouble()
                        decoder.setTargetSize(
                            (info.size.width * scale).toInt().coerceAtLeast(1),
                            (info.size.height * scale).toInt().coerceAtLeast(1),
                        )
                    }
                }
                val has = probe.hasGainmap()
                probe.recycle()
                has
            } catch (_: Throwable) {
                false
            }
        }

        private fun contains(haystack: ByteArray, needle: ByteArray): Boolean {
            if (needle.isEmpty() || haystack.size < needle.size) return false
            val limit = haystack.size - needle.size
            var i = 0
            while (i <= limit) {
                if (haystack[i] == needle[0]) {
                    var matched = true
                    var j = 1
                    while (j < needle.size) {
                        if (haystack[i + j] != needle[j]) {
                            matched = false
                            break
                        }
                        j++
                    }
                    if (matched) return true
                }
                i++
            }
            return false
        }
    }
}
