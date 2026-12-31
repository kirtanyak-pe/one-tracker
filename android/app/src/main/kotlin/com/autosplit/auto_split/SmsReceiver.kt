package com.autosplit.auto_split

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Wakes up for every incoming SMS — even when One Tracker isn't running —
 * so a new expense is saved and shown the moment it arrives.
 */
class SmsReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return
        if (parts.isEmpty()) return
        val sender = parts[0].originatingAddress ?: return
        // Banks send from names ("VM-HDFCBK"), never from phone numbers.
        if (!sender.any { it.isLetter() }) return
        val body = parts.joinToString("") { it.messageBody ?: "" }
        IncomingPayments.handle(context, IncomingPayment("sms", sender, body, parts[0].timestampMillis), goAsync())
    }
}

/** One bank SMS or payment-app notification, on its way to Dart. */
internal class IncomingPayment(
    /** "sms" or "notification". */
    val kind: String,
    /** SMS sender id, or the notifying app's package. */
    val sender: String,
    val body: String,
    val at: Long,
    /** Notification id; 0 for SMS. */
    val id: Int = 0,
)

/**
 * Hands payments to the app when it's running, otherwise to a short-lived
 * background engine. One payment often arrives as an SMS and a notification
 * within a second, so they are handled one after another: two engines saving
 * at once would lose one.
 */
internal object IncomingPayments {
    private val MOVED = Regex(
        "(?i)\\b(debited|spent|paid|sent|withdrawn|withdrawal|purchase|payment|txn|transferred|trf|dr|" +
            "credited|received|deposited|refund(ed)?|reversed|reversal|cr)\\b",
    )
    private const val TIMEOUT_MS = 25_000L

    /** Waiting and running; touched on the main thread only. */
    private val queue = ArrayDeque<Pair<IncomingPayment, BroadcastReceiver.PendingResult>>()
    private var busy = false

    fun handle(context: Context, payment: IncomingPayment, pending: BroadcastReceiver.PendingResult) {
        if (!MOVED.containsMatchIn(payment.body)) {
            pending.finish()
            return
        }
        val app = context.applicationContext
        Handler(Looper.getMainLooper()).post {
            queue.addLast(payment to pending)
            next(app)
        }
    }

    private fun next(app: Context) {
        if (busy) return
        val (payment, pending) = queue.removeFirstOrNull() ?: return
        busy = true
        var finished = false
        val done = {
            if (!finished) {
                finished = true
                pending.finish()
                busy = false
                next(app)
            }
        }

        // App already running: hand it over, it knows if you're looking at it.
        val live = MainActivity.liveEngine
        if (live != null) {
            MethodChannel(live.dartExecutor.binaryMessenger, MainActivity.CHANNEL).invokeMethod(
                "incoming",
                mapOf(
                    "kind" to payment.kind,
                    "sender" to payment.sender,
                    "body" to payment.body,
                    "at" to payment.at,
                    "id" to payment.id,
                ),
            )
            done()
            return
        }
        runInBackground(app, payment, done)
    }

    private fun runInBackground(app: Context, payment: IncomingPayment, done: () -> Unit) {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        val engine = FlutterEngine(app)
        var finished = false
        fun finish() {
            if (finished) return
            finished = true
            engine.destroy()
            done()
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, MainActivity.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Widget refresh from the background isolate.
                    "widget" -> {
                        SpendWidgetProvider.update(app, call.argument<String>("json") ?: "{}")
                        result.success(null)
                    }
                    "done" -> {
                        result.success(null)
                        finish()
                    }
                    else -> if (!SplitChannel.handle(app, call, result)) result.notImplemented()
                }
            }
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "smsMain"),
            listOf(
                payment.sender,
                payment.body,
                payment.at.toString(),
                app.resources.displayMetrics.density.toString(),
                payment.kind,
                payment.id.toString(),
            ),
        )
        Handler(Looper.getMainLooper()).postDelayed({ finish() }, TIMEOUT_MS)
    }
}

/**
 * Feeds a fake bank SMS through the same path, for testing on a real phone:
 *   adb shell am broadcast -n com.autosplit.auto_split/.TestSmsReceiver \
 *     -a com.autosplit.auto_split.TEST_SMS --es sender VM-HDFCBK --es body "Rs.450 debited…"
 * Guarded by the DUMP permission, which only the adb shell holds.
 */
class TestSmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val sender = intent.getStringExtra("sender") ?: return
        val body = intent.getStringExtra("body") ?: return
        IncomingPayments.handle(context, IncomingPayment("sms", sender, body, System.currentTimeMillis()), goAsync())
    }
}
