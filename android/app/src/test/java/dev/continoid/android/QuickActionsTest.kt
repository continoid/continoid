package dev.continoid.android

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.util.UUID
import javax.xml.parsers.DocumentBuilderFactory
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

class QuickActionsTest {
    @Test fun encryptedRequestSequenceRejectsReplayIndependentlyOfOuterMessageId() {
        val sequence = QuickRequestSequence()
        assertTrue(sequence.accept("media", 4))
        assertFalse(sequence.accept("media", 4))
        assertFalse(sequence.accept("media", 3))
        assertTrue(sequence.accept("links", 1))
        assertTrue(sequence.accept("media", 5))
        assertFalse(sequence.accept("other", 6))
        assertFalse(sequence.accept("media", Long.MAX_VALUE))
    }
    @Test fun webLinksAllowOnlyExplicitBrowserNavigation() {
        listOf("https://example.com/path?q=one#two", "http://localhost:8080/", "https://[::1]/").forEach {
            assertEquals(it, validatedWebLink(it))
        }
        assertEquals("https://example.com", validatedWebLink("  https://example.com\n"))
        listOf("", "file:///etc/passwd", "javascript:alert(1)", "tel:+12345678", "continoid://call", "https://",
            "https://user:pass@example.com", "https://example.com:0", "https://example.com:65536",
            "https://exa mple.com", "https://example.com/\nfoo", "https://example.com/\\evil",
            "https://example.com/\u0000", "https://example.com/" + "a".repeat(4096)).forEach {
            assertNull("Unsafe or oversized link: ${it.take(60)}", validatedWebLink(it))
        }
    }

    @Test fun newFeaturesAreNotAdvertisedByLegacyPeers() {
        assertFalse(featureEnabledByLegacyPeer(ContinoidFeature.LINKS))
        assertFalse(featureEnabledByLegacyPeer(ContinoidFeature.MEDIA))
    }

    @Test fun newComponentsCannotBeInvokedByArbitraryApplications() {
        val ns = "http://schemas.android.com/apk/res/android"
        val doc = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
            .newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val activities = doc.getElementsByTagName("activity")
        val confirmation = (0 until activities.length).map { activities.item(it) }.first {
            it.attributes.getNamedItemNS(ns, "name")?.nodeValue == ".ConfirmCallActivity"
        }
        assertEquals("false", confirmation.attributes.getNamedItemNS(ns, "exported").nodeValue)
        val services = doc.getElementsByTagName("service")
        val tile = (0 until services.length).map { services.item(it) }.first {
            it.attributes.getNamedItemNS(ns, "name")?.nodeValue == ".ClipboardTileService"
        }
        assertEquals("android.permission.BIND_QUICK_SETTINGS_TILE", tile.attributes.getNamedItemNS(ns, "permission").nodeValue)
    }
}

/** Web-link offers are checked against the Mac that sent them, and answered on its session. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class QuickActionsSenderTest {
    private val toSelected = mutableListOf<JSONObject>()
    private val replies = mutableListOf<JSONObject>()

    /** The selected Mac is "selected"; Web links are on only for the devices in [linksOn]. */
    private fun quickActions(selectedLinksOn: Boolean, vararg linksOn: String) = QuickActions(
        ApplicationProvider.getApplicationContext(), CoroutineScope(Dispatchers.Unconfined),
        available = { it == ContinoidFeature.LINKS && selectedLinksOn },
        send = { _, payload -> toSelected += payload; true },
        availableFor = { feature, deviceId -> feature == ContinoidFeature.LINKS && deviceId in linksOn },
    )

    private fun offer() = JSONObject().put("version", 1).put("requestId", UUID.randomUUID().toString())
        .put("feature", "links").put("action", "offer").put("value", "https://example.com/page")

    @Test fun aLinkFromAMacWithWebLinksOffIsDeclinedEvenWhenTheSelectedMacAllowsThem() {
        val actions = quickActions(selectedLinksOn = true)
        actions.receive("quick.request", offer(), "other-mac") { _, payload -> replies += payload; true }
        assertNull(actions.receivedLink.value)
        assertEquals(false, replies.single().get("accepted"))
        assertTrue("the answer goes to the sender, not the selected Mac", toSelected.isEmpty())
    }

    @Test fun aLinkFromAMacWithWebLinksOnIsAcceptedWhenTheSelectedMacHasThemOff() {
        val actions = quickActions(selectedLinksOn = false, "other-mac")
        actions.receive("quick.request", offer(), "other-mac") { _, payload -> replies += payload; true }
        assertEquals("https://example.com/page", actions.receivedLink.value)
        assertEquals(true, replies.single().get("accepted"))
        assertTrue(toSelected.isEmpty())
        // The selected Mac's own setting does not drop a link the sender may send.
        actions.policyChanged()
        assertEquals("https://example.com/page", actions.receivedLink.value)
    }
}

/** media.state from any player reaches the card, with its controls; a refusal is reported in plain words. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class QuickActionsMediaTest {
    private val sent = mutableListOf<JSONObject>()
    private fun quickActions(mediaOn: Boolean = true) = QuickActions(
        ApplicationProvider.getApplicationContext(), CoroutineScope(Dispatchers.Unconfined),
        available = { it == ContinoidFeature.MEDIA && mediaOn },
        send = { _, payload -> sent += payload; true },
        elapsedMillis = { 0L },
    )
    private fun state(player: String) = JSONObject().put("version", 1).put("player", player).put("title", "Quiet Track 1")
        .put("artist", "Continoid Test").put("playing", true).put("position", 3).put("duration", 600).put("volume", 0)
        .put("detail", "").put("controls", org.json.JSONArray(listOf("toggle", "pause", "next", "previous", "seek")))

    private fun sample(payload: JSONObject, expires: Long = 30_000L) =
        MacMediaSample(MacMediaState.parse(payload)!!, expires)

    @Test fun anyPlayerTheMacReportsShowsWithItsControls() {
        val actions = quickActions()
        actions.showMedia(sample(state("Continoid Media Test Player")))
        val media = actions.media.value
        assertEquals("Continoid Media Test Player", media.player)
        assertTrue(media.allows("next"))
        assertFalse(media.allows("volume"))
        actions.showMedia(sample(state("Spotify").apply { remove("controls") }))
        assertEquals("Spotify", actions.media.value.player)
        assertTrue(actions.media.value.allows("volume"))
    }

    @Test fun mediaStateIsIgnoredWhileMediaIsOff() {
        val actions = quickActions(mediaOn = false)
        actions.showMedia(sample(state("Safari")))
        assertEquals("", actions.media.value.player)
    }

    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    @Test fun identicalSamplesRefreshExpiryAndSwitchingBackDoesNot() = runTest {
        val actions = QuickActions(ApplicationProvider.getApplicationContext(), this, { true }, { _, _ -> true },
            elapsedMillis = { testScheduler.currentTime })
        val track = state("Music")
        actions.showMedia(sample(track))
        testScheduler.advanceTimeBy(20_000L)
        val renewed = sample(track, expires = 50_000L)
        actions.showMedia(renewed)
        testScheduler.advanceTimeBy(11_000L)
        assertTrue(actions.media.value.ready)
        actions.targetChanged(null)
        assertFalse(actions.media.value.ready)
        actions.targetChanged(renewed)
        assertTrue(actions.media.value.ready)
        testScheduler.advanceTimeBy(19_001L)
        assertEquals(MacMediaState(), actions.media.value)
        actions.targetChanged(renewed)
        assertFalse(actions.media.value.ready)
    }

    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    @Test fun oldTimerCannotClearTheNextMacAndRevocationClearsImmediately() = runTest {
        var allowed = true
        val actions = QuickActions(ApplicationProvider.getApplicationContext(), this, { allowed }, { _, _ -> true },
            elapsedMillis = { testScheduler.currentTime })
        actions.showMedia(sample(state("Music")))
        actions.targetChanged(sample(state("Spotify"), expires = 75_000L))
        testScheduler.advanceTimeBy(50_000L)
        assertEquals("Spotify", actions.media.value.player)
        allowed = false
        actions.policyChanged()
        assertEquals(MacMediaState(), actions.media.value)
        allowed = true
        actions.showMedia(sample(state("Music"), expires = 80_000L))
        actions.reset()
        assertEquals(MacMediaState(), actions.media.value)
    }

    @Test fun refusedCommandSaysSoWithoutDashes() {
        val actions = quickActions()
        actions.request(ContinoidFeature.MEDIA, "next")
        val id = sent.single().getString("requestId")
        actions.receive("quick.result", JSONObject().put("version", 1).put("requestId", id).put("feature", "media").put("accepted", false))
        val status = actions.status.value!!
        assertFalse(status.contains('—'))
        assertEquals("The device could not do that. Check its player and try again.", status)
    }
}
