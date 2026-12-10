package club.geekpie.techpie.integrations.xiaomi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class XiaomiFocusIntegrationTest {
    @Test
    fun focusSequenceIsStrictlyIncreasingAcrossRepeatedOrBackwardsClockValues() {
        assertEquals(10_000L, FocusSequence.next(9_000L, 10_000L))
        assertEquals(10_001L, FocusSequence.next(10_000L, 10_000L))
        assertEquals(10_002L, FocusSequence.next(10_001L, 9_000L))
    }

    @Test
    fun focusFeatureFlagStillWorksWhenTheProtocolSettingCannotBeRead() {
        assertTrue(supportsFocusIsland({ throw SecurityException() }, { true }))
        assertFalse(supportsFocusIsland({ throw SecurityException() }, { error("Unavailable") }))
    }

    @Test
    fun focusProtocolV3NeedsNoFeatureFlagLookup() {
        var queried = false
        val supported = supportsFocusIsland({ 3 }) {
            queried = true
            false
        }
        assertTrue(supported)
        assertFalse(queried)
    }
}
