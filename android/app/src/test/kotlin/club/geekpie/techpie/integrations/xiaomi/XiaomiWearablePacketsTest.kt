package club.geekpie.techpie.integrations.xiaomi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class XiaomiWearablePacketsTest {
    // The Android serializer escapes each slash as well as the JSON control characters.
    private fun quote(value: String): String = buildString {
        append('"')
        for (char in value) {
            when (char) {
                '/', '"', '\\' -> append('\\').append(char)
                '\n' -> append("\\n")
                '\t' -> append("\\t")
                else -> append(char)
            }
        }
        append('"')
    }

    @Test
    fun multibyteTextAndEscapesFitTheUtf8BudgetAndRoundTrip() {
        val payload = "中文📚\"\n\t\\</".repeat(100)
        val chunks = splitWearablePayload(payload, 64, ::quote)

        assertTrue(chunks.size > 1)
        assertTrue(chunks.all { quote(it).toByteArray(Charsets.UTF_8).size - 2 <= 64 })
        assertEquals(payload, chunks.joinToString(""))
        assertTrue(chunks.none { it.last().isHighSurrogate() || it.first().isLowSurrogate() })
    }

    @Test
    fun maximumNumberOfPacketsHasNoEmptyTail() {
        val payload = "/".repeat(24 * 64)
        val chunks = splitWearablePayload(payload, 48, ::quote)

        assertEquals(64, chunks.size)
        assertTrue(chunks.all { it.length == 24 })
    }

    @Test(expected = IllegalArgumentException::class)
    fun oversizedTransferFailsBeforeAnyOfItsPacketsCanBeSent() {
        splitWearablePayload("课".repeat(64 * 16 + 1), 48, ::quote)
    }
}
