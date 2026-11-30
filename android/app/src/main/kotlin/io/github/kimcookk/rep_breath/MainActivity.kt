package io.github.kimcookk.rep_breath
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
                    WorkoutController.start(applicationContext, args)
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
