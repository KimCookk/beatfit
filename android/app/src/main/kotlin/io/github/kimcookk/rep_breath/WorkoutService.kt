package io.github.kimcookk.rep_breath

import android.app.*
import android.content.*
import android.media.*
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.*
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.util.Locale

class WorkoutService : Service() {
    private var latestStartId = 0
    private var ownedEpoch = -1
    fun finishRequest() {
        if (stopSelfResult(latestStartId)) stopForeground(STOP_FOREGROUND_REMOVE)
    }
    override fun onCreate() {
        super.onCreate()
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel("workout", "운동 소리 안내", NotificationManager.IMPORTANCE_LOW)
        )
        RepAudio.attach(applicationContext)
        RepAudio.service = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        latestStartId = startId
        RepAudio.service = this
        ownedEpoch = RepAudio.commandEpoch
        // Establish foreground status before speech initialization or audio preparation.
        startForeground(24, notification())
        when (intent?.action) {
            "start" -> {
                if (intent.getIntExtra("epoch", -1) == RepAudio.commandEpoch) RepAudio.start(intent)
                else finishRequest()
            }
            "pause" -> RepAudio.pause()
            "resume" -> RepAudio.resume()
            "stop" -> RepAudio.stop()
        }
        return START_NOT_STICKY
    }

    fun notification(): Notification {
        fun action(name: String): PendingIntent = PendingIntent.getService(
            this, name.hashCode(), Intent(this, WorkoutService::class.java).setAction(name),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val paused = RepAudio.status == "paused"
        return Notification.Builder(this, "workout")
            .setSmallIcon(R.drawable.ic_stat_breath)
            .setContentTitle("Rep Breath")
            .setContentText(if (paused) "일시정지 · 재개하면 이어서 진행해요" else "호흡에 맞춰 움직여보세요")
            .setContentIntent(open)
            .setOnlyAlertOnce(true)
            .setOngoing(!paused)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(Notification.Action.Builder(null, if (paused) "재개" else "일시정지",
                action(if (paused) "resume" else "pause")).build())
            .addAction(Notification.Action.Builder(null, "정지", action("stop")).build())
            .setStyle(Notification.MediaStyle().setMediaSession(RepAudio.mediaSession?.sessionToken)
                .setShowActionsInCompactView(0, 1))
            .build()
    }

    fun refresh() { getSystemService(NotificationManager::class.java).notify(24, notification()) }
    override fun onBind(intent: Intent?) = null
    override fun onTaskRemoved(rootIntent: Intent?) { RepAudio.stop() }
    override fun onDestroy() {
        if (RepAudio.service === this) {
            RepAudio.service = null
            if (ownedEpoch == RepAudio.commandEpoch) RepAudio.stop()
        }
        super.onDestroy()
    }
}

/** Playback belongs to the foreground service, independent of Flutter frames. */
object RepAudio {
    private lateinit var context: Context
    private val handler = Handler(Looper.getMainLooper())
    var events: EventChannel.EventSink? = null
    var service: WorkoutService? = null
    var mediaSession: MediaSession? = null
    var status = "idle"
        private set
    private var preview = false
    private var error: String? = null
    private var settings = mapOf<String, Any>()
    private var speech: TextToSpeech? = null
    private var voiceReady = false
    private var voiceFailed = false
    private var pendingStart: (() -> Unit)? = null
    private var player: MediaPlayer? = null
    private val assetFiles = mutableMapOf<String, File>()
    private var focus: AudioFocusRequest? = null
    private var wakeLock: PowerManager.WakeLock? = null
    var commandEpoch = 0
        private set
    private var startAck: (() -> Unit)? = null
    private var generation = 0
    private var remaining = 0
    private var hasCountdown = false
    private var phaseSeconds = 0.0
    // Remembers the phase interrupted by pause so resume can restore it exactly.
    private var pausedInPreparation = false
    private var pausedRemaining = 0
    private var phase = 0
    private var number = 1
    private var totalCount = 0
    private var cycleCounted = false
    private var currentPhase = ""
    private var messageId = 0
    // Short silent pause inserted ONLY after the reminder-mode guidance utterance and before
    // the preparation countdown, so the guidance → "3,2,1" transition doesn't feel rushed.
    // Reminder mode only; preparation-mode timing is unaffected. Tunable here. Kept in sync
    // with the iOS guidanceGapSeconds for parity.
    private const val GUIDANCE_GAP_MS = 1000L
    // Reminder-mode guidance stage. `guidance` is set only in start() and cleared
    // in speakGuidance() before its completion fires, so resume() always sees null.
    private var guidance: String? = null
    private var guidanceToken = 0
    private var guidanceCompletion: (() -> Unit)? = null
    private var guidanceUtteranceId: String? = null
    private val audioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()

    fun attach(appContext: Context) {
        if (::context.isInitialized) return
        context = appContext.applicationContext
        mediaSession = MediaSession(context, "Rep Breath").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() { resume() }
                override fun onPause() { pause() }
                override fun onStop() { stop() }
            }, handler)
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) { pause() }
        }
        context.registerReceiver(receiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            Context.RECEIVER_NOT_EXPORTED)
        initializeSpeech()
    }

    private fun initializeSpeech() {
        speech?.shutdown()
        voiceReady = false
        voiceFailed = false
        speech = TextToSpeech(context) { result ->
            handler.post {
                val tts = speech
                voiceReady = result == TextToSpeech.SUCCESS && tts != null &&
                    tts.setLanguage(Locale.US) >= TextToSpeech.LANG_AVAILABLE
                voiceFailed = !voiceReady
                tts?.setAudioAttributes(audioAttributes)
                tts?.setSpeechRate(1.1f)
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(id: String?) {}
                    override fun onDone(id: String?) {
                        handler.post {
                            if (id == guidanceUtteranceId && generation == guidanceToken &&
                                currentPhase == "guidance") {
                                // Success path does not pass through stopAudio, so restore
                                // en-US here before the following English numbers speak.
                                speech?.setLanguage(Locale.US)
                                val completion = guidanceCompletion
                                val token = guidanceToken
                                guidanceCompletion = null
                                guidanceUtteranceId = null
                                // Insert the short silent gap before the preparation
                                // countdown. A pause during the gap bumps `generation`, so
                                // the delayed block no-ops and resume uses the standard 3s
                                // countdown — consistent with the mid-guidance pause rule.
                                handler.postDelayed({
                                    if (generation == token && status == "preparing" &&
                                        currentPhase == "guidance") {
                                        completion?.invoke()
                                    }
                                }, GUIDANCE_GAP_MS)
                            }
                        }
                    }
                    @Deprecated("Android callback")
                    override fun onError(id: String?) {
                        handler.post {
                            if (id == guidanceUtteranceId && generation == guidanceToken &&
                                currentPhase == "guidance") {
                                // Locale.US restore happens in stopAudio (fail → stop → stopAudio).
                                fail("기기 설정에서 한국어 음성 데이터를 확인해주세요.")
                            } else if (status == "running" || status == "preparing") {
                                fail("영어 음성을 재생하지 못했어요. 기기의 음성 데이터를 확인해주세요.")
                            }
                        }
                    }
                })
                val action = pendingStart
                pendingStart = null
                if (voiceReady) action?.invoke()
                else if (action != null) fail("기기 설정에서 영어 텍스트 음성 변환 데이터를 설치해주세요.")
            }
        }
    }

    // 내부 소비용: SharedPreferences → ...Half 키(반초). start()/playPhase()가 사용.
    private fun storedSettings(): MutableMap<String, Any> {
        val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
        return mutableMapOf(
            "preparation" to prefs.getInt("preparation", 5).coerceIn(0, 30),
            "contractionHalf" to prefs.getInt("contractionHalf", 2).coerceIn(2, 10),
            "releaseHalf" to prefs.getInt("releaseHalf", 6).coerceIn(2, 16),
            "contractionFirst" to prefs.getBoolean("contractionFirst", true))
    }

    // 채널 반환용: wire 키(contraction/release), 값=반초. Dart fromMap이 읽음.
    // mode/exerciseId는 storedSettings(timing 전용)를 거치지 않고 prefs에서 직접 읽음.
    fun loadSettings(): Map<String, Any> {
        val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
        val s = storedSettings()
        return mapOf("preparation" to s["preparation"]!!,
            "contraction" to s["contractionHalf"]!!,
            "release" to s["releaseHalf"]!!,
            "contractionFirst" to s["contractionFirst"]!!,
            "mode" to (prefs.getString("mode", "preparation") ?: "preparation"),
            "exerciseId" to (prefs.getString("exerciseId", "ex1") ?: "ex1"))
    }

    fun saveSettings(values: Map<*, *>) {
        val edit = context.getSharedPreferences("settings", Context.MODE_PRIVATE).edit()
        edit.putInt("preparation", ((values["preparation"] as? Number)?.toInt() ?: 5).coerceIn(0, 30))
        edit.putInt("contractionHalf", ((values["contraction"] as? Number)?.toInt() ?: 2).coerceIn(2, 10))
        edit.putInt("releaseHalf", ((values["release"] as? Number)?.toInt() ?: 6).coerceIn(2, 16))
        edit.putBoolean("contractionFirst", values["contractionFirst"] as? Boolean ?: true)
        edit.putString("mode", values["mode"] as? String ?: "preparation")
        edit.putString("exerciseId", values["exerciseId"] as? String ?: "ex1")
        check(edit.commit()) { "Could not save settings" }
    }

    fun requestStart(acknowledge: () -> Unit): Int {
        generation++
        stopAudio()
        commandEpoch++
        startAck?.invoke()
        startAck = acknowledge
        return commandEpoch
    }

    fun discardStartAck() { startAck = null }

    fun start(intent: Intent) {
        stopAudio()
        generation++
        val values = storedSettings()   // ...Half 키(반초). MutableMap — 아래에서 덮어씀.
        for (key in listOf("preparation", "contraction", "release")) {
            if (intent.hasExtra(key)) {
                val storeKey = when (key) {
                    "contraction" -> "contractionHalf"
                    "release" -> "releaseHalf"
                    else -> key
                }
                val fallback = (values[storeKey] as? Number)?.toInt() ?: 0
                values[storeKey] = intent.getIntExtra(key, fallback)
            }
        }
        values["contractionFirst"] = intent.getBooleanExtra("contractionFirst", true)
        settings = values
        preview = intent.getBooleanExtra("preview", false)
        val mode = intent.getStringExtra("mode") ?: "preparation"
        val phrase = intent.getStringExtra("guidance")
        guidance = if (mode == "reminder" && !preview && !phrase.isNullOrEmpty()) phrase else null
        number = 1
        totalCount = 0
        cycleCounted = false
        phase = 0
        error = null
        startAck?.invoke()
        startAck = null
        beginWhenVoiceReady(if (preview) 0 else (settings["preparation"] as Int))
    }

    private fun beginWhenVoiceReady(seconds: Int) {
        status = "preparing"
        emit()
        val token = generation
        val action = {
            if (token == generation && status == "preparing" && activate()) {
                val phrase = guidance
                if (phrase == null) {
                    prepare(seconds)
                } else {
                    val ko = speech?.isLanguageAvailable(Locale.KOREAN)
                        ?: TextToSpeech.LANG_NOT_SUPPORTED
                    if (ko < TextToSpeech.LANG_AVAILABLE) {
                        fail("기기 설정에서 한국어 음성 데이터를 설치해주세요.")
                    } else {
                        speakGuidance(phrase) { prepare(seconds) }
                    }
                }
            }
        }
        if (voiceReady) action()
        else {
            pendingStart = action
            if (voiceFailed) initializeSpeech()
        }
    }

    private fun speakGuidance(phrase: String, then: () -> Unit) {
        currentPhase = "guidance"
        status = "preparing"
        remaining = 0
        phaseSeconds = 0.0
        emit()
        guidanceToken = generation
        guidanceCompletion = then
        val utteranceId = "guidance-${messageId++}"
        guidanceUtteranceId = utteranceId
        guidance = null // Cleared before completion can fire → resume skips guidance.
        speech?.setLanguage(Locale.KOREAN)
        val args = Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1f) }
        if (speech?.speak(phrase, TextToSpeech.QUEUE_FLUSH, args, utteranceId) == TextToSpeech.ERROR) {
            fail("안내 음성을 재생하지 못했어요. 기기의 한국어 음성 데이터를 확인해주세요.")
        }
    }

    private fun activate(): Boolean {
        val manager = context.getSystemService(AudioManager::class.java)
        focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(audioAttributes)
            .setOnAudioFocusChangeListener({ value ->
                if (value < 0) pause() // Never resume automatically after interruptions.
            }, handler).build()
        if (manager.requestAudioFocus(focus!!) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            fail("다른 오디오가 끝난 뒤 다시 시작해주세요.")
            return false
        }
        wakeLock = context.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rep_breath:playback").apply { acquire() }
        mediaSession?.isActive = true
        return true
    }

    private fun prepare(seconds: Int) {
        hasCountdown = seconds > 0
        remaining = seconds
        currentPhase = "preparation"
        status = "preparing"
        phaseSeconds = 0.0                 // [R3]
        emit()
        tick()
    }

    private fun tick() {
        if (remaining <= 0) {
            if (hasCountdown) {
                currentPhase = "starting"
                remaining = 1
                speech?.stop()
                emit()
                val gap = try { audioAsset("start_gap") } catch (_: Exception) {
                    fail("시작 소리를 준비하지 못했어요. 앱을 다시 설치해주세요."); return
                }
                // Audio completion also works when the screen is locked.
                playWave(gap) {
                    remaining = 0
                    status = "running"
                    playPhase()
                }
            } else {
                status = "running"
                playPhase()
            }
            return
        }
        emit()
        speak(remaining.toString(), 0.8f)
        val file = try {
            audioAsset(if (remaining == 1) "preparation_start" else "preparation_tick")
        } catch (_: Exception) {
            fail("준비 소리를 찾지 못했어요. 앱을 다시 설치해주세요."); return
        }
        playWave(file) { remaining--; tick() }
    }

    private fun playPhase() {
        val contraction = (phase == 0) == (settings["contractionFirst"] == true)
        currentPhase = if (contraction) "contraction" else "release"
        if (contraction) {
            if (!cycleCounted) { totalCount++; cycleCounted = true }
            speak(listOf("one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten")[number - 1], 1f)
        }
        val half = settings[if (contraction) "contractionHalf" else "releaseHalf"] as Int
        phaseSeconds = half / 2.0              // [R3]
        emit()
        val name = "${if (contraction) "contraction" else "release"}_$half"
        val file = try { audioAsset(name) } catch (_: Exception) {
            fail("안내 소리를 찾지 못했어요. 앱을 다시 설치해주세요."); return
        }
        playWave(file) {
            if (phase == 0) { phase = 1; playPhase() }
            else if (preview) stop()
            else { number = number % 10 + 1; phase = 0; cycleCounted = false; playPhase() }
        }
    }

    private fun audioAsset(name: String): File = assetFiles.getOrPut(name) {
        val file = File(context.cacheDir, "recorded_$name.wav")
        // Always refresh once per process, so an app update cannot reuse old recordings.
        context.assets.open("flutter_assets/assets/audio/rendered/$name.wav").use { input ->
            file.outputStream().use { output -> input.copyTo(output) }
        }
        file
    }

    private fun speak(text: String, volume: Float) {
        val args = Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, volume) }
        val result = speech?.speak(text, TextToSpeech.QUEUE_FLUSH, args, "rep-${messageId++}")
        if (result == TextToSpeech.ERROR) fail("영어 음성을 재생하지 못했어요. 기기의 음성 설정을 확인해주세요.")
    }

    private fun playWave(file: File, done: () -> Unit) {
        if (status != "preparing" && status != "running") return
        player?.release()
        val token = generation
        try {
            player = MediaPlayer().apply {
                setAudioAttributes(audioAttributes)
                setDataSource(file.absolutePath)
                setOnCompletionListener {
                    if (generation == token && status != "paused") done()
                }
                setOnErrorListener { _, _, _ ->
                    fail("소리를 재생하지 못했어요. 다시 시작해주세요."); true
                }
                prepare()
                start()
            }
        } catch (_: Exception) { fail("소리를 준비하지 못했어요. 다시 시작해주세요.") }
    }

    fun pause() {
        if (status != "running" && status != "preparing") return
        generation++
        pendingStart = null
        // Preserve the preparation countdown's remaining seconds so resume continues
        // from where it stopped instead of restarting at a fixed value.
        pausedInPreparation = currentPhase == "preparation" && remaining > 0
        pausedRemaining = remaining
        stopAudio()
        phase = 0 // Replay the same numbered cycle, including the selected first phase.
        status = "paused"
        emit()
    }

    fun resume() {
        if (status != "paused") return
        generation++
        // Preparation resumes from its saved remaining seconds; a mid-exercise pause
        // prefixes a fixed 3-second preparation countdown before replaying the same
        // numbered cycle so the user can re-settle their breath.
        beginWhenVoiceReady(if (pausedInPreparation) pausedRemaining else 3)
    }

    fun stop() {
        commandEpoch++
        startAck?.invoke()
        startAck = null
        generation++
        pendingStart = null
        stopAudio()
        status = "idle"
        error = null
        preview = false
        emit()
        service?.finishRequest()
    }

    private fun stopAudio() {
        player?.release(); player = null
        speech?.stop()
        // Restore en-US on every stop/pause/fail path so number utterances are always
        // English even when a mid-guidance pause invalidates the guidance token.
        speech?.setLanguage(Locale.US)
        guidance = null
        guidanceCompletion = null
        guidanceUtteranceId = null
        if (wakeLock?.isHeld == true) wakeLock?.release()
        wakeLock = null
        focus?.let { context.getSystemService(AudioManager::class.java).abandonAudioFocusRequest(it) }
        focus = null
        mediaSession?.isActive = false
    }

    fun fail(message: String) {
        stop()
        status = "error"
        error = message
        emit()
    }

    fun emit() {
        events?.success(mapOf("status" to status, "preview" to preview, "message" to error,
            "count" to totalCount, "phase" to currentPhase, "remaining" to remaining,
            "phaseSeconds" to phaseSeconds))   // [R3]
        val playback = if (status == "paused") PlaybackState.STATE_PAUSED
            else if (status == "running" || status == "preparing") PlaybackState.STATE_PLAYING
            else PlaybackState.STATE_STOPPED
        mediaSession?.setPlaybackState(PlaybackState.Builder()
            .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_STOP)
            .setState(playback, 0L, if (playback == PlaybackState.STATE_PLAYING) 1f else 0f).build())
        service?.refresh()
    }

}
