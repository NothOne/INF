package app.inf.flutter

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.provider.Settings
import com.sina.weibo.WeiboApplication
import com.sina.weibo.WeiboSpoofContext
import com.sina.weibo.utils.NetCheckUtils

/**
 * Lazy wrapper over the bundled `libwbutil.so` for Weibo client login (`api.weibo.cn/2/account/login`)
 * and 6-hour `gsid` cookie renewal.
 *
 * Uses [WeiboSpoofContext] so the unmodified native library sees `com.sina.weibo` and its official
 * signature digest when deriving `s`, `i`, and `cum`. Fails gracefully (returning null / `supported=false`)
 * on non-arm64 devices or emulators where the native library cannot load.
 */
object WeiboClientSign {

    const val FROM = "10B6395010"
    private const val I_INPUT = "000000000000000"

    @Volatile
    private var initialized = false
    private var spoofContext: Context? = null
    private var app: WeiboApplication? = null

    @Synchronized
    private fun ensureInit(context: Context): Boolean {
        if (initialized) return app != null
        initialized = true
        val ctx = runCatching { WeiboSpoofContext(context) }.getOrNull() ?: return false
        val wbApp = runCatching {
            WeiboApplication.create(ctx).also { it.init(FROM) }
        }.getOrNull() ?: return false
        spoofContext = ctx
        app = wbApp
        return true
    }

    fun isSupported(context: Context): Boolean = ensureInit(context)

    fun sign(context: Context, info: String): String? {
        if (!ensureInit(context) || info.isEmpty()) return null
        return runCatching { app?.newCalculateS(info) }.getOrNull()?.ifBlank { null }
    }

    fun iValue(context: Context): String? {
        if (!ensureInit(context)) return null
        return runCatching { app?.getIValue(I_INPUT) }.getOrNull()?.ifBlank { null }
    }

    fun cum(context: Context, unsignedPath: String): String? {
        if (!ensureInit(context) || unsignedPath.isEmpty()) return null
        val ctx = spoofContext ?: context
        return runCatching { NetCheckUtils.getParam(ctx, unsignedPath) }.getOrNull()?.ifBlank { null }
    }

    fun deviceInfo(context: Context): Map<String, Any> {
        val dm = context.resources.displayMetrics
        val androidId = runCatching {
            Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID)
        }.getOrNull().orEmpty()
        val networkType = runCatching {
            val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val caps = manager.getNetworkCapabilities(manager.activeNetwork)
            when {
                caps == null -> "none"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "4g"
                else -> "none"
            }
        }.getOrDefault("none")
        val abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty().ifBlank { "arm64-v8a" }
        return mapOf(
            "supported" to isSupported(context),
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "brand" to Build.BRAND,
            "release" to Build.VERSION.RELEASE,
            "androidId" to androidId,
            "networkType" to networkType,
            "width" to dm.widthPixels,
            "height" to dm.heightPixels,
            "abi" to abi,
        )
    }
}
