package dev.continoid.android

import android.app.Application
import android.net.Uri
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class LocalPairingTargetTest {
    private val device = "7a4d8a7f-caf8-4c77-b1b3-ae37e4ef862f"
    private val expires = 1_798_670_400L
    private val payload = "192.168.1.3:42458:$device:$expires:49152:12345678123456781234567812345678"
    private val link = "https://continoid.github.io/pair/#$payload"

    @Test fun verifiedLinkUsesSameLanTargetAndExpires() {
        val target = requireNotNull(LocalPairingTarget.decode(Uri.parse(link), now = expires - 1))
        assertEquals("192.168.1.3", target.address)
        assertEquals(42458, target.port)
        assertEquals(device, target.device)
        assertFalse(target.hasExpired(expires - 1))
        assertTrue(target.hasExpired(expires))
        assertNull(LocalPairingTarget.decode(Uri.parse(link), now = expires))
        assertEquals(target, LocalPairingTarget.decode(Uri.parse("HTTPS://CONTINOID.GITHUB.IO/pair/#$payload"), now = expires - 1))
    }

    @Test fun directPairingRequiresOfficialUrlAndPrivateLanTarget() {
        val rejected = listOf(
            link.replace("https:", "http:"),
            link.replace("continoid.github.io", "continoid.github.io.evil.example"),
            link.replace("/pair/", "/other/"),
            link.replace("/pair/", "/pair/?ignored=1"),
            link.replace("192.168.1.3", "8.8.8.8"),
            link.replace("192.168.1.3", "127.0.0.1"),
            link.replace(":42458:", ":65536:"),
            link.replace(device, "0".repeat(36)),
            link.substringBefore('#'),
        )
        for (candidate in rejected) {
            assertNull(candidate, LocalPairingTarget.decode(Uri.parse(candidate), now = expires - 1))
        }
    }

    @Test fun existingOfflineLinkStillWorks() {
        val uri = Uri.parse("continoid://lan-pair?host=192.168.1.3&port=42458&device=$device")
        assertEquals(LocalPairingTarget("192.168.1.3", 42458, device), LocalPairingTarget.decode(uri, now = expires))
    }
}
