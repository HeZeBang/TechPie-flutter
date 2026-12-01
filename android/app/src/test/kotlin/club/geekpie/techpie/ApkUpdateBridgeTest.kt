package club.geekpie.techpie

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ApkUpdateBridgeTest {
    @Test
    fun splitInstallStaysOnItsOwnAbiTrack() {
        assertEquals(
            listOf("arm64v8"),
            ApkUpdateBridge.selectPreferredFlavors(
                installedCode = 2031L,
                productBuild = 31,
                supportedAbis = arrayOf("arm64-v8a", "armeabi-v7a"),
            ),
        )
        assertEquals(
            listOf("arm32v7"),
            ApkUpdateBridge.selectPreferredFlavors(
                installedCode = 1031L,
                productBuild = 31,
                supportedAbis = arrayOf("arm64-v8a", "armeabi-v7a"),
            ),
        )
    }

    @Test
    fun universalInstallFollowsDeviceAbiPriorityThenUniversal() {
        assertEquals(
            listOf("arm64v8", "arm32v7", "universal"),
            ApkUpdateBridge.selectPreferredFlavors(
                installedCode = 31L,
                productBuild = 31,
                supportedAbis = arrayOf("arm64-v8a", "armeabi-v7a", "arm64-v8a"),
            ),
        )
        assertEquals(
            listOf("universal"),
            ApkUpdateBridge.selectPreferredFlavors(
                installedCode = 31L,
                productBuild = 31,
                supportedAbis = arrayOf("x86_64", "x86"),
            ),
        )
    }

    @Test
    fun sha256ValidationAcceptsOnly64LowercaseHexChars() {
        val valid = "4df63f89e343d8e646fb4261a66d0e87f4f9d5caf3f3c996cc4186c078ce6e93"
        assertTrue(ApkUpdateBridge.isValidSha256Hex(valid))
        assertFalse(ApkUpdateBridge.isValidSha256Hex(valid.uppercase()))
        assertFalse(ApkUpdateBridge.isValidSha256Hex("../$valid"))
        assertFalse(ApkUpdateBridge.isValidSha256Hex("short"))
        assertFalse(ApkUpdateBridge.isValidSha256Hex(null))
    }

    @Test
    fun updateArchiveValidationRequiresSamePackageAndHigherVersionCode() {
        assertTrue(
            ApkUpdateBridge.isValidUpdateArchive(
                archivePackage = "club.geekpie.techpie",
                archiveCode = 2032L,
                appPackage = "club.geekpie.techpie",
                installedCode = 2031L,
            ),
        )
        assertFalse(
            ApkUpdateBridge.isValidUpdateArchive(
                archivePackage = "club.geekpie.techpie",
                archiveCode = 2031L,
                appPackage = "club.geekpie.techpie",
                installedCode = 2031L,
            ),
        )
        assertFalse(
            ApkUpdateBridge.isValidUpdateArchive(
                archivePackage = "club.geekpie.other",
                archiveCode = 9999L,
                appPackage = "club.geekpie.techpie",
                installedCode = 2031L,
            ),
        )
        assertFalse(
            ApkUpdateBridge.isValidUpdateArchive(
                archivePackage = "club.geekpie.techpie",
                archiveCode = null,
                appPackage = "club.geekpie.techpie",
                installedCode = 31L,
            ),
        )
    }
}
