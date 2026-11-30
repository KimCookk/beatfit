package io.github.kimcookk.rep_breath.engine

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.fail

/** Loads the shared vectors (test/vectors/engine_vectors.json) used by Kotlin, Swift and Dart. */
object Vectors {
    private val root: Map<String, Any?> by lazy {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        var found: File? = null
        while (dir != null) {
            val candidate = File(dir, "test/vectors/engine_vectors.json")
            if (candidate.isFile) { found = candidate; break }
            dir = dir.parentFile
        }
        requireNotNull(found) { "test/vectors/engine_vectors.json not found above ${System.getProperty("user.dir")}" }
        @Suppress("UNCHECKED_CAST")
        convert(JSONObject(found.readText())) as Map<String, Any?>
    }

    class Case(val name: String, val input: Any?, val expected: Any?) {
        @Suppress("UNCHECKED_CAST")
        val inputMap: Map<String, Any?> get() = input as Map<String, Any?>
    }

    fun cases(fn: String): List<Case> {
        val list = root[fn] as List<*>
        return list.map {
            @Suppress("UNCHECKED_CAST")
            val m = it as Map<String, Any?>
            Case(m["name"] as String, m["input"], m["expected"])
        }
    }

    @Suppress("UNCHECKED_CAST")
    fun constants(): Map<String, Any?> = root["constants"] as Map<String, Any?>

    private fun convert(v: Any?): Any? = when (v) {
        JSONObject.NULL, null -> null
        is JSONObject -> v.keys().asSequence().associateWith { convert(v.get(it)) }
        is JSONArray -> (0 until v.length()).map { convert(v.get(it)) }
        else -> v
    }

    /** Deep equality where all JSON numbers compare numerically (integral exactly, others within 1e-9). */
    fun assertJson(name: String, expected: Any?, actual: Any?, path: String = "$") {
        when {
            expected is Map<*, *> && actual is Map<*, *> -> {
                assertEquals("$name $path keys", expected.keys, actual.keys)
                for (k in expected.keys) assertJson(name, expected[k], actual[k], "$path.$k")
            }
            expected is List<*> && actual is List<*> -> {
                assertEquals("$name $path size", expected.size, actual.size)
                for (i in expected.indices) assertJson(name, expected[i], actual[i], "$path[$i]")
            }
            expected is Number && actual is Number -> {
                val integral = { n: Number -> n is Int || n is Long || n is java.math.BigInteger }
                if (integral(expected) && integral(actual)) {
                    assertEquals("$name $path", expected.toLong(), actual.toLong())
                } else {
                    assertEquals("$name $path", expected.toDouble(), actual.toDouble(), 1e-9)
                }
            }
            expected == actual -> {}
            else -> fail("$name $path: expected <$expected> but was <$actual>")
        }
    }
}
