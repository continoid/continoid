package dev.continoid.android.ui

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.continoid.android.ContinoidFeature
import dev.continoid.android.ContinoidSettings
import dev.continoid.android.PermissionOrder
import dev.continoid.android.needsDeviceGrant
import dev.continoid.android.sync.SyncSwitches
import dev.continoid.android.sync.SyncUiState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/**
 * The Devices chips read and write the same stored values as the device page's switches they replace: a chip shows what
 * the switch showed (on for the device, not off everywhere, not off on the device's side) and tapping it stores the
 * same "device.<id>.<feature>" keys through ContinoidSettings.setForDevice.
 */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [35], application = Application::class)
class DeviceChipsTest {
    private val context get() = ApplicationProvider.getApplicationContext<Application>()
    private val now = 1_793_000_000_000L

    private fun state(settings: ContinoidSettings, remote: Map<ContinoidFeature, Boolean>? = null, syncOn: Boolean = true) =
        sampleSettingsState(now).copy(
            globalFeatures = settings.state.value.globalFeatures,
            autoClipboardEnabled = settings.state.value.autoClipboardGlobal,
            sync = SyncUiState(switches = SyncSwitches(enabled = syncOn)),
            devices = listOf(settingsDevice(settings, "work", "Work MacBook", remote, sync = true, syncOffRemote = false)),
        )

    /** What the device page's switch showed for [features] on "work" (MainActivity's PermissionRow, then DeviceScreen). */
    private fun oldSwitch(settings: ContinoidSettings, features: List<ContinoidFeature>, remote: Map<ContinoidFeature, Boolean>?): Pair<Boolean, Boolean> {
        val checked = features.any { settings.isEnabled(it, "work") }
        val globallyOff = features.all { settings.state.value.globalFeatures[it] == false }
        val remotelyOff = remote != null && features.all { remote[it] == false } && features.none { it.needsDeviceGrant }
        return (checked && !globallyOff && !remotelyOff) to (!globallyOff && !remotelyOff)
    }

    @Test fun chipsShowWhatTheSwitchesShowed() {
        val settings = ContinoidSettings(context, "Phone")
        settings.setForDevice("work", ContinoidFeature.FILES, false)
        settings.setForDevice("work", ContinoidFeature.DIALER, true)
        settings.setGlobal(ContinoidFeature.MEDIA, false)
        val remote = ContinoidFeature.entries.associateWith { it != ContinoidFeature.LINKS }
        val state = state(settings, remote)
        PermissionOrder.forEach { features ->
            val chip = featureChips(state, features) { _, _, _ -> }.single()
            assertEquals("$features", oldSwitch(settings, features, remote), chip.checked to chip.enabled)
        }
        assertEquals(listOf("Work MacBook"), remotelyOffNames(state, listOf(ContinoidFeature.LINKS)))
        assertTrue(remotelyOffNames(state, listOf(ContinoidFeature.CLIPBOARD)).isEmpty())
    }

    @Test fun tappingAChipStoresWhatTheSwitchStored() {
        val settings = ContinoidSettings(context, "Phone")
        PermissionOrder.forEach { features ->
            val before = featureChips(state(settings), features) { id, f, on -> setDeviceChoice(settings, id, f, on) }.single()
            if (!before.enabled) return@forEach
            before.onChange(!before.checked)
            features.forEach { feature ->
                assertEquals("$feature", !before.checked, settings.state.value.deviceFeatures["work"]?.get(feature))
                assertEquals("$feature", !before.checked, prefs().getBoolean("device.work.${feature.key}", before.checked))
            }
            // The chip reads the new value back, as the switch did.
            val after = featureChips(state(settings), features) { _, _, _ -> }.single()
            assertEquals("$features", !before.checked, after.checked)
        }
    }

    @Test fun otherDeviceRefusingAlertsDoesNotDisableLocalPermissions() {
        val settings = ContinoidSettings(context, "Phone")
        for (feature in listOf(ContinoidFeature.FIND_DEVICE, ContinoidFeature.PING)) {
            val state = state(settings, mapOf(feature to false))
            val chip = featureChips(state, listOf(feature)) { _, _, _ -> }.single()
            assertTrue(chip.enabled && chip.checked)
            assertTrue(remotelyOffNames(state, listOf(feature)).isEmpty())
        }
    }

    @Test fun findAndPingAreIndependentChoices() {
        val settings = ContinoidSettings(context, "Phone")
        val chip = featureChips(state(settings), listOf(ContinoidFeature.FIND_DEVICE)) { id, f, on -> setDeviceChoice(settings, id, f, on) }.single()
        chip.onChange(false)
        assertFalse(settings.isEnabled(ContinoidFeature.FIND_DEVICE, "work"))
        assertTrue(settings.isEnabled(ContinoidFeature.PING, "work"))
    }

    @Test fun oneMacUsesTheHeaderSwitchForExplicitGrantsToo() {
        assertTrue(DeviceChoices.none { it.showsFor(0) })
        assertTrue(DeviceChoices.none { it.showsFor(1) })
        assertTrue(DeviceChoices.all { it.showsFor(2) })
        val settings = ContinoidSettings(context, "Phone")
        settings.setForDevice("work", ContinoidFeature.FILES, false)
        settings.setAutoClipboardForDevice("work", false)
        val single = state(settings).copy(devices = state(settings).devices.map { it.copy(sync = false) })
        val grant = ContinoidFeature.DIALER
        settings.setGlobal(grant, true)
        assertFalse(state(settings).featureOn(grant))
        single.applySingleDeviceChoice(settings, grant, true)
        assertTrue(state(settings).featureOn(grant))
        assertTrue(settings.isEnabled(grant, "work"))
        settings.setGlobal(grant, false)
        single.applySingleDeviceChoice(settings, grant, false)
        settings.setGlobal(grant, true)
        assertFalse(settings.isEnabled(grant, "work"))
        assertFalse(single.featureOn(ContinoidFeature.FILES))
        assertFalse(single.autoClipboardOn)
        assertFalse(single.syncOn)
        val multiple = single.copy(devices = single.devices + SettingsDevice("home", "Home Mac"))
        multiple.applySingleDeviceChoice(settings, grant, true)
        assertFalse(settings.isEnabled(grant, "work"))
        assertFalse(settings.isEnabled(grant, "home"))
        assertTrue(multiple.featureOn(ContinoidFeature.FILES))
        assertTrue(multiple.autoClipboardOn)
        assertTrue(multiple.syncOn)
    }

    @Test fun aPhoneGrantCanBeChangedWhileMacHasNotAdvertisedTheFeature() {
        val settings = ContinoidSettings(context, "Phone")
        settings.setGlobal(ContinoidFeature.DIALER, true)
        val chip = featureChips(state(settings, mapOf(ContinoidFeature.DIALER to false)),
            listOf(ContinoidFeature.DIALER)) { id, f, on -> setDeviceChoice(settings, id, f, on) }.single()
        assertTrue(chip.enabled)
        assertFalse(chip.checked)
        chip.onChange(true)
        assertTrue(settings.isEnabled(ContinoidFeature.DIALER, "work"))
    }

    @Test fun automaticClipboardChipFollowsClipboardAndStoresThePerDeviceKey() {
        val settings = ContinoidSettings(context, "Phone")
        settings.setAutoClipboardGlobal(true)
        val chip = autoClipboardChips(state(settings)) { id, on -> settings.setAutoClipboardForDevice(id, on) }.single()
        assertTrue(chip.enabled)
        assertEquals(settings.isAutoClipboardEnabled("work"), chip.checked)
        chip.onChange(false)
        assertFalse(settings.isAutoClipboardEnabled("work"))
        // Clipboard off for the device: the switch was hidden, the chip is shown off and cannot be tapped.
        settings.setForDevice("work", ContinoidFeature.CLIPBOARD, false)
        val off = autoClipboardChips(state(settings)) { _, _ -> }.single()
        assertFalse(off.enabled)
        assertFalse(off.checked)
    }

    @Test fun syncChipFollowsTheSyncSwitch() {
        val settings = ContinoidSettings(context, "Phone")
        var stored: Pair<String, Boolean>? = null
        val on = syncChips(state(settings, syncOn = true)) { id, value -> stored = id to value }.single()
        assertTrue(on.enabled && on.checked)
        on.onChange(false)
        assertEquals("work" to false, stored)
        val off = syncChips(state(settings, syncOn = false)) { _, _ -> }.single()
        assertFalse(off.enabled || off.checked)
    }

    /** ContinoidSettings' own preference file. */
    private fun prefs() = context.getSharedPreferences("continoid.settings", android.content.Context.MODE_PRIVATE)
}
