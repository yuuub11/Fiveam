package app.fiveam

import android.graphics.Bitmap
import android.graphics.Canvas
import java.io.ByteArrayOutputStream
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.dailytracker/deep_work"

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
                "checkUsageStatsPermission" -> result.success(DeepWorkLock.hasUsageAccess(this))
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
                    DeepWorkLock.openApp(this)
                    result.success(true)
                }
                "startLockOverlay" -> {
                    val endEpochMs = call.argument<Number>("endEpochMs")?.toLong() ?: 0L
                    DeepWorkLock.start(
                        this,
                        timeText = call.argument<String>("timeStr") ?: "50",
                        endElapsedMs = if (endEpochMs <= 0L) 0L else
                            SystemClock.elapsedRealtime() + endEpochMs - System.currentTimeMillis(),
                        colors = call.argument<Map<String, String>>("colors") ?: emptyMap(),
                        texts = call.argument<Map<String, String>>("texts") ?: emptyMap(),
                        allowedApps = call.argument<List<String>>("allowedApps") ?: emptyList(),
                    )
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
                    call.argument<String>("timeStr")?.let(DeepWorkLock::setTimeText)
                    result.success(true)
                }
                "showLockOverlayNow" -> {
                    call.argument<String>("timeStr")?.let(DeepWorkLock::setTimeText)
                    DeepWorkLock.coverIfAppIsAway()
                    result.success(true)
                }
                "stopLockOverlay" -> {
                    DeepWorkLock.stop(this)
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
                        val saved = FiveamWidgets.prefs(this)
                        val e = saved.edit()
                        for (k in listOf("kpiJson", "planJson", "kpiEmpty", "planEmpty",
                                "stale", "kpiTitle", "planTitle",
                                "kpiLecture", "kpiLab", "kpiPractice",
                                "widgetOpenLink", "widgetMarkDone", "planAllDone",
                                "widgetNoApp")) {
                            call.argument<String>(k)?.let { e.putString(k, it) }
                        }
                        call.argument<String>("planJson")?.let {
                            e.putString("planJson", NativeLogic.applyPendingDone(
                                it, saved.getString("pendingDone", null)))
                        }
                        call.argument<Int>("dayStartMinutes")?.let { e.putInt("dayStartMinutes", it) }
                        e.apply()
                        FiveamWidgets.refreshAll(this)
                        result.success(true)
                    } catch (ex: Exception) {
                        result.error("UPDATE_ERROR", ex.message, null)
                    }
                }
                "clearWidgetData" -> {
                    FiveamWidgets.prefs(this).edit()
                        .remove("kpiJson")
                        .remove("planJson")
                        .remove("pendingDone")
                        .commit()
                    FiveamWidgets.refreshAll(this)
                    result.success(true)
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
                val alarmKey = NativeLogic.savedAlarmKey(idStr)
                val raw = prefs.getString(alarmKey, null)
                if (idInt != null && idInt < 1700000000 && NativeLogic.isPastAlarm(raw, cutoff)) {
                    editor.remove(alarmKey)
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

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        DeepWorkLock.cover()
    }

    override fun onPause() {
        super.onPause()
        DeepWorkLock.appOnScreen = false
    }

    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) DeepWorkLock.coverIfAppIsAway()
    }

    override fun onResume() {
        super.onResume()
        DeepWorkLock.appIsBack()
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
        widgetChannelRef = null
        iconPool.shutdownNow()
        super.onDestroy()
    }
}
