package com.autosplit.auto_split

import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "auto_spend/sms"

        /** The app's engine while it's running; IncomingPayments hands messages to it. */
        @Volatile
        var liveEngine: FlutterEngine? = null
    }

    private val backup = BackupFiles(this)

    /** The payment whose notification was tapped, until Dart asks for it. */
    private var openPayment: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Reopening from Recents repeats the old intent: that isn't a new tap.
        val fromRecents = intent.flags and android.content.Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !fromRecents) {
            openPayment = intent.getStringExtra(SplitNotifications.EXTRA_TXN)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        openPayment = intent.getStringExtra(SplitNotifications.EXTRA_TXN) ?: return
        liveEngine?.let { MethodChannel(it.dartExecutor.binaryMessenger, CHANNEL).invokeMethod("openPayment", null) }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (!backup.onActivityResult(requestCode, resultCode, data)) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (liveEngine === flutterEngine) liveEngine = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        liveEngine = flutterEngine
        // The Splitwise API key (removed in 1.4) lived in these; make sure none is left.
        deleteSharedPreferences("FlutterSecureStorage")
        deleteSharedPreferences("FlutterSecureStorageConfiguration")
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "inbox" -> {
                        val since = (call.argument<Number>("since") ?: 0).toLong()
                        val limit = call.argument<Int>("limit") ?: 3000
                        // Off the UI thread: a big inbox can take a moment.
                        Thread {
                            try {
                                val rows = readInbox(since, limit)
                                runOnUiThread { result.success(rows) }
                            } catch (e: SecurityException) {
                                runOnUiThread { result.error("permission", e.message, null) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("read_failed", e.message, null) }
                            }
                        }.start()
                    }
                    "deviceClass" -> {
                        // For lite mode on low-end phones.
                        val am = getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
                        val mem = android.app.ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
                        result.success(
                            mapOf(
                                "lowRam" to am.isLowRamDevice,
                                "totalMemMb" to (mem.totalMem / (1024 * 1024)).toInt(),
                                "cores" to Runtime.getRuntime().availableProcessors(),
                            ),
                        )
                    }
                    "smsPermissions" -> {
                        fun has(p: String) = checkSelfPermission(p) == android.content.pm.PackageManager.PERMISSION_GRANTED
                        result.success(
                            mapOf(
                                "read" to has(android.Manifest.permission.READ_SMS),
                                "receive" to has(android.Manifest.permission.RECEIVE_SMS),
                            ),
                        )
                    }
                    "pinWidget" -> {
                        // Shows the launcher's own "Add widget?" confirmation.
                        val manager = android.appwidget.AppWidgetManager.getInstance(this)
                        val supported = android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O &&
                            manager.isRequestPinAppWidgetSupported
                        if (supported) {
                            manager.requestPinAppWidget(
                                android.content.ComponentName(this, SpendWidgetProvider::class.java), null, null,
                            )
                        }
                        result.success(supported)
                    }
                    "takeOpenPayment" -> {
                        result.success(openPayment)
                        openPayment = null
                    }
                    "appVersion" -> result.success(
                        packageManager.getPackageInfo(packageName, 0).versionName ?: "",
                    )
                    "backupSave", "backupPick" -> backup.handle(call, result)
                    "lockAvailable" -> result.success(
                        (getSystemService(KEYGUARD_SERVICE) as android.app.KeyguardManager).isDeviceSecure,
                    )
                    "unlock" -> unlock(result)
                    "widget" -> {
                        SpendWidgetProvider.update(this, call.argument<String>("json") ?: "{}")
                        result.success(null)
                    }
                    else -> if (!SplitChannel.handle(this, call, result)) result.notImplemented()
                }
            }
    }

    /**
     * The system's own unlock sheet: fingerprint (or face), with the phone's
     * PIN / pattern / password as the fallback. True once it succeeds.
     */
    private fun unlock(result: MethodChannel.Result) {
        val sdk = android.os.Build.VERSION.SDK_INT
        if (sdk < android.os.Build.VERSION_CODES.R) {
            result.success(true) // App lock needs Android 11+; older phones open as before.
            return
        }
        var replied = false
        fun reply(ok: Boolean) {
            if (!replied) {
                replied = true
                result.success(ok)
            }
        }
        val auth = android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG or
            android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
        val prompt = android.hardware.biometrics.BiometricPrompt.Builder(this)
            .setTitle("Unlock One Tracker")
            .setAllowedAuthenticators(auth)
            .build()
        try {
            prompt.authenticate(
                android.os.CancellationSignal(),
                mainExecutor,
                object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(r: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?) =
                        reply(true)

                    override fun onAuthenticationError(code: Int, msg: CharSequence?) = reply(false)
                },
            )
        } catch (e: Exception) {
            // The system can't show the sheet at all: open rather than lock
            // you out of your own data.
            reply(true)
        }
    }

    /** SMS from alphanumeric senders (banks, "VM-HDFCBK") newer than [since]. */
    private fun readInbox(since: Long, limit: Int): List<Map<String, Any?>> {
        val rows = mutableListOf<Map<String, Any?>>()
        contentResolver.query(
            Uri.parse("content://sms/inbox"),
            arrayOf("_id", "address", "body", "date"),
            "date > ?",
            arrayOf(since.toString()),
            "date DESC",
        )?.use { c ->
            val id = c.getColumnIndexOrThrow("_id")
            val address = c.getColumnIndexOrThrow("address")
            val body = c.getColumnIndexOrThrow("body")
            val date = c.getColumnIndexOrThrow("date")
            while (c.moveToNext() && rows.size < limit) {
                val sender = c.getString(address) ?: continue
                // Personal numbers can't be bank alerts; skip them unread.
                if (!sender.any { it.isLetter() }) continue
                rows.add(
                    mapOf(
                        "id" to c.getLong(id).toString(),
                        "sender" to sender,
                        "body" to c.getString(body),
                        "date" to c.getLong(date),
                    )
                )
            }
        }
        return rows
    }
}
