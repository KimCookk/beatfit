package io.github.kimcookk.rep_breath
import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.github.kimcookk.rep_breath.host.EngineHost
import io.github.kimcookk.rep_breath.host.WorkoutController

/**
 * Channel plumbing only. Every control call returns immediately; the process-singleton [EngineHost]
 * runs the engine on its own thread, so a recreated Activity just re-registers against the same host.
 */
class MainActivity : FlutterActivity() {
    private var sink: EventChannel.EventSink? = null

    private companion object {
        /** Process-wide, so a start waiting on the permission dialog survives an Activity recreation. */
        @Volatile var pendingStart: Map<String, Any?>? = null
        const val REQ_NOTIFICATIONS = 4001
        const val PREFS = "rep_breath_runtime"
        const val KEY_ASKED = "notificationPermissionAsked"
    }

    /**
     * POST_NOTIFICATIONS is requested once, right before the first start (Android 13+). Whatever the answer
     * (including a denial or the dialog never being shown), the session starts: it never depends on the grant.
     */
    private fun startSession(args: Map<String, Any?>) {
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val needsAsk = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !prefs.getBoolean(KEY_ASKED, false)
        if (!needsAsk) {
            WorkoutController.start(applicationContext, args)
            return
        }
        prefs.edit().putBoolean(KEY_ASKED, true).apply()
        pendingStart = args
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_NOTIFICATIONS) return
        val args = pendingStart ?: return
        pendingStart = null
        WorkoutController.start(applicationContext, args)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EngineHost.attach(applicationContext)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, "rep_breath/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events
                EngineHost.attachSink(events) // re-emits the current snapshot
            }
            override fun onCancel(arguments: Any?) {
                EngineHost.detachSink(sink)
                sink = null
            }
        })
        MethodChannel(messenger, "rep_breath/control").setMethodCallHandler { call, result ->
            when (call.method) {
                "loadSettings" -> result.success(EngineHost.settings.load())
                "saveSettings" -> {
                    val values = call.arguments as? Map<*, *>
                    EngineHost.settings.save(
                        values?.entries?.filter { it.key is String }?.associate { it.key as String to it.value } ?: emptyMap())
                    result.success(null)
                }
                "start" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                    startSession(args)
                    result.success(null)
                }
                "pause" -> { EngineHost.pause(); result.success(null) }
                "resume" -> { EngineHost.resume(); result.success(null) }
                "stop" -> { EngineHost.stop(); result.success(null) }
                "requestSnapshot" -> { EngineHost.requestSnapshot(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        EngineHost.detachSink(sink)
        sink = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
