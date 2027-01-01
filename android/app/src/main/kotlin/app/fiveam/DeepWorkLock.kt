package app.fiveam

import android.annotation.SuppressLint
import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

@SuppressLint("StaticFieldLeak")
object DeepWorkLock {
    private const val TIME = "timeText"
    private const val END = "endElapsedMs"
    private const val BOOT_COUNT = "bootCount"
    private const val COLORS = "colors"
    private const val TEXTS = "texts"
    private const val APPS = "allowedApps"
    private const val MAX_ALLOWED_MS = 24L * 60L * 60L * 1000L

    private class Away(val apps: Set<String>, val isPhone: Boolean) {
        val sinceMs = SystemClock.elapsedRealtime()
        var lastApp: String? = null
    }

    private lateinit var app: Context
    private val main = Handler(Looper.getMainLooper())
    private val watcher = Handler(Looper.getMainLooper())
    private val pool = Executors.newFixedThreadPool(3)

    private var overlay: View? = null
    private var timer: TextView? = null
    private var away: Away? = null
    private var endElapsedMs = 0L
    private var timeText = "50"
    private var colors: Map<String, String> = emptyMap()
    private var texts: Map<String, String> = emptyMap()
    private var allowedApps: List<String> = emptyList()

    var active = false
        private set
    var appOnScreen = false

    val endsAtMs: Long
        get() = System.currentTimeMillis() + endElapsedMs - SystemClock.elapsedRealtime()

    fun start(
        context: Context,
        timeText: String,
        endElapsedMs: Long,
        colors: Map<String, String>,
        texts: Map<String, String>,
        allowedApps: List<String>,
    ) {
        app = context.applicationContext
        this.timeText = timeText
        this.endElapsedMs = endElapsedMs
        this.colors = colors
        this.texts = texts
        this.allowedApps = allowedApps
        away = null
        active = true
        planEnd()
        saved(app).edit()
            .putString(TIME, timeText)
            .putLong(END, endElapsedMs)
            .putInt(BOOT_COUNT, currentBootCount(app))
            .putString(COLORS, JSONObject(colors).toString())
            .putString(TEXTS, JSONObject(texts).toString())
            .putString(APPS, JSONArray(allowedApps).toString())
            .apply()
        try {
            app.startService(Intent(app, DeepWorkLockService::class.java))
        } catch (e: IllegalStateException) {
            Log.w("Fiveam", "lock works only while the app runs: ${e.javaClass.simpleName}")
        }
    }

    fun restore(context: Context): Boolean {
        if (active) return false
        val state = saved(context)
        val end = state.getLong(END, 0L)
        val nowElapsed = SystemClock.elapsedRealtime()
        val savedBoot = state.getInt(BOOT_COUNT, -1)
        val currentBoot = currentBootCount(context)
        val bootChanged = savedBoot != -1 && currentBoot != -1 && savedBoot != currentBoot
        val remaining = end - nowElapsed
        if (end <= nowElapsed || bootChanged || remaining > MAX_ALLOWED_MS) {
            state.edit().clear().apply()
            return false
        }
        app = context.applicationContext
        endElapsedMs = end
        timeText = state.getString(TIME, null) ?: timeText
        colors = readMap(state.getString(COLORS, null))
        texts = readMap(state.getString(TEXTS, null))
        allowedApps = readList(state.getString(APPS, null))
        away = null
        active = true
        planEnd()
        return true
    }

    fun stop(context: Context) {
        app = context.applicationContext
        active = false
        endElapsedMs = 0L
        away = null
        watcher.removeCallbacksAndMessages(null)
        main.removeCallbacks(end)
        hide()
        saved(app).edit().clear().apply()
        app.stopService(Intent(app, DeepWorkLockService::class.java))
    }

    fun setTimeText(value: String) {
        timeText = value
        timer?.text = value
    }

    fun appIsBack() {
        appOnScreen = true
        away = null
        watcher.removeCallbacksAndMessages(null)
        hide()
    }

    fun cover() {
        if (shouldLock()) show()
    }

    fun coverIfAppIsAway() {
        if (!appOnScreen) cover()
    }

    fun coverAfterUnlock() {
        main.postDelayed({ coverIfAppIsAway() }, 1000)
    }

    fun wording(key: String, fallback: String): String = texts[key] ?: fallback

    fun openApp(context: Context) {
        try {
            context.startActivity(
                Intent(context, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_NEW_TASK
                )
            )
        } catch (e: Exception) {
            Log.w("Fiveam", "app not brought to front: ${e.javaClass.simpleName}")
        }
    }

    private fun saved(context: Context) =
        context.getSharedPreferences("DeepWorkLockPrefs", Context.MODE_PRIVATE)

    private fun currentBootCount(context: Context): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                Settings.Global.getInt(
                    context.contentResolver,
                    Settings.Global.BOOT_COUNT,
                    -1,
                )
            } catch (_: Exception) {
                -1
            }
        } else {
            -1
        }

    private fun readMap(json: String?): Map<String, String> = try {
        val values = JSONObject(json ?: "{}")
        values.keys().asSequence().associateWith { values.getString(it) }
    } catch (_: JSONException) {
        emptyMap()
    }

    private fun readList(json: String?): List<String> = try {
        val values = JSONArray(json ?: "[]")
        List(values.length()) { values.getString(it) }
    } catch (_: JSONException) {
        emptyList()
    }

    private fun shouldLock(): Boolean {
        if (!active || stopIfOver() || away != null) return false
        val power = app.getSystemService(Context.POWER_SERVICE) as? PowerManager
        return power?.isInteractive ?: true
    }

    private fun stopIfOver(): Boolean {
        if (!active || endElapsedMs <= 0L) return false
        if (SystemClock.elapsedRealtime() < endElapsedMs) return false
        stop(app)
        return true
    }

    fun checkEnd() {
        if (!stopIfOver()) planEnd()
    }

    private val end = Runnable { checkEnd() }

    private fun planEnd() {
        main.removeCallbacks(end)
        if (!active || endElapsedMs <= 0L) return
        main.postDelayed(end, (endElapsedMs - SystemClock.elapsedRealtime()).coerceAtLeast(0L))
    }

    private val tick = object : Runnable {
        override fun run() {
            if (stopIfOver() || endElapsedMs <= 0L || overlay == null) return
            val leftMs = (endElapsedMs - SystemClock.elapsedRealtime()).coerceAtLeast(0L)
            setTimeText("${NativeLogic.lockMinutes(leftMs)} ${wording("min", "хв")}")
            NativeLogic.lockNextDelay(leftMs)?.let { main.postDelayed(this, it) }
        }
    }

    private fun startTicking() {
        main.removeCallbacks(tick)
        if (endElapsedMs > 0L) main.post(tick)
    }

    private fun hide() {
        main.removeCallbacks(tick)
        val view = overlay ?: return
        try {
            (app.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(view)
        } catch (e: Exception) {
            Log.w("Fiveam", "lock screen not hidden: ${e.javaClass.simpleName}")
        }
        overlay = null
        timer = null
    }

    private fun phoneIntent(): Intent? =
        Intent(Intent.ACTION_DIAL).takeIf { it.resolveActivity(app.packageManager) != null }

    private fun openPhone(dial: Intent) {
        val dialer = dial.resolveActivity(app.packageManager)?.packageName
        openOver(dial, Away(NativeLogic.PHONE_APPS + setOfNotNull(dialer), isPhone = true))
    }

    private fun openAllowedApp(launch: Intent) {
        if (!hasUsageAccess(app)) {
            Toast.makeText(
                app,
                wording("needUsage", "Потрібен доступ до статистики використання"),
                Toast.LENGTH_LONG
            ).show()
            return
        }
        openOver(launch, Away(allowedApps.toSet(), isPhone = false))
    }

    private fun openOver(intent: Intent, opened: Away) {
        try {
            away = opened
            app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            hide()
            watch(opened)
        } catch (e: Exception) {
            Log.w("Fiveam", "app not opened over the lock: ${e.javaClass.simpleName}")
            away = null
            cover()
        }
    }

    private fun watch(opened: Away) {
        watcher.removeCallbacksAndMessages(null)
        watcher.postDelayed(object : Runnable {
            override fun run() {
                if (stopIfOver() || !active || away !== opened) return
                val step = this
                pool.execute {
                    val watched = hasUsageAccess(app)
                    val seen = foregroundPackage()
                    watcher.post {
                        if (stopIfOver() || !active || away !== opened) return@post
                        opened.lastApp = seen ?: opened.lastApp
                        val stays = NativeLogic.staysUnlocked(
                            foreground = opened.lastApp,
                            openApps = opened.apps + app.packageName,
                            inCall = opened.isPhone && inCall(),
                            watched = watched,
                            openForMs = SystemClock.elapsedRealtime() - opened.sinceMs,
                        )
                        if (stays) {
                            watcher.postDelayed(step, 2000)
                        } else {
                            away = null
                            show()
                        }
                    }
                }
            }
        }, 1500)
    }

    private fun inCall(): Boolean {
        val audio = app.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        return audio != null && audio.mode != AudioManager.MODE_NORMAL
    }

    fun hasUsageAccess(context: Context): Boolean {
        return try {
            val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                appOps.unsafeCheckOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
            } else {
                @Suppress("DEPRECATION")
                appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
            }
            mode == AppOpsManager.MODE_ALLOWED
        } catch (_: Exception) {
            false
        }
    }

    private fun foregroundPackage(): String? {
        return try {
            val usm = app.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
            val now = System.currentTimeMillis()
            val events = usm.queryEvents(now - 6_000, now)
            val e = UsageEvents.Event()
            var last: String? = null
            while (events.hasNextEvent()) {
                events.getNextEvent(e)
                if (e.eventType == UsageEvents.Event.ACTIVITY_RESUMED) last = e.packageName
            }
            last
        } catch (_: Exception) {
            null
        }
    }

    private fun dp(v: Int): Int = (v * app.resources.displayMetrics.density).toInt()

    private fun col(key: String, fallback: String): Int = try {
        Color.parseColor(colors[key] ?: fallback)
    } catch (_: Exception) {
        Color.parseColor(fallback)
    }

    private fun font(weight: String): Typeface = try {
        Typeface.createFromAsset(app.assets, "flutter_assets/assets/fonts/Geist-$weight.ttf")
    } catch (_: Exception) {
        Typeface.SANS_SERIF
    }

    private fun pill(color: Int, radius: Int, stroke: Int? = null): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radius).toFloat()
            if (stroke != null) setStroke(dp(1), stroke)
        }

    private fun show() {
        if (!Settings.canDrawOverlays(app)) return
        if (overlay != null) {
            timer?.text = timeText
            startTicking()
            return
        }

        try {
            val wm = app.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val layoutType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }

            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                layoutType,
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                        WindowManager.LayoutParams.FLAG_FULLSCREEN,
                PixelFormat.TRANSLUCENT
            )
            params.gravity = Gravity.CENTER
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                params.layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }

            val bg = col("bg", "#0E1014")
            val text = col("text", "#ECEEF0")
            val text2 = col("text2", "#9AA2AB")
            val surface = col("surface", "#1F2327")
            val line = col("line", "#2A2F35")
            val accent = col("accent", "#6E9EFF")
            val accentFg = col("accentFg", "#0B0D10")

            val root = FrameLayout(app).apply { setBackgroundColor(bg) }

            val column = LinearLayout(app).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(dp(28), 0, dp(28), 0)
            }

            val badge = TextView(app).apply {
                this.text = wording("badge", "Глибокий фокус")
                setTextColor(accent)
                textSize = 13f
                typeface = font("Medium")
                gravity = Gravity.CENTER
                background = pill(Color.argb(36, Color.red(accent), Color.green(accent), Color.blue(accent)), 999)
                setPadding(dp(12), dp(6), dp(12), dp(6))
            }

            val timerTv = TextView(app).apply {
                this.text = timeText
                setTextColor(text)
                textSize = 72f
                typeface = font("SemiBold")
                letterSpacing = -0.03f
                gravity = Gravity.CENTER
                fontFeatureSettings = "tnum"
                setPadding(0, dp(18), 0, dp(6))
            }
            timer = timerTv

            val subtitle = TextView(app).apply {
                this.text = wording("subtitle", "Телефон заблоковано до кінця сесії.")
                setTextColor(text2)
                textSize = 15f
                typeface = font("Regular")
                gravity = Gravity.CENTER
                setLineSpacing(0f, 1.3f)
                setPadding(0, 0, 0, dp(32))
            }

            val returnBtn = TextView(app).apply {
                this.text = wording("back", "Повернутися до фокусу")
                setTextColor(accentFg)
                textSize = 15f
                typeface = font("SemiBold")
                gravity = Gravity.CENTER
                background = pill(accent, 999)
                setPadding(dp(28), dp(15), dp(28), dp(15))
                setOnClickListener {
                    openApp(app)
                    if (appOnScreen) hide()
                }
            }

            column.addView(badge, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))
            column.addView(timerTv)
            column.addView(subtitle)
            column.addView(returnBtn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))

            root.addView(column, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER))

            val phone = phoneIntent()
            if (allowedApps.isNotEmpty() || phone != null) {
                val bottom = LinearLayout(app).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER_HORIZONTAL
                    setPadding(dp(16), 0, dp(16), dp(36))
                }
                val tray = HorizontalScrollView(app).apply {
                    isHorizontalScrollBarEnabled = false
                    visibility = View.GONE
                }
                val trayRow = LinearLayout(app).apply {
                    orientation = LinearLayout.HORIZONTAL
                    background = pill(surface, 22, line)
                    setPadding(dp(10), dp(10), dp(10), dp(10))
                }
                for (pkg in allowedApps) {
                    val launch = app.packageManager.getLaunchIntentForPackage(pkg) ?: continue
                    val info = try { app.packageManager.getApplicationInfo(pkg, 0) } catch (_: Exception) { continue }
                    val cell = LinearLayout(app).apply {
                        orientation = LinearLayout.VERTICAL
                        gravity = Gravity.CENTER_HORIZONTAL
                        setPadding(dp(8), dp(4), dp(8), dp(4))
                        setOnClickListener { openAllowedApp(launch) }
                    }
                    val icon = ImageView(app)
                    try {
                        pool.execute {
                            try {
                                val d = app.packageManager.getApplicationIcon(info)
                                icon.post { icon.setImageDrawable(d) }
                            } catch (e: Exception) {
                                Log.w("Fiveam", "app icon not loaded: ${e.javaClass.simpleName}")
                            }
                        }
                    } catch (e: java.util.concurrent.RejectedExecutionException) {
                        Log.w("Fiveam", "app icons stopped with the screen: ${e.javaClass.simpleName}")
                    }
                    val label = TextView(app).apply {
                        this.text = app.packageManager.getApplicationLabel(info).toString()
                        setTextColor(text2)
                        textSize = 11f
                        typeface = font("Regular")
                        maxLines = 1
                        gravity = Gravity.CENTER
                        maxWidth = dp(64)
                        ellipsize = android.text.TextUtils.TruncateAt.END
                    }
                    cell.contentDescription = label.text
                    cell.addView(icon, LinearLayout.LayoutParams(dp(44), dp(44)))
                    cell.addView(label)
                    trayRow.addView(cell)
                }
                tray.addView(trayRow)

                val buttons = LinearLayout(app).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER
                }
                fun addButton(label: String, onTap: () -> Unit) {
                    val button = TextView(app).apply {
                        this.text = label
                        setTextColor(text2)
                        textSize = 13f
                        typeface = font("Medium")
                        gravity = Gravity.CENTER
                        background = pill(surface, 999, line)
                        minHeight = dp(48)
                        setPadding(dp(18), dp(9), dp(18), dp(9))
                        setOnClickListener { onTap() }
                    }
                    buttons.addView(button, LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                        marginStart = dp(5)
                        marginEnd = dp(5)
                    })
                }
                if (phone != null) {
                    addButton(wording("phone", "Телефон")) { openPhone(phone) }
                }
                if (allowedApps.isNotEmpty()) {
                    addButton(wording("apps", "Дозволені додатки")) {
                        tray.visibility = if (tray.visibility == View.VISIBLE) View.GONE else View.VISIBLE
                    }
                }
                bottom.addView(tray, LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                    bottomMargin = dp(12)
                })
                bottom.addView(buttons)
                root.addView(bottom, FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    Gravity.BOTTOM))
            }

            wm.addView(root, params)
            overlay = root
            startTicking()
        } catch (e: Exception) {
            Log.w("Fiveam", "lock screen not shown: ${e.javaClass.simpleName}")
        }
    }
}
