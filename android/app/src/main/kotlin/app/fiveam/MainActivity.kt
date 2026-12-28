package app.fiveam

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import java.io.ByteArrayOutputStream
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import android.os.Process
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.dailytracker/deep_work"
    private var isDeepWorkLocked = false
    private var currentRemainingText = "50"
    private var overlayView: View? = null
    private var timerTextView: TextView? = null

    private var lockEndMs: Long = 0L
    private val lockTicker = Handler(Looper.getMainLooper())
    private val lockTick = object : Runnable {
        override fun run() {
            if (expireLockIfDue()) return
            if (lockEndMs <= 0L || overlayView == null) return
            val leftMs = (lockEndMs - SystemClock.elapsedRealtime()).coerceAtLeast(0L)
            val minutes = NativeLogic.lockMinutes(leftMs)
            currentRemainingText = "$minutes ${txt("min", "хв")}"
            timerTextView?.text = currentRemainingText
            NativeLogic.lockNextDelay(leftMs)?.let { lockTicker.postDelayed(this, it) }
        }
    }

    private fun expireLockIfDue(): Boolean {
        if (!isDeepWorkLocked || lockEndMs <= 0L) return false
        if (SystemClock.elapsedRealtime() < lockEndMs) return false
        isDeepWorkLocked = false
        lockEndMs = 0L
        allowedAppOpen = false
        watcher.removeCallbacksAndMessages(null)
        lockTicker.removeCallbacks(lockTick)
        removeSystemOverlayLock()
        return true
    }

    private fun startLockTicker() {
        lockTicker.removeCallbacks(lockTick)
        if (lockEndMs > 0L) lockTicker.post(lockTick)
    }

    private var lockColors: Map<String, String> = emptyMap()
    private var lockTexts: Map<String, String> = emptyMap()
    private var allowedApps: List<String> = emptyList()
    private var allowedAppOpen = false
    private val watcher = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "checkBatteryUnrestricted" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    } else {
                        result.success(true)
                    }
                }
                "openBatterySettings" -> {
                    try {
                        startActivity(
                            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:$packageName")
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(true)
                        } catch (e2: Exception) {
                            result.success(false)
                        }
                    }
                }
                "setLaunchDark" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        try {
                            val dark = call.argument<Boolean>("dark")
                            splashScreen.setSplashScreenTheme(
                                when (dark) {
                                    true -> R.style.LaunchThemeDark
                                    false -> R.style.LaunchThemeLight
                                    null -> 0
                                }
                            )
                        } catch (e: Exception) {
                            Log.w("Fiveam", "start screen theme not set: ${e.javaClass.simpleName}")
                        }
                    }
                    result.success(null)
                }
                "openNotificationSettings" -> {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        } else {
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName")
                            )
                        }
                        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "checkOverlayPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        result.success(Settings.canDrawOverlays(this))
                    } else {
                        result.success(true)
                    }
                }
                "requestOverlayPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        try {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName")
                            )
                            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(true)
                    }
                }
                "checkUsageStatsPermission" -> result.success(hasUsageAccess())
                "requestUsageStatsPermission" -> {
                    try {
                        val intent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
                        intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "elapsedRealtime" -> result.success(SystemClock.elapsedRealtime())
                "bringToFront" -> {
                    bringMainActivityToFront()
                    result.success(true)
                }
                "startLockOverlay" -> {
                    isDeepWorkLocked = true
                    allowedAppOpen = false
                    val timeStr = call.argument<String>("timeStr") ?: "50"
                    currentRemainingText = timeStr
                    val endEpochMs = call.argument<Number>("endEpochMs")?.toLong() ?: 0L
                    lockEndMs = if (endEpochMs <= 0L) 0L else
                        SystemClock.elapsedRealtime() + endEpochMs - System.currentTimeMillis()
                    lockColors = call.argument<Map<String, String>>("colors") ?: emptyMap()
                    lockTexts = call.argument<Map<String, String>>("texts") ?: emptyMap()
                    allowedApps = call.argument<List<String>>("allowedApps") ?: emptyList()
                    result.success(true)
                }
                "setAppIcon" -> {
                    val name = call.argument<String>("name") ?: "dark"
                    result.success(setLauncherIcon(name))
                }
                "getAppIcon" -> result.success(currentLauncherIcon())
                "listApps" -> runInPool(result, emptyList<Any>()) { launchableApps() }
                "appIcon" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    runInPool(result, null) { appIconBytes(pkg) }
                }
                "updateLockOverlay" -> {
                    val timeStr = call.argument<String>("timeStr") ?: currentRemainingText
                    currentRemainingText = timeStr
                    runOnUiThread {
                        timerTextView?.text = currentRemainingText
                    }
                    result.success(true)
                }
                "showLockOverlayNow" -> {
                    val timeStr = call.argument<String>("timeStr") ?: currentRemainingText
                    currentRemainingText = timeStr
                    if (!isActivityResumed && shouldLock()) {
                        showSystemOverlayLock()
                    }
                    result.success(true)
                }
                "stopLockOverlay" -> {
                    lockEndMs = 0L
                    lockTicker.removeCallbacks(lockTick)
                    isDeepWorkLocked = false
                    allowedAppOpen = false
                    watcher.removeCallbacksAndMessages(null)
                    removeSystemOverlayLock()
                    result.success(true)
                }
                "pruneStaleAndroidAlarms" -> {
                    result.success(pruneStaleAndroidAlarms())
                }
                else -> result.notImplemented()
            }
        }

        val WIDGET_CHANNEL = "com.dailytracker/widget"
        val widgetChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIDGET_CHANNEL)
        widgetChannelRef = widgetChannel
        widgetChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasWidgets" -> {
                    val mgr = android.appwidget.AppWidgetManager.getInstance(this)
                    val hasKpi = mgr.getAppWidgetIds(
                        android.content.ComponentName(this, ScheduleWidgetProvider::class.java)
                    ).isNotEmpty()
                    val hasPlan = mgr.getAppWidgetIds(
                        android.content.ComponentName(this, PlanWidgetProvider::class.java)
                    ).isNotEmpty()
                    result.success(hasKpi || hasPlan)
                }
                "updateWidgetData" -> {
                    try {
                        val e = FiveamWidgets.prefs(this).edit()
                        for (k in listOf("kpiJson", "planJson", "kpiEmpty", "planEmpty",
                                "stale", "kpiTitle", "planTitle",
                                "kpiLecture", "kpiLab", "kpiPractice",
                                "widgetOpenLink", "widgetMarkDone", "widgetMarkUndone",
                                "widgetNoApp")) {
                            call.argument<String>(k)?.let { e.putString(k, it) }
                        }
                        call.argument<Int>("dayStartMinutes")?.let { e.putInt("dayStartMinutes", it) }
                        e.apply()
                        FiveamWidgets.refreshAll(this)
                        result.success(true)
                    } catch (ex: Exception) {
                        result.error("UPDATE_ERROR", ex.message, null)
                    }
                }
                "peekPendingDone" -> {
                    result.success(
                        FiveamWidgets.prefs(this).getString("pendingDone", null) ?: "[]")
                }
                "clearPendingDone" -> {
                    try {
                        val p = FiveamWidgets.prefs(this)
                        val rest = NativeLogic.clearPendingDone(
                            p.getString("pendingDone", null),
                            call.argument<Int>("count") ?: 0
                        )
                        if (rest == null) {
                            p.edit().remove("pendingDone").apply()
                        } else {
                            p.edit().putString("pendingDone", rest).apply()
                        }
                        result.success(true)
                    } catch (ex: Exception) {
                        result.error("CLEAR_ERROR", ex.message, null)
                    }
                }
                "takeLaunchTarget" -> {
                    result.success(pendingWidgetTarget)
                    pendingWidgetTarget = null
                }
                else -> result.notImplemented()
            }
        }
        pendingWidgetTarget = widgetTarget(intent)
    }

    private var pendingWidgetTarget: String? = null
    private var widgetChannelRef: MethodChannel? = null

    private fun widgetTarget(i: Intent?): String? {
        val t = i?.getStringExtra(FiveamWidgets.EXTRA_OPEN)
        i?.removeExtra(FiveamWidgets.EXTRA_OPEN)
        return if (t == FiveamWidgets.KIND_KPI || t == FiveamWidgets.KIND_PLAN) t else null
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val t = widgetTarget(intent) ?: return
        pendingWidgetTarget = t
        val ch = widgetChannelRef ?: return
        ch.invokeMethod("openTarget", t, object : MethodChannel.Result {
            override fun success(r: Any?) {
                if (pendingWidgetTarget == t) pendingWidgetTarget = null
            }
            override fun error(code: String, msg: String?, details: Any?) {}
            override fun notImplemented() {}
        })
    }

    private var isActivityResumed = false

    private fun bringMainActivityToFront() {
        try {
            val intent = Intent(this, MainActivity::class.java)
            intent.flags = Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_NEW_TASK
            startActivity(intent)
        } catch (e: Exception) {
            Log.w("Fiveam", "app not brought to front: ${e.javaClass.simpleName}")
        }
    }

    private fun pruneStaleAndroidAlarms(): Int {
        return try {
            val prefs = getSharedPreferences(
                "dev.fluttercommunity.plus.android_alarm_manager_plugin",
                Context.MODE_PRIVATE
            )
            val idsKey = "persistent_alarm_ids"
            val existing = prefs.getStringSet(idsKey, null) ?: return 0
            val cutoff = System.currentTimeMillis() - 86_400_000L
            val kept = HashSet<String>()
            val editor = prefs.edit()
            var removed = 0
            for (idStr in existing) {
                val idInt = idStr.toIntOrNull()
                val raw = prefs.getString(idStr, null)
                var drop = false
                if (idInt != null && idInt < 1700000000 && raw != null) {
                    try {
                        val json = org.json.JSONObject(raw)
                        val periodic = json.optBoolean("periodic", false)
                        val startMillis = json.optLong("startMillis", -1L)
                        if (!periodic && startMillis > 0L && startMillis < cutoff) {
                            drop = true
                        }
                    } catch (e: Exception) {
                        Log.w("Fiveam", "saved alarm not readable: ${e.javaClass.simpleName}")
                    }
                }
                if (drop) {
                    editor.remove(idStr)
                    removed++
                } else {
                    kept.add(idStr)
                }
            }
            if (removed > 0) {
                editor.putStringSet(idsKey, kept)
                editor.apply()
            }
            removed
        } catch (e: Exception) {
            Log.w("Fiveam", "old alarms not cleaned: ${e.javaClass.simpleName}")
            0
        }
    }

    private fun shouldLock(): Boolean {
        if (expireLockIfDue()) return false
        if (!isDeepWorkLocked || allowedAppOpen) return false
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        return pm?.isInteractive ?: true
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (shouldLock()) showSystemOverlayLock()
    }

    override fun onPause() {
        super.onPause()
        isActivityResumed = false
    }

    override fun onStop() {
        super.onStop()
        if (!isFinishing && shouldLock()) showSystemOverlayLock()
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        allowedAppOpen = false
        watcher.removeCallbacksAndMessages(null)
        removeSystemOverlayLock()
    }

    private fun runInPool(result: MethodChannel.Result, fallback: Any?, work: () -> Any?) {
        if (iconPool.isShutdown) {
            result.success(fallback)
            return
        }
        try {
            iconPool.execute {
                val value = try { work() } catch (_: Exception) { fallback }
                runOnUiThread {
                    if (!isDestroyed && !isFinishing) result.success(value)
                }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            result.success(fallback)
        }
    }

    private fun currentLauncherIcon(): String {
        val pm = packageManager
        for ((name, alias) in listOf("light" to "IconLight", "accent" to "IconAccent")) {
            val state = pm.getComponentEnabledSetting(
                android.content.ComponentName(this, "$packageName.$alias")
            )
            if (state == android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                return name
            }
        }
        return "dark"
    }

    private fun setLauncherIcon(name: String): Boolean {
        val aliases = NativeLogic.LAUNCHER_ALIASES
        val target = NativeLogic.launcherAlias(name) ?: return false
        val pm = packageManager
        fun component(alias: String) =
            android.content.ComponentName(this, "$packageName.$alias")
        return try {
            pm.setComponentEnabledSetting(
                component(target),
                android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                android.content.pm.PackageManager.DONT_KILL_APP
            )
            for ((_, alias) in aliases) {
                if (alias == target) continue
                pm.setComponentEnabledSetting(
                    component(alias),
                    android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    android.content.pm.PackageManager.DONT_KILL_APP
                )
            }
            pm.getComponentEnabledSetting(component(target)) ==
                android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        } catch (_: Exception) {
            false
        }
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun col(key: String, fallback: String): Int = try {
        Color.parseColor(lockColors[key] ?: fallback)
    } catch (_: Exception) {
        Color.parseColor(fallback)
    }

    private fun txt(key: String, fallback: String): String = lockTexts[key] ?: fallback

    private fun font(weight: String): Typeface = try {
        Typeface.createFromAsset(assets, "flutter_assets/assets/fonts/Geist-$weight.ttf")
    } catch (_: Exception) {
        Typeface.SANS_SERIF
    }

    private fun pill(color: Int, radius: Int, stroke: Int? = null): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radius).toFloat()
            if (stroke != null) setStroke(dp(1), stroke)
        }

    private fun showSystemOverlayLock() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(this)) {
            return
        }
        if (overlayView != null) {
            timerTextView?.text = currentRemainingText
            startLockTicker()
            return
        }

        try {
            val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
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

            val root = FrameLayout(this).apply { setBackgroundColor(bg) }

            val column = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(dp(28), 0, dp(28), 0)
            }

            val badge = TextView(this).apply {
                this.text = txt("badge", "Глибокий фокус")
                setTextColor(accent)
                textSize = 13f
                typeface = font("Medium")
                gravity = Gravity.CENTER
                background = pill(Color.argb(36, Color.red(accent), Color.green(accent), Color.blue(accent)), 999)
                setPadding(dp(12), dp(6), dp(12), dp(6))
            }

            val timerTv = TextView(this).apply {
                this.text = currentRemainingText
                setTextColor(text)
                textSize = 72f
                typeface = font("SemiBold")
                letterSpacing = -0.03f
                gravity = Gravity.CENTER
                fontFeatureSettings = "tnum"
                setPadding(0, dp(18), 0, dp(6))
            }
            timerTextView = timerTv

            val subtitle = TextView(this).apply {
                this.text = txt("subtitle", "Телефон заблоковано до кінця сесії.")
                setTextColor(text2)
                textSize = 15f
                typeface = font("Regular")
                gravity = Gravity.CENTER
                setLineSpacing(0f, 1.3f)
                setPadding(0, 0, 0, dp(32))
            }

            val returnBtn = TextView(this).apply {
                this.text = txt("back", "Повернутися до фокусу")
                setTextColor(accentFg)
                textSize = 15f
                typeface = font("SemiBold")
                gravity = Gravity.CENTER
                background = pill(accent, 999)
                setPadding(dp(28), dp(15), dp(28), dp(15))
                setOnClickListener {
                    removeSystemOverlayLock()
                    bringMainActivityToFront()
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

            if (allowedApps.isNotEmpty()) {
                val bottom = LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER_HORIZONTAL
                    setPadding(dp(16), 0, dp(16), dp(36))
                }
                val tray = HorizontalScrollView(this).apply {
                    isHorizontalScrollBarEnabled = false
                    visibility = View.GONE
                }
                val trayRow = LinearLayout(this).apply {
                    orientation = LinearLayout.HORIZONTAL
                    background = pill(surface, 22, line)
                    setPadding(dp(10), dp(10), dp(10), dp(10))
                }
                for (pkg in allowedApps) {
                    val launch = packageManager.getLaunchIntentForPackage(pkg) ?: continue
                    val info = try { packageManager.getApplicationInfo(pkg, 0) } catch (_: Exception) { continue }
                    val cell = LinearLayout(this).apply {
                        orientation = LinearLayout.VERTICAL
                        gravity = Gravity.CENTER_HORIZONTAL
                        setPadding(dp(8), dp(4), dp(8), dp(4))
                        setOnClickListener { openAllowedApp(pkg, launch) }
                    }
                    val icon = ImageView(this)
                    try {
                        iconPool.execute {
                            try {
                                val d = packageManager.getApplicationIcon(info)
                                icon.post { icon.setImageDrawable(d) }
                            } catch (e: Exception) {
                                Log.w("Fiveam", "app icon not loaded: ${e.javaClass.simpleName}")
                            }
                        }
                    } catch (e: java.util.concurrent.RejectedExecutionException) {
                        Log.w("Fiveam", "app icons stopped with the screen: ${e.javaClass.simpleName}")
                    }
                    val label = TextView(this).apply {
                        this.text = packageManager.getApplicationLabel(info).toString()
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

                val appsBtn = TextView(this).apply {
                    this.text = txt("apps", "Дозволені додатки")
                    setTextColor(text2)
                    textSize = 13f
                    typeface = font("Medium")
                    gravity = Gravity.CENTER
                    background = pill(surface, 999, line)
                    setPadding(dp(16), dp(9), dp(16), dp(9))
                    setOnClickListener {
                        tray.visibility = if (tray.visibility == View.VISIBLE) View.GONE else View.VISIBLE
                    }
                }
                bottom.addView(tray, LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                    bottomMargin = dp(12)
                })
                bottom.addView(appsBtn)
                root.addView(bottom, FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    Gravity.BOTTOM))
            }

            wm.addView(root, params)
            overlayView = root
            startLockTicker()
        } catch (e: Exception) {
            Log.w("Fiveam", "lock screen not shown: ${e.javaClass.simpleName}")
        }
    }

    private fun openAllowedApp(pkg: String, launch: Intent) {
        if (!hasUsageAccess()) {
            android.widget.Toast.makeText(
                this,
                txt("needUsage", "Потрібен доступ до статистики використання"),
                android.widget.Toast.LENGTH_LONG
            ).show()
            return
        }
        try {
            allowedAppOpen = true
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(launch)
            removeSystemOverlayLock()
            watchForeground()
        } catch (_: Exception) {
            allowedAppOpen = false
            if (shouldLock()) showSystemOverlayLock()
        }
    }

    private fun hasUsageAccess(): Boolean {
        return try {
            val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                appOps.unsafeCheckOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
            } else {
                @Suppress("DEPRECATION")
                appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
            }
            mode == AppOpsManager.MODE_ALLOWED
        } catch (_: Exception) {
            false
        }
    }

    private val watchPool = java.util.concurrent.Executors.newSingleThreadExecutor()

    private fun watchForeground() {
        watcher.removeCallbacksAndMessages(null)
        watcher.postDelayed(object : Runnable {
            override fun run() {
                if (expireLockIfDue()) return
                if (!isDeepWorkLocked || !allowedAppOpen) return
                if (isActivityResumed) {
                    allowedAppOpen = false
                    return
                }
                val step = this
                if (watchPool.isShutdown) return
                try {
                    watchPool.execute {
                        val fg = foregroundPackage()
                        watcher.post {
                            if (expireLockIfDue()) return@post
                            if (!isDeepWorkLocked || !allowedAppOpen) return@post
                            if (fg != null && fg != packageName && fg !in allowedApps) {
                                allowedAppOpen = false
                                showSystemOverlayLock()
                            } else {
                                watcher.postDelayed(step, 2000)
                            }
                        }
                    }
                } catch (e: java.util.concurrent.RejectedExecutionException) {
                    Log.w("Fiveam", "app watcher stopped with the screen: ${e.javaClass.simpleName}")
                }
            }
        }, 1500)
    }

    private fun foregroundPackage(): String? {
        return try {
            val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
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

    private fun launchableApps(): List<Map<String, Any>> {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        @Suppress("DEPRECATION")
        val list = pm.queryIntentActivities(intent, 0)
        val seen = HashSet<String>()
        val out = ArrayList<Map<String, Any>>()
        for (ri in list) {
            val pkg = ri.activityInfo.packageName
            if (pkg == packageName || !seen.add(pkg)) continue
            out.add(mapOf("package" to pkg, "label" to ri.loadLabel(pm).toString()))
        }
        out.sortBy { (it["label"] as String).lowercase() }
        return out
    }

    private val iconPool = java.util.concurrent.Executors.newFixedThreadPool(3)

    private fun appIconBytes(pkg: String): ByteArray = try {
        val d = packageManager.getApplicationIcon(pkg)
        val bmp = Bitmap.createBitmap(72, 72, Bitmap.Config.ARGB_8888)
        try {
            val c = Canvas(bmp)
            d.setBounds(0, 0, 72, 72)
            d.draw(c)
            val bos = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.PNG, 100, bos)
            bos.toByteArray()
        } finally {
            bmp.recycle()
        }
    } catch (_: Exception) {
        ByteArray(0)
    }

    override fun onDestroy() {
        watcher.removeCallbacksAndMessages(null)
        watchPool.shutdownNow()
        lockTicker.removeCallbacks(lockTick)
        overlayView?.let { view ->
            try {
                val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
                wm.removeView(view)
            } catch (e: Exception) {
                Log.w("Fiveam", "lock screen not removed: ${e.javaClass.simpleName}")
            }
        }
        overlayView = null
        timerTextView = null
        widgetChannelRef = null
        iconPool.shutdownNow()
        super.onDestroy()
    }

    private fun removeSystemOverlayLock() {
        lockTicker.removeCallbacks(lockTick)
        runOnUiThread {
            val view = overlayView ?: return@runOnUiThread
            try {
                val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
                wm.removeView(view)
            } catch (e: Exception) {
                Log.w("Fiveam", "lock screen not hidden: ${e.javaClass.simpleName}")
            }
            overlayView = null
            timerTextView = null
        }
    }
}
