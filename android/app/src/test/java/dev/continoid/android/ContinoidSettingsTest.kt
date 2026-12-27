package dev.continoid.android

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ContinoidSettingsTest {
    @Test
    fun globalSwitchOverridesPerDeviceSwitch() {
        assertFalse(effectiveFeatureEnabled(globalEnabled = false, deviceEnabled = true))
        assertFalse(effectiveFeatureEnabled(globalEnabled = false, deviceEnabled = null))
    }

    @Test
    fun deviceSwitchOverridesEnabledGlobalDefault() {
        assertFalse(effectiveFeatureEnabled(globalEnabled = true, deviceEnabled = false))
        assertTrue(effectiveFeatureEnabled(globalEnabled = true, deviceEnabled = true))
        assertTrue(effectiveFeatureEnabled(globalEnabled = true, deviceEnabled = null))
    }

    @Test
    fun sendingAlertsOnlyRequiresTheReceiverToAllowThem() {
        for (feature in listOf(ContinoidFeature.FIND_DEVICE, ContinoidFeature.PING)) {
            for (local in listOf(true, false)) {
                assertTrue(feature.canSend(local, true))
                assertFalse(feature.canSend(local, false))
            }
        }
        assertFalse(ContinoidFeature.FILES.canSend(false, true))
    }

    @Test
    fun featureRequiresBothDevicesToOfferIt() {
        assertTrue(effectiveFeatureAvailable(localEnabled = true, remoteEnabled = true))
        assertFalse(effectiveFeatureAvailable(localEnabled = true, remoteEnabled = false))
        assertFalse(effectiveFeatureAvailable(localEnabled = false, remoteEnabled = true))
    }

    @Test
    fun newerFeaturesAreOffForLegacyPeers() {
        assertFalse(featureEnabledByLegacyPeer(ContinoidFeature.CALLS))
        assertFalse(featureEnabledByLegacyPeer(ContinoidFeature.PING))
        assertTrue(featureEnabledByLegacyPeer(ContinoidFeature.BATTERY))
    }
}
