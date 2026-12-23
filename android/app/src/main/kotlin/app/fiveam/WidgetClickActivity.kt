package app.fiveam

import android.app.Activity
import android.widget.Toast
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/**
 * Receives taps on widget rows (no UI). A class link opens directly in the
 * browser or Zoom; any other tap opens the matching screen in Fiveam.
 */
class WidgetClickActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The circle of a plan item: mark it done (or not) without opening
        // the app.
        val doneId = intent.getStringExtra(FiveamWidgets.EXTRA_DONE_ID)
        if (!doneId.isNullOrEmpty()) {
            FiveamWidgets.toggleDone(
                this, doneId, intent.getStringExtra(FiveamWidgets.EXTRA_DONE_DAY).orEmpty()
            )
            finish()
            return
        }
        val url = intent.getStringExtra(FiveamWidgets.EXTRA_URL)?.trim().orEmpty()
        val uri = if (url.isNotEmpty()) {
            Uri.parse(if (url.contains("://")) url else "https://$url")
        } else null
        // Only web and Zoom links, never other kinds of intents.
        val scheme = uri?.scheme?.lowercase()
        val safe = scheme == "https" || scheme == "http" ||
            scheme == "zoommtg" || scheme == "zoomus"
        if (uri != null && safe) {
            try {
                startActivity(
                    Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            } catch (_: Exception) {
                // No app for the link (Zoom is not installed).
                Toast.makeText(
                    this,
                    FiveamWidgets.label(this, "widgetNoApp", R.string.widget_no_app),
                    Toast.LENGTH_SHORT
                ).show()
            }
        } else {
            val open = intent.getStringExtra(FiveamWidgets.EXTRA_OPEN) ?: FiveamWidgets.KIND_KPI
            startActivity(Intent(this, MainActivity::class.java).apply {
                putExtra(FiveamWidgets.EXTRA_OPEN, open)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            })
        }
        finish()
    }
}
