package app.fiveam

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import dev.fluttercommunity.plus.androidalarmmanager.AlarmBroadcastReceiver

/** The phone's time zone changed: Dart moves the reminders to their clock time. */
class TimeZoneReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_TIMEZONE_CHANGED) return
        val handle = context
            .getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getLong("flutter.tz_callback_handle", 0L)
        if (handle == 0L) return
        // The alarm plugin runs a Dart function by its handle.
        try {
            context.sendBroadcast(
                Intent(context, AlarmBroadcastReceiver::class.java)
                    .putExtra("id", 0)
                    .putExtra("callbackHandle", handle)
            )
        } catch (e: Exception) {
            // The app plans the reminders again when it opens.
            Log.w("Fiveam", "time zone not handled: ${e.javaClass.simpleName}")
        }
    }
}
