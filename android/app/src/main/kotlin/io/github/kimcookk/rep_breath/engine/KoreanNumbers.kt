package io.github.kimcookk.rep_breath.engine

/** Korean number readings for the voice guide. Port of `VoiceGuide.sinoKorean/ordinal` (AppDelegate.swift). */
object KoreanNumbers {
    // Native Korean ordinals 1..20.
    private val nativeOrdinals = listOf(
        "하나", "둘", "셋", "넷", "다섯", "여섯", "일곱", "여덟", "아홉", "열",
        "열하나", "열둘", "열셋", "열넷", "열다섯", "열여섯", "열일곱", "열여덟", "열아홉", "스물",
    )

    /** Rep count: native Korean 1..20, Sino-Korean fallback above that. */
    fun ordinal(count: Int): String {
        if (count >= 1 && count <= nativeOrdinals.size) return nativeOrdinals[count - 1]
        return sinoKorean(count)
    }

    /** Sino-Korean reading of a positive integer (21 -> "이십일", 100 -> "백"); non-positive -> "". */
    fun sinoKorean(value: Int): String {
        if (value <= 0) return ""
        if (value < 10) return sinoDigit(value)
        val digits = listOf("", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구")
        val units = listOf("", "십", "백", "천")
        val bigUnits = listOf("", "만", "억")
        var remaining = value
        val groups = mutableListOf<Int>() // base-10000 groups, least-significant first
        while (remaining > 0) {
            groups.add(remaining % 10000)
            remaining /= 10000
        }
        var result = ""
        for (i in groups.size - 1 downTo 0) {
            val group = groups[i]
            if (group == 0) continue
            var groupStr = ""
            var g = group
            var unitIndex = 0
            val localDigits = mutableListOf<Pair<Int, Int>>()
            while (g > 0) {
                localDigits.add(Pair(g % 10, unitIndex))
                g /= 10
                unitIndex += 1
            }
            for ((digit, uIdx) in localDigits.reversed()) {
                if (digit == 0) continue
                // Drop the leading "일" before 십/백/천 (10 -> "십", not "일십").
                groupStr += if (digit == 1 && uIdx >= 1) units[uIdx] else digits[digit] + units[uIdx]
            }
            result += groupStr + bigUnits[i]
        }
        return result
    }

    private fun sinoDigit(d: Int): String = listOf("영", "일", "이", "삼", "사", "오", "육", "칠", "팔", "구")[d]
}
