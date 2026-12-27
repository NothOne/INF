package app.inf.flutter

import android.Manifest
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import android.util.Rational
import android.view.HapticFeedbackConstants
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.WebSettings
import android.webkit.WebView
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The only native piece the rewrite needs: the WebView cookie store is shared between the login
 * page and the Dart HTTP client, exactly like the Compose app's WebViewCookieJar.
 */
class MainActivity : FlutterActivity() {

    private val channelName = "app.inf.flutter/native"

    /** The link an intent brought (`inf://open?url=…`, a Weibo address, shared text), until Dart takes it. */
    private var pendingLink: String? = null

    /** A coarse location asked for while the permission dialog was up; at most one at a time. */
    private var pendingLocation: MethodChannel.Result? = null

    /** Transient audio focus held while a video or audio clip is playing, so background music resumes. */
    private var audioFocusRequest: AudioFocusRequest? = null
    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener {}

    private companion object {
        /** A fix younger than this is the same city, so asking for another only makes the user wait. */
        const val FRESH_FIX_NANOS = 30L * 60 * 1000 * 1000 * 1000

        /** How long a fresh fix may take before the last known one has to do. */
        const val LOCATION_TIMEOUT_MS = 4000L
        const val LOCATION_REQUEST_CODE = 41
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Run before the engine so Dart's first cookie read sees a seeded session.
        if (BuildConfig.DEBUG) seedCookies()
        pendingLink = linkOf(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        linkOf(intent)?.let { pendingLink = it }
    }

    /**
     * Any link a page or a post hands over, `intent://` included. Such an intent may only name a
     * browsable activity, never a component; when nothing takes it, its browser_fallback_url does.
     */
    private fun openExternal(url: String, target: String? = null): Boolean {
        val intent = if (url.startsWith("intent:", ignoreCase = true)) {
            try {
                Intent.parseUri(url, Intent.URI_INTENT_SCHEME).apply {
                    component = null
                    selector = null
                }
            } catch (error: Exception) {
                return false
            }
        } else {
            Intent(Intent.ACTION_VIEW, Uri.parse(url))
        }
        // Map apps answer geo: only without it.
        if (intent.scheme != "geo") intent.addCategory(Intent.CATEGORY_BROWSABLE)
        if (target != null) intent.setPackage(target)
        return try {
            startActivity(intent)
            true
        } catch (error: ActivityNotFoundException) {
            val fallback = intent.getStringExtra("browser_fallback_url")
            target == null && fallback != null && fallback.startsWith("http") && openExternal(fallback)
        }
    }

    /** A Weibo address opened or text shared here; Dart finds the link in shared text itself. */
    private fun linkOf(intent: Intent?): String? {
        if (intent?.action == Intent.ACTION_SEND) return intent.getStringExtra(Intent.EXTRA_TEXT)
        val data = intent?.data ?: return null
        return when (data.scheme?.lowercase()) {
            "inf" -> data.takeIf { it.host.equals("open", ignoreCase = true) }?.getQueryParameter("url")
            "http", "https", "sinaweibo" -> data.toString()
            else -> null
        }
    }

    private fun seedCookies() {
        intent?.getStringExtra("seedCookie")?.takeIf { it.isNotBlank() }?.let { raw ->
            val manager = CookieManager.getInstance()
            raw.split(';').map { it.trim() }.filter { it.contains('=') }.forEach {
                manager.setCookie("https://m.weibo.cn/", it)
            }
            manager.flush()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (BuildConfig.DEBUG) WebView.setWebContentsDebuggingEnabled(true)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            HdrImageView.VIEW_TYPE,
            HdrImageViewFactory(flutterEngine.dartExecutor.binaryMessenger),
        )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "takeLink" -> {
                            result.success(pendingLink)
                            pendingLink = null
                        }
                        "getCookies" -> {
                            val url = call.argument<String>("url") ?: "https://m.weibo.cn/"
                            val manager = CookieManager.getInstance()
                            manager.flush()
                            result.success(manager.getCookie(url) ?: "")
                        }
                        "setCookie" -> {
                            val url = call.argument<String>("url") ?: "https://m.weibo.cn/"
                            val value = call.argument<String>("value") ?: ""
                            val manager = CookieManager.getInstance()
                            manager.setCookie(url, value)
                            manager.flush()
                            result.success(true)
                        }
                        "clearCookies" -> {
                            val manager = CookieManager.getInstance()
                            manager.removeAllCookies(null)
                            manager.flush()
                            result.success(true)
                        }
                        "clearAuthCookies" -> {
                            val manager = CookieManager.getInstance()
                            // getCookie() does not report a cookie's Domain, and an expiring
                            // Set-Cookie only replaces a cookie with the same domain, so
                            // expire each name both as host-only and on its parent domain.
                            val hosts = mapOf(
                                "m.weibo.cn" to ".weibo.cn",
                                "weibo.com" to ".weibo.com",
                                "passport.weibo.com" to ".passport.weibo.com",
                                "passport.weibo.cn" to ".weibo.cn",
                                "login.sina.com.cn" to ".sina.com.cn",
                                "passport.sina.cn" to ".sina.cn",
                            )
                            val names = listOf("SUB", "SUBP", "ALF", "ALC", "SRF", "SRT", "SSOLoginState", "MLOGIN", "SCF")
                            for ((host, domain) in hosts) {
                                val url = "https://$host/"
                                for (name in names) {
                                    manager.setCookie(url, "$name=; Max-Age=0; Path=/; Secure")
                                    manager.setCookie(url, "$name=; Max-Age=0; Path=/; Domain=$domain; Secure")
                                }
                            }
                            manager.flush()
                            result.success(true)
                        }
                        "userAgent" -> result.success(WebSettings.getDefaultUserAgent(this))
                        "openUrl" -> {
                            val url = call.argument<String>("url")
                            if (url.isNullOrBlank()) {
                                result.success(false)
                            } else {
                                val target = call.argument<String>("package")
                                result.success(if (target != null) openExternal(url, target) else openExternal(url))
                            }
                        }
                        "openDefaultLinkSettings" -> result.success(openDefaultLinkSettings())
                        "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                        "isHdrSupported" -> result.success(isHdrSupported())
                        "setHdrMode" -> {
                            val enabled = call.argument<Boolean>("enabled") == true
                            result.success(setHdrMode(enabled))
                        }
                        "hasHdrGainmap" -> {
                            val path = call.argument<String>("path")
                            if (path.isNullOrBlank()) {
                                result.success(false)
                            } else {
                                Thread {
                                    val has = HdrImageView.hasGainmapFile(File(path))
                                    runOnUiThread { result.success(has) }
                                }.start()
                            }
                        }
                        "isMetered" -> {
                            val manager = getSystemService(ConnectivityManager::class.java)
                            result.success(manager?.isActiveNetworkMetered ?: true)
                        }
                        "isPipAvailable" -> result.success(
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                        )
                        "enterPip" -> {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                            ) {
                                val ratio = (call.argument<Double>("aspectRatio") ?: (16.0 / 9.0))
                                    .coerceIn(0.42, 2.39)
                                val params = PictureInPictureParams.Builder()
                                    .setAspectRatio(Rational((ratio * 1000).toInt(), 1000))
                                    .build()
                                result.success(enterPictureInPictureMode(params))
                            } else {
                                result.success(false)
                            }
                        }
                        "saveImage" -> {
                            val path = call.argument<String>("path")
                            val name = call.argument<String>("name") ?: "INF-image.jpg"
                            val mime = call.argument<String>("mime") ?: "image/jpeg"
                            if (path.isNullOrBlank()) {
                                result.error("save_image", "missing path", null)
                            } else {
                                Thread {
                                    try {
                                        val saved = saveImageToGallery(File(path), name, mime)
                                        runOnUiThread { result.success(saved) }
                                    } catch (error: Throwable) {
                                        runOnUiThread { result.error("save_image", error.message, null) }
                                    }
                                }.start()
                            }
                        }
                        "saveMotionPhoto" -> {
                            val image = call.argument<String>("image")
                            val video = call.argument<String>("video")
                            val name = call.argument<String>("name") ?: "INF-live.jpg"
                            if (image.isNullOrBlank() || video.isNullOrBlank()) {
                                result.error("save_motion_photo", "missing path", null)
                            } else {
                                Thread {
                                    val target = File(cacheDir, "motion-" + System.nanoTime() + ".jpg")
                                    try {
                                        MotionPhoto.compose(File(image), File(video), target, cacheDir)
                                        val saved = saveImageToGallery(target, name, "image/jpeg", motionPhoto = true)
                                        runOnUiThread { result.success(saved) }
                                    } catch (error: Throwable) {
                                        Log.w("INF", "save motion photo failed", error)
                                        runOnUiThread { result.error("save_motion_photo", error.message, null) }
                                    } finally {
                                        target.delete()
                                    }
                                }.start()
                            }
                        }
                        "saveVideo" -> {
                            val path = call.argument<String>("path")
                            val name = call.argument<String>("name") ?: "INF-video.mp4"
                            val remux = call.argument<Boolean>("remux") == true
                            if (path.isNullOrBlank()) {
                                result.error("save_video", "missing path", null)
                            } else {
                                Thread {
                                    val remuxed = File(cacheDir, "remux-" + System.nanoTime() + ".mp4")
                                    try {
                                        val source = if (remux && MotionPhoto.remuxToMp4(File(path), remuxed)) {
                                            remuxed
                                        } else {
                                            File(path)
                                        }
                                        val saved = saveVideoToGallery(source, name)
                                        runOnUiThread { result.success(saved) }
                                    } catch (error: Throwable) {
                                        runOnUiThread { result.error("save_video", error.message, null) }
                                    } finally {
                                        remuxed.delete()
                                    }
                                }.start()
                            }
                        }
                        "peakRefreshRate" -> {
                            val peak = display?.supportedModes?.maxByOrNull { it.refreshRate }
                            if (peak != null) {
                                runOnUiThread {
                                    window.attributes = window.attributes.apply {
                                        preferredRefreshRate = peak.refreshRate
                                    }
                                }
                                result.success(peak.refreshRate.toDouble())
                            } else {
                                result.success(null)
                            }
                        }
                        "brightness" -> {
                            val own = window.attributes.screenBrightness
                            result.success(
                                if (own >= 0) own.toDouble()
                                else (Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0)
                                    .coerceIn(0.0, 1.0)
                            )
                        }
                        "setBrightness" -> {
                            val value = call.argument<Double>("value") ?: -1.0
                            window.attributes = window.attributes.apply {
                                screenBrightness = if (value < 0) -1f else value.toFloat().coerceIn(0.01f, 1f)
                            }
                            result.success(true)
                        }
                        "volume" -> {
                            val audio = getSystemService(AudioManager::class.java)
                            val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            result.success(audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max)
                        }
                        "setVolume" -> {
                            val audio = getSystemService(AudioManager::class.java)
                            val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                            val value = (call.argument<Double>("value") ?: 0.0).coerceIn(0.0, 1.0)
                            audio.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(value * max).toInt(), 0)
                            result.success(true)
                        }
                        "setAudioFocus" -> result.success(setAudioFocus(call.argument<Boolean>("active") == true))
                        "keepScreenOn" -> {
                            if (call.argument<Boolean>("on") == true) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(true)
                        }
                        "haptic" -> result.success(
                            window.decorView.performHapticFeedback(hapticConstant(call.argument<String>("kind")))
                        )
                        "currentLocation" -> requestLocation(result)
                        "installApk" -> {
                            val path = call.argument<String>("path")
                            result.success(if (path.isNullOrBlank()) "failed" else installApk(File(path)))
                        }
                        "weiboSign" -> {
                            val info = call.argument<String>("info") ?: ""
                            result.success(WeiboClientSign.sign(applicationContext, info))
                        }
                        "weiboI" -> result.success(WeiboClientSign.iValue(applicationContext))
                        "weiboCum" -> {
                            val path = call.argument<String>("path") ?: ""
                            result.success(WeiboClientSign.cum(applicationContext, path))
                        }
                        "clientDeviceInfo" -> result.success(WeiboClientSign.deviceInfo(applicationContext))
                        else -> result.notImplemented()
                    }
                } catch (error: Throwable) {
                    result.error("native_error", error.message, null)
                }
            }
    }

    override fun onDestroy() {
        setAudioFocus(false)
        super.onDestroy()
    }

    private fun isHdrSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        }
        return currentDisplay?.isHdr == true
    }

    private fun setHdrMode(enabled: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val mode = if (enabled && isHdrSupported()) {
            ActivityInfo.COLOR_MODE_HDR
        } else {
            ActivityInfo.COLOR_MODE_DEFAULT
        }
        runOnUiThread {
            window.colorMode = mode
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                window.desiredHdrHeadroom = 0f
            }
        }
        return mode == ActivityInfo.COLOR_MODE_HDR
    }

    private fun setAudioFocus(active: Boolean): Boolean {
        val audio = getSystemService(AudioManager::class.java) ?: return false
        if (active) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                if (audioFocusRequest != null) return true
                val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                            .build()
                    )
                    .setOnAudioFocusChangeListener(audioFocusListener)
                    .build()
                val granted = audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
                if (granted) audioFocusRequest = request
                return granted
            } else {
                @Suppress("DEPRECATION")
                return audio.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
                ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            }
        } else {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val request = audioFocusRequest ?: return true
                audioFocusRequest = null
                audio.abandonAudioFocusRequest(request)
            } else {
                @Suppress("DEPRECATION")
                audio.abandonAudioFocus(audioFocusListener)
            }
            return true
        }
    }

    /**
     * System constants instead of raw vibrator timings: each vendor tunes these waveforms for its
     * motor, and performHapticFeedback honours the system touch-feedback switch without VIBRATE.
     */
    private fun hapticConstant(kind: String?): Int {
        val sdk = Build.VERSION.SDK_INT
        return when (kind) {
            "toggleOn" -> if (sdk >= 34) HapticFeedbackConstants.TOGGLE_ON else HapticFeedbackConstants.CONTEXT_CLICK
            "toggleOff" -> if (sdk >= 34) HapticFeedbackConstants.TOGGLE_OFF else HapticFeedbackConstants.CLOCK_TICK
            "longPress" -> HapticFeedbackConstants.LONG_PRESS
            "threshold" -> if (sdk >= 34) {
                HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE
            } else {
                HapticFeedbackConstants.CONTEXT_CLICK
            }
            "thresholdRelease" -> if (sdk >= 34) {
                HapticFeedbackConstants.GESTURE_THRESHOLD_DEACTIVATE
            } else {
                HapticFeedbackConstants.CLOCK_TICK
            }
            "success" -> if (sdk >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY
            "error" -> if (sdk >= 30) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS
            else -> HapticFeedbackConstants.CLOCK_TICK
        }
    }

    /**
     * The device's city, coarsely. The permission is asked for here and a refusal answers null as
     * well: the picker offers the manual list in either case.
     */
    private fun requestLocation(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            // A second ask while the dialog is still up: neither can be answered, so the newer one
            // takes the callback and the older one is told there is nothing.
            pendingLocation?.success(null)
            pendingLocation = result
            requestPermissions(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), LOCATION_REQUEST_CODE)
            return
        }
        coarseLocation(result)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != LOCATION_REQUEST_CODE) return
        val result = pendingLocation ?: return
        pendingLocation = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            coarseLocation(result)
        } else {
            result.success(null)
        }
    }

    /**
     * A coarse fix from the network provider — Wi-Fi and cell towers, never GPS, so the answer is a
     * city and not a street. A fix younger than half an hour is that same city already. Otherwise the
     * last known one is held as the fallback and a fresh one is waited for; whatever comes first, or
     * the deadline, answers once.
     */
    private fun coarseLocation(result: MethodChannel.Result) {
        val manager = getSystemService(LocationManager::class.java)
        val handler = Handler(Looper.getMainLooper())
        var answered = false

        fun answer(location: Location?) {
            if (answered) return
            answered = true
            handler.removeCallbacksAndMessages(null)
            result.success(location?.let { mapOf("lat" to it.latitude, "lon" to it.longitude) })
        }

        val last = try {
            manager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
        } catch (error: SecurityException) {
            null
        }
        if (last != null && SystemClock.elapsedRealtimeNanos() - last.elapsedRealtimeNanos < FRESH_FIX_NANOS) {
            answer(last)
            return
        }
        val provider = when {
            manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
            manager.isProviderEnabled(LocationManager.PASSIVE_PROVIDER) -> LocationManager.PASSIVE_PROVIDER
            else -> null
        }
        if (provider == null) {
            answer(last)
            return
        }
        handler.postDelayed({ answer(last) }, LOCATION_TIMEOUT_MS)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                manager.getCurrentLocation(provider, CancellationSignal(), mainExecutor) { answer(it ?: last) }
            } else {
                manager.requestSingleUpdate(provider, object : LocationListener {
                    override fun onLocationChanged(location: Location) = answer(location)

                    @Deprecated("Required by the interface")
                    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

                    override fun onProviderEnabled(provider: String) {}

                    override fun onProviderDisabled(provider: String) = answer(last)
                }, Looper.getMainLooper())
            }
        } catch (error: Exception) {
            answer(last)
        }
    }

    private fun saveImageToGallery(source: File, name: String, mime: String, motionPhoto: Boolean = false): String? {
        if (!source.exists() || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/INF")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: return null
        resolver.openOutputStream(uri)?.use { out -> source.inputStream().use { it.copyTo(out) } }
        values.clear()
        values.put(MediaStore.Images.Media.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
        if (motionPhoto) markVivoLivePhoto(uri)
        return "Pictures/INF/$name"
    }

    /**
     * vivo's gallery ignores the Motion Photo XMP and lists a picture as live only by MediaStore's
     * vivo-only `live_photo` column, which its camera fills from a private trailer in the file.
     * The column is writable; other vendors have no such column and reject the update.
     */
    private fun markVivoLivePhoto(uri: Uri) {
        try {
            contentResolver.update(uri, ContentValues().apply { put("live_photo", "motionphoto00010000000000000") }, null, null)
        } catch (_: Exception) {
        }
    }

    private fun saveVideoToGallery(source: File, name: String): String? {
        if (!source.exists() || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, name)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/INF")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
            ?: return null
        resolver.openOutputStream(uri)?.use { out -> source.inputStream().use { it.copyTo(out) } }
        values.clear()
        values.put(MediaStore.Video.Media.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
        return "Movies/INF/$name"
    }

    private fun openDefaultLinkSettings(): Boolean {
        val pkg = Uri.parse("package:$packageName")
        val candidates = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                add(Intent(Settings.ACTION_APP_OPEN_BY_DEFAULT_SETTINGS, pkg))
            }
            add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg))
        }
        for (intent in candidates) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
            }
        }
        return false
    }

    private fun installApk(file: File): String {
        if (!file.exists()) return "failed"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            val settings = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return try {
                startActivity(settings)
                "permission"
            } catch (_: ActivityNotFoundException) {
                "failed"
            }
        }
        val uri = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (_: IllegalArgumentException) {
            return "failed"
        }
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            startActivity(intent)
            "started"
        } catch (_: ActivityNotFoundException) {
            "failed"
        }
    }
}