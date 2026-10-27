package io.github.kimcookk.rep_breath

import android.Manifest
import android.os.Build
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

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
            try {
                when (call.method) {
                    "loadSettings" -> result.success(RepAudio.loadSettings())
                    "saveSettings" -> {
                        RepAudio.saveSettings(call.arguments as Map<*, *>)
                        result.success(null)
                    }
                    "start" -> {
                        val intent = Intent(this, WorkoutService::class.java).setAction("start")
                        val values = call.arguments as Map<*, *>
                        for (key in listOf("preparation", "contraction", "release")) {
                            intent.putExtra(key, (values[key] as? Number)?.toInt())
                        }
                        intent.putExtra("contractionFirst", values["contractionFirst"] as? Boolean ?: true)
                        intent.putExtra("preview", values["preview"] as? Boolean ?: false)
                        intent.putExtra("mode", values["mode"] as? String ?: "preparation")
                        intent.putExtra("exerciseId", values["exerciseId"] as? String ?: "ex1")
                        (values["guidance"] as? String)?.let { intent.putExtra("guidance", it) }
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 10)
                        }
                        val epoch = RepAudio.requestStart { result.success(null) }
                        intent.putExtra("epoch", epoch)
                        try { startForegroundService(intent) }
                        catch (error: Exception) {
                            RepAudio.discardStartAck()
                            throw error
                        }
                    }
                    "pause" -> { RepAudio.pause(); result.success(null) }
                    "resume" -> { RepAudio.resume(); result.success(null) }
                    "stop" -> { RepAudio.stop(); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                RepAudio.fail("오디오를 시작하지 못했어요. 음성 설정을 확인해주세요.")
                result.error("audio", error.message, null)
            }
        }
    }
}
