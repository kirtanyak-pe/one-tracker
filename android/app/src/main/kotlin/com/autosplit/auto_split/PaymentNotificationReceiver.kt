package com.autosplit.auto_split

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Payment-app notifications while One Tracker is closed. The listener service
 * (notification_listener_service) broadcasts each notification to this app only,
 * but its plugin hears it just while the app is running; this hears it always.
 * With the app running it does nothing: the plugin's own stream has it.
 */
class PaymentNotificationReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION || MainActivity.liveEngine != null) return
        if (intent.getBooleanExtra("connection_event", false)) return
        if (intent.getBooleanExtra("is_removed", false) || intent.getBooleanExtra("is_ongoing", false)) return
        val source = intent.getStringExtra("package_name") ?: return
        if (source == context.packageName || source in OWN) return
        val title = intent.getStringExtra("title") ?: ""
        val text = intent.getStringExtra("message") ?: ""
        val body = "$title\n$text"
        // Most notifications are not about money: drop them before starting anything.
        if (!AMOUNT.containsMatchIn(body)) return
        IncomingPayments.handle(
            context,
            IncomingPayment(
                kind = "notification",
                sender = source,
                body = body,
                at = intent.getLongExtra("notification_time", System.currentTimeMillis()),
                id = intent.getIntExtra("notification_id", 0),
            ),
            goAsync(),
        )
    }

    private companion object {
        const val ACTION = "slayer.notification.listener.service.intent"
        val OWN = setOf("com.autosplit.auto_split", "zero.one.two.tracker")
        val AMOUNT = Regex("(?i)(?:₹|\\brs\\.?|\\binr)\\s*[0-9]")
    }
}
