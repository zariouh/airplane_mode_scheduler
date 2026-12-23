package com.airplane.scheduler

import android.Manifest
import android.app.UiModeManager
import android.content.pm.PackageManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

class MainActivity : FlutterActivity() {
    private var notificationRequest: MethodChannel.Result? = null
    override fun onStart() {
        super.onStart()
        SchedulerRuntime.get(this).visible(true)
    }

    override fun onStop() {
        SchedulerRuntime.get(this).visible(false)
        super.onStop()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val scheduler = SchedulerRuntime.get(this)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, "com.airplane.scheduler/dialog-ime-frames")
            .setStreamHandler(DialogImeFrames { window.decorView })
        MethodChannel(messenger, "com.airplane.scheduler/setup", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                val store = LaunchSetupStore(applicationContext)
                if (call.method == "readSetupStage") {
                    result.success(mapOf("stage" to store.stage().wire))
                } else if (call.method == "saveSetupStage") {
                    val stage = LaunchStage.entries.first { it.wire == call.argument<String>("stage") }
                    store.save(stage)
                    result.success(emptyMap<String, String>())
                } else result.notImplemented()
            } catch (_: Exception) {
                result.error("setup_storage_unavailable", "Setup preferences could not be saved or loaded", null)
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.airplane.scheduler/updates")
            .setStreamHandler(object : EventChannel.StreamHandler {
                private var registeredListener: ((Map<String, Any?>) -> Unit)? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    registeredListener = events::success
                    scheduler.listener = registeredListener
                }

                override fun onCancel(arguments: Any?) {
                    if (scheduler.listener === registeredListener) scheduler.listener = null
                    registeredListener = null
                }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.airplane.scheduler/scheduler")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "appVersion" -> {
                        @Suppress("DEPRECATION")
                        val installed = packageManager.getPackageInfo(packageName, 0)
                        result.success(mapOf("version" to installed.versionName))
                    }
                    "assistantSettings" -> open(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS, null, result)
                    "nightOpen" -> {
                        val launch = if (Night.trustIssue(this) == null) packageManager.getLaunchIntentForPackage(Night.MANAGER) else null
                        if (launch != null) open(Intent.ACTION_MAIN, null, result, launch)
                        else result.error("unavailable", "Check the Nightzuku installation.", null)
                    }
                    "releaseNotes", "repository", "reportProblem" -> {
                        val page = when (call.method) {
                            "releaseNotes" -> "/releases"
                            "reportProblem" -> "/issues/new"
                            else -> ""
                        }
                        open(Intent.ACTION_VIEW, Uri.parse("https://github.com/zariouh/airplane_mode_scheduler$page"), result)
                    }
                    "nightDownload" -> open(Intent.ACTION_VIEW,
                        Uri.parse("https://github.com/kerneldroid/Nightzuku/releases/tag/v13.7.1-r67-hotfix"), result)
                    "nightPermission" -> {
                        val prefs = getSharedPreferences("native_scheduler", MODE_PRIVATE)
                        if (Switching.selected(prefs) != Switching.NIGHT || Night.status(this) != "permission") {
                            result.error("unavailable", "Start Nightzuku first.", null)
                        } else runCatching {
                            rikka.shizuku.Shizuku.requestPermission(42)
                            result.success(null)
                        }.onFailure { result.error("unavailable", "Check Nightzuku access.", null) }
                    }
                    "airplaneSettings" -> open(Settings.ACTION_AIRPLANE_MODE_SETTINGS, null, result)
                    "exactAlarmSettings" -> if (Build.VERSION.SDK_INT >= 31) {
                        open(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName"), result)
                    } else result.success(null)
                    "notificationSettings" -> if (Build.VERSION.SDK_INT >= 26) {
                        open(Settings.ACTION_APP_NOTIFICATION_SETTINGS, null, result,
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                    } else open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"), result)
                    "notificationSessionSettings" -> openNotificationChannel(NoticeChannel.SESSION, result)
                    "notificationUpdateSettings" -> openNotificationChannel(NoticeChannel.UPDATES, result)
                    "notificationProblemSettings" -> openNotificationChannel(NoticeChannel.PROBLEMS, result)
                    "observerBatterySettings" -> {
                        val settings = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                        try {
                            startActivity(settings)
                            result.success(null)
                        } catch (_: RuntimeException) {
                            open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"), result)
                        }
                    }
                    "requestNotifications" -> requestNotifications(result)
                    "requestSetupNotifications" -> requestNotifications(result, onceDuringSetup = true)
                    "syncAppearanceBrightness" -> {
                        if (Build.VERSION.SDK_INT >= 31) {
                            val night = when (call.arguments) {
                                "dark" -> UiModeManager.MODE_NIGHT_YES
                                "light" -> UiModeManager.MODE_NIGHT_NO
                                else -> UiModeManager.MODE_NIGHT_AUTO
                            }
                            val applied = getSharedPreferences("launch_setup", MODE_PRIVATE)
                            if (applied.getInt("nativeNight", -1) != night) {
                                runCatching {
                                    getSystemService(UiModeManager::class.java)?.setApplicationNightMode(night)
                                    applied.edit().putInt("nativeNight", night).apply()
                                }
                            }
                        }
                        result.success(null)
                    }
                    else -> scheduler.call(call.method, call.arguments as? Map<*, *> ?: emptyMap<String, Any>()) {
                        result.success(it)
                    }
                }
            }
    }

    private fun openNotificationChannel(channel: NoticeChannel, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= 26) {
            try {
                ScheduleNotifications.ensureChannel(applicationContext, channel)
                startActivity(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName).putExtra(Settings.EXTRA_CHANNEL_ID, channel.id))
                result.success(null)
                return
            } catch (_: RuntimeException) {
                open(Settings.ACTION_APP_NOTIFICATION_SETTINGS, null, result,
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                return
            }
        }
        open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"), result)
    }

    private fun requestNotifications(result: MethodChannel.Result, onceDuringSetup: Boolean = false) {
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            result.success(null)
            return
        }
        if (notificationRequest != null) {
            result.error("permission_pending", "Android is already checking notification access", null)
            return
        }
        if (onceDuringSetup && !LaunchSetupStore(applicationContext).claimNotificationPrompt()) {
            result.success(null)
            return
        }
        notificationRequest = result
        try {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_REQUEST)
        } catch (_: Exception) {
            notificationRequest = null
            result.error("permission_unavailable", "Android could not request notifications", null)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATIONS_REQUEST) {
            notificationRequest?.success(null)
            notificationRequest = null
        }
    }

    private fun open(action: String, data: Uri?, result: MethodChannel.Result, intent: Intent = Intent(action, data)) {
        try {
            startActivity(intent)
            result.success(null)
        } catch (_: Exception) {
            result.error("settings_unavailable", "Android could not open this settings page", null)
        }
    }
    private companion object {
        const val NOTIFICATIONS_REQUEST = 1003
    }
}
