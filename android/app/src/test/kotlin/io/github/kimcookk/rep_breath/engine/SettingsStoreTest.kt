package io.github.kimcookk.rep_breath.engine

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class SettingsStoreTest {
    private class FakeStorage(var stored: String? = null, var writeOk: Boolean = true) : SettingsStorage {
        var writes = 0
        override fun read(): String? = stored
        override fun write(json: String): Boolean {
            writes++
            if (writeOk) stored = json
            return writeOk
        }
    }

    private val defaults = mapOf(
        "exerciseId" to "", "beatIntervalSeconds" to 1.0, "phaseBeatCounts" to emptyMap<String, List<Int>>(),
        "countdownSeconds" to 5, "reminderEnabled" to false, "breathingCueEnabled" to true, "runningCadence" to 170,
    )

    @Test
    fun emptyStorageLoadsDefaults() {
        assertEquals(defaults, SettingsStore(FakeStorage()).load())
    }

    @Test
    fun corruptBlobLoadsDefaults() {
        assertEquals(defaults, SettingsStore(FakeStorage("{not json")).load())
        assertEquals(defaults, SettingsStore(FakeStorage("[1,2]")).load())
    }

    @Test
    fun saveThenLoadRoundTripsEveryKeyIncludingRunningCadence() {
        val storage = FakeStorage()
        val store = SettingsStore(storage)
        store.save(
            mapOf(
                "exerciseId" to "running", "beatIntervalSeconds" to 0.7, "countdownSeconds" to 3,
                "reminderEnabled" to true, "breathingCueEnabled" to false, "runningCadence" to 185,
                "phaseBeatCounts" to mapOf("squat" to listOf(2, 1, 3), "bicepCurl" to listOf(2, 3)),
            ),
        )
        val loaded = store.load()
        assertEquals("running", loaded["exerciseId"])
        assertEquals(0.7, loaded["beatIntervalSeconds"] as Double, 1e-9)
        assertEquals(3, loaded["countdownSeconds"])
        assertEquals(true, loaded["reminderEnabled"])
        assertEquals(false, loaded["breathingCueEnabled"])
        assertEquals(185, loaded["runningCadence"])
        assertEquals(mapOf("squat" to listOf(2, 1, 3), "bicepCurl" to listOf(2, 3)), loaded["phaseBeatCounts"])
        assertEquals(setOf("exerciseId", "beatIntervalSeconds", "phaseBeatCounts", "countdownSeconds",
            "reminderEnabled", "breathingCueEnabled", "runningCadence"), loaded.keys)
    }

    @Test
    fun savesOneWorkoutConfigJsonString() {
        val storage = FakeStorage()
        SettingsStore(storage).save(mapOf("runningCadence" to 150))
        assertEquals(1, storage.writes)
        val json = JSONObject(storage.stored!!)
        assertEquals(150, json.getInt("runningCadence"))
        assertEquals(7, json.length())
    }

    @Test
    fun saveClampsAndDropsUnknownKeys() {
        val storage = FakeStorage()
        val store = SettingsStore(storage)
        store.save(mapOf("beatIntervalSeconds" to 9, "countdownSeconds" to -3, "runningCadence" to 999, "legacy" to true, "beatIntervalTenths" to 10))
        val loaded = store.load()
        assertEquals(2.0, loaded["beatIntervalSeconds"] as Double, 0.0)
        assertEquals(0, loaded["countdownSeconds"])
        assertEquals(220, loaded["runningCadence"])
        assertFalse(storage.stored!!.contains("legacy"))
        assertFalse(storage.stored!!.contains("beatIntervalTenths"))
    }

    @Test
    fun oldStubKeysInTheBlobAreIgnored() {
        val store = SettingsStore(FakeStorage("""{"beatIntervalTenths":15,"firstPhaseDuration":3,"exerciseId":"squat"}"""))
        val loaded = store.load()
        assertEquals(1.0, loaded["beatIntervalSeconds"] as Double, 0.0)
        assertEquals("squat", loaded["exerciseId"])
    }

    @Test
    fun legacyPairsStayPairsAcrossStorage() {
        val store = SettingsStore(FakeStorage())
        store.save(mapOf("phaseBeatCounts" to mapOf("bicepCurl" to listOf(2, 3))))
        assertEquals(mapOf("bicepCurl" to listOf(2, 3)), store.load()["phaseBeatCounts"])
    }

    @Test
    fun failedWriteThrows() {
        try {
            SettingsStore(FakeStorage(writeOk = false)).save(emptyMap())
            fail("expected IllegalStateException")
        } catch (e: IllegalStateException) {
            assertNotNull(e.message)
            assertTrue(e.message!!.contains("save"))
        }
    }
}
