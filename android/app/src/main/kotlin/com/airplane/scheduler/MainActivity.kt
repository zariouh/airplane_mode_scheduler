package com.airplane.scheduler

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
                    "airplaneSettings" -> open(Settings.ACTION_AIRPLANE_MODE_SETTINGS, null, result)
                    "exactAlarmSettings" -> if (Build.VERSION.SDK_INT >= 31) {
                        open(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName"), result)
                    } else result.success(null)
                    "notificationSettings" -> {
                        if (Build.VERSION.SDK_INT >= 26) {
                            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            startActivity(intent)
                            result.success(null)
                        } else open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"), result)
                    }
                    "requestNotifications" -> {
                        if (Build.VERSION.SDK_INT >= 33) {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_REQUEST)
                        }
                        result.success(null)
                    }
                    else -> scheduler.call(call.method, call.arguments as? Map<*, *> ?: emptyMap<String, Any>()) {
                        result.success(it)
                    }
                }
            }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATIONS_REQUEST) {
            val scheduler = SchedulerRuntime.get(this)
            scheduler.call("snapshot", emptyMap<String, Any>()) {
                if ("schedules" in it) scheduler.listener?.invoke(it)
            }
        }
    }

    private fun open(action: String, data: Uri?, result: MethodChannel.Result) {
        try {
            startActivity(Intent(action, data))
            result.success(null)
        } catch (_: Exception) {
            result.error("settings_unavailable", "Android could not open this settings page", null)
        }
    }
    private companion object {
        const val NOTIFICATIONS_REQUEST = 1003
    }
}
