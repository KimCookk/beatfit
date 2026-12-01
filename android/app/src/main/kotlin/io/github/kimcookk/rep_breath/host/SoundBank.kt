package io.github.kimcookk.rep_breath.host

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.SoundPool
import io.flutter.FlutterInjector
import io.github.kimcookk.rep_breath.engine.BreathingCue
import io.github.kimcookk.rep_breath.engine.CuePlayer
import io.github.kimcookk.rep_breath.engine.TickPlayer
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Tick and breathing-cue playback for one session. SoundPool (USAGE_MEDIA) loads the four rendered WAVs
 * through the Flutter asset lookup + `AssetManager.openFd`; a clip whose `openFd` throws (compressed asset)
 * or whose load reports a non-zero status falls back to PCM in memory played through an AudioTrack
 * (MODE_STATIC). Engine-thread confined: create, call and [release] on the engine thread (SoundPool's load
 * listener then also runs on it).
 */
class SoundBank(private val context: Context) : TickPlayer, CuePlayer {
    private val attrs = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()
    private var pool: SoundPool? = SoundPool.Builder().setMaxStreams(6).setAudioAttributes(attrs).build()
    private val sampleIds = HashMap<String, Int>() // name -> sample id
    private val nameBySample = HashMap<Int, String>()
    private val ready = HashSet<String>() // loaded in SoundPool with status 0
    private val tracks = HashMap<String, AudioTrack>() // fallback clips
    private val streams = ArrayList<Int>()

    init {
        pool?.setOnLoadCompleteListener { _, sampleId, status ->
            val name = nameBySample[sampleId]
            RepLog.d { "soundpool loaded name=$name sampleId=$sampleId status=$status" }
            if (name == null) return@setOnLoadCompleteListener
            if (status == 0) ready.add(name) else loadFallback(name, "soundpool status=$status")
        }
        for (name in SoundKeyMap.allNames) load(name)
    }

    /** True once every clip is playable (SoundPool status 0, or an AudioTrack fallback). */
    val allLoaded: Boolean get() = SoundKeyMap.allNames.all { it in ready || tracks.containsKey(it) }

    private fun lookupKey(name: String): String =
        try {
            FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(SoundKeyMap.assetPath(name))
        } catch (t: Throwable) {
            RepLog.w { "soundpool flutter lookup failed name=$name: $t; using raw asset path" }
            "flutter_assets/" + SoundKeyMap.assetPath(name)
        }

    private fun load(name: String) {
        val key = lookupKey(name)
        try {
            context.assets.openFd(key).use { afd ->
                val id = pool?.load(afd, 1) ?: return
                sampleIds[name] = id
                nameBySample[id] = name
                RepLog.d { "soundpool load name=$name path=openFd key=$key sampleId=$id" }
            }
        } catch (e: IOException) {
            loadFallback(name, "openFd failed: $e")
        }
    }

    private fun loadFallback(name: String, reason: String) {
        if (tracks.containsKey(name)) return
        try {
            val bytes = context.assets.open(lookupKey(name)).use { it.readBytes() }
            val wav = WavPcm.parse(bytes) ?: throw IOException("unsupported wav")
            val channelMask = if (wav.channels == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
            val track = AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(wav.sampleRate)
                        .setChannelMask(channelMask)
                        .build())
                .setTransferMode(AudioTrack.MODE_STATIC)
                .setBufferSizeInBytes(wav.pcm.size)
                .build()
            track.write(wav.pcm, 0, wav.pcm.size)
            tracks[name] = track
            RepLog.d { "soundpool load name=$name path=audiotrack-fallback reason=$reason bytes=${wav.pcm.size}" }
        } catch (t: Throwable) {
            RepLog.e(t) { "soundpool fallback failed name=$name" } // non-fatal: this clip stays silent
        }
    }

    override fun tick(source: String) {
        val name = SoundKeyMap.tickName(source) ?: return
        play(name)
    }

    override fun fire(cue: BreathingCue) {
        val name = SoundKeyMap.cueName(cue) ?: return
        play(name)
    }

    private fun play(name: String) {
        val p = pool ?: return
        if (name in ready) {
            val id = sampleIds[name] ?: return
            val stream = p.play(id, 1f, 1f, 1, 0, 1f)
            if (stream != 0) {
                streams.add(stream)
                if (streams.size > 16) streams.removeAt(0)
            }
            RepLog.d { "soundpool play name=$name stream=$stream" }
            return
        }
        val track = tracks[name]
        if (track != null) {
            try {
                track.stop()
                track.reloadStaticData()
                track.play()
                RepLog.d { "soundpool play name=$name via=audiotrack" }
            } catch (t: Throwable) {
                RepLog.w { "soundpool audiotrack play failed name=$name: $t" }
            }
            return
        }
        RepLog.w { "soundpool play skipped name=$name (not loaded)" }
    }

    /** Stops every playing stream; the pool stays usable (pause/resume). */
    override fun stopAll() {
        pool?.let { p -> streams.forEach { p.stop(it) } }
        streams.clear()
        tracks.values.forEach { runCatching { it.stop() } }
    }

    fun release() {
        stopAll()
        tracks.values.forEach { runCatching { it.release() } }
        tracks.clear()
        pool?.release()
        pool = null
        ready.clear()
        RepLog.d { "soundpool released" }
    }
}

/** Minimal RIFF/WAVE PCM16 parser (finds the `fmt ` and `data` chunks). */
object WavPcm {
    class Clip(val sampleRate: Int, val channels: Int, val pcm: ByteArray)

    fun parse(bytes: ByteArray): Clip? {
        if (bytes.size < 12) return null
        val b = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        if (String(bytes, 0, 4, Charsets.US_ASCII) != "RIFF" || String(bytes, 8, 4, Charsets.US_ASCII) != "WAVE") return null
        var pos = 12
        var rate = 0
        var channels = 0
        var bits = 0
        while (pos + 8 <= bytes.size) {
            val id = String(bytes, pos, 4, Charsets.US_ASCII)
            val size = b.getInt(pos + 4)
            val body = pos + 8
            if (size < 0) return null
            if (id == "fmt " && body + 16 <= bytes.size) {
                channels = b.getShort(body + 2).toInt()
                rate = b.getInt(body + 4)
                bits = b.getShort(body + 14).toInt()
            } else if (id == "data") {
                if (rate <= 0 || channels !in 1..2 || bits != 16) return null
                val end = minOf(bytes.size, body + size)
                return Clip(rate, channels, bytes.copyOfRange(body, end))
            }
            pos = body + size + (size and 1)
        }
        return null
    }
}
