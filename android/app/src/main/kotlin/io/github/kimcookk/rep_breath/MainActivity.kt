package io.github.kimcookk.rep_breath

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Android is kept compiling only (NFR-11). The control channel is wired straight
 * to the [RepAudio] stub — no foreground service, permissions, or start-arg
 * plumbing — because `start` only ever emits a terminal `unsupported` snapshot.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        RepAudio.attach(applicationContext)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, "rep_breath/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                RepAudio.events = events
                RepAudio.emit()
            }
            override fun onCancel(arguments: Any?) { RepAudio.events = null }
        })
        MethodChannel(messenger, "rep_breath/control").setMethodCallHandler { call, result ->
            when (call.method) {
                "loadSettings" -> result.success(RepAudio.loadSettings())
                "saveSettings" -> {
                    RepAudio.saveSettings(call.arguments as Map<*, *>)
                    result.success(null)
                }
                "start" -> { RepAudio.start(); result.success(null) }
                "pause" -> { RepAudio.pause(); result.success(null) }
                "resume" -> { RepAudio.resume(); result.success(null) }
                "stop" -> { RepAudio.stop(); result.success(null) }
                "requestSnapshot" -> { RepAudio.emit(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }
}
