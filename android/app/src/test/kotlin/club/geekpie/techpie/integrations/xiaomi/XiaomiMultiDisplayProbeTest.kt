package club.geekpie.techpie.integrations.xiaomi

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class XiaomiMultiDisplayProbeTest {
    class MixedDisplayApi {
        fun isFlipDevice(): Boolean = true

        companion object {
            @JvmStatic fun isRearDevice(): Boolean = true
        }
    }

    class IncompatibleDisplayApi {
        companion object {
            var flipInvoked = false

            @JvmStatic fun isFlipDevice(): String {
                flipInvoked = true
                return "true"
            }

            @JvmStatic fun isRearDevice(): Boolean = error("Unsupported on this ROM")
        }
    }

    @Test
    fun instanceMethodFallsBackIndependentlyOfWorkingStaticFlag() {
        val probe = XiaomiMultiDisplayProbe(MixedDisplayApi::class.java)

        assertTrue(probe.isMiuiOrHyperOs())
        assertFalse(probe.isFlipDevice())
        assertTrue(probe.isRearDevice())
    }

    @Test
    fun incompatibleReturnTypeIsSkippedAndThrowingVendorMethodFallsBack() {
        val probe = XiaomiMultiDisplayProbe(IncompatibleDisplayApi::class.java)

        assertFalse(probe.isFlipDevice())
        assertFalse(IncompatibleDisplayApi.flipInvoked)
        assertFalse(probe.isRearDevice())
    }

    @Test
    fun missingMiuiClassFallsBackToFalse() {
        val probe = XiaomiMultiDisplayProbe.system

        assertFalse(probe.isMiuiOrHyperOs())
        assertFalse(probe.isFlipDevice())
        assertFalse(probe.isRearDevice())
    }
}
