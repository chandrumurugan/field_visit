package com.example.field_visit

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "field_visit/background_sync",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> try {
                    VisitSyncWorker.schedule(applicationContext)
                    result.success(null)
                } catch (error: IllegalStateException) {
                    result.error("schedule_failed", error.message, null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
