package dev.continoid.android

import android.app.Application
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.LinkAddress
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.RouteInfo
import androidx.test.core.app.ApplicationProvider
import java.net.InetAddress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import org.robolectric.shadows.ShadowNetwork
import org.robolectric.shadows.ShadowNetworkCapabilities
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter.from

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
@LooperMode(LooperMode.Mode.PAUSED)
class NetworkWatcherTest {
    private val context = ApplicationProvider.getApplicationContext<Application>()
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val shadowConnectivity = shadowOf(connectivity)
    private val events = mutableListOf<String>()
    private val updates = mutableListOf<String>()
    private val watcher = NetworkWatcher(context, events::add, {}, updates::add)

    private fun linkAddress(address: String): LinkAddress = ReflectionHelpers.callConstructor(
        LinkAddress::class.java, from(String::class.java, address),
    )

    private fun route(prefix: String, type: Int = RouteInfo.RTN_UNICAST): RouteInfo = ReflectionHelpers.callConstructor(
        RouteInfo::class.java,
        from(IpPrefix::class.java, ReflectionHelpers.callConstructor(IpPrefix::class.java, from(String::class.java, prefix))),
        from(InetAddress::class.java, null),
        from(String::class.java, "tun0"),
        from(Int::class.javaPrimitiveType!!, type),
    )

    private fun properties(vararg routes: RouteInfo, localAddress: String = "100.70.0.1/32") = LinkProperties().apply {
        interfaceName = "tun0"
        setLinkAddresses(listOf(linkAddress(localAddress)))
        routes.forEach(::addRoute)
    }

    private fun capabilities(transport: Int) = ShadowNetworkCapabilities.newInstance().apply {
        shadowOf(this).addTransportType(transport)
    }

    @Test fun requiresATailnetVpnAndAMatchingRoute() {
        val network = connectivity.activeNetwork!!
        shadowConnectivity.setLinkProperties(network, properties(route("100.64.0.0/10"), route("fd7a:115c:a1e0::/48")))
        shadowConnectivity.setNetworkCapabilities(network, capabilities(NetworkCapabilities.TRANSPORT_CELLULAR))
        assertNull(watcher.tailnetNetwork("100.94.132.85"))

        shadowConnectivity.setNetworkCapabilities(network, capabilities(NetworkCapabilities.TRANSPORT_VPN))
        assertEquals(network, watcher.tailnetNetwork("100.94.132.85"))
        assertEquals(network, watcher.tailnetNetwork("fd7a:115c:a1e0::1"))
        assertNull(watcher.tailnetNetwork("192.168.29.148"))
        assertNull(watcher.tailnetNetwork("fd7a:115c:a1e0:invalid"))

        // Some tailnets route everything through an exit node.
        shadowConnectivity.setLinkProperties(network, properties(route("0.0.0.0/0")))
        assertEquals(network, watcher.tailnetNetwork("100.94.132.85"))

        // Another VPN and a generic default route alone do not identify a tailnet.
        shadowConnectivity.setLinkProperties(network, properties(route("0.0.0.0/0"), localAddress = "10.0.0.1/32"))
        assertNull(watcher.tailnetNetwork("100.94.132.85"))

        shadowConnectivity.setLinkProperties(network, properties(route("100.94.132.100/32")))
        assertNull(watcher.tailnetNetwork("100.94.132.85"))
        assertEquals(network, watcher.tailnetNetwork("100.94.132.100"))

        // An excluded destination wins over a broader usable VPN route.
        shadowConnectivity.setLinkProperties(network, properties(route("100.64.0.0/10"), route("100.94.132.85/32", RouteInfo.RTN_THROW)))
        assertNull(watcher.tailnetNetwork("100.94.132.85"))
        shadowConnectivity.setActiveNetworkInfo(null)
        assertNull(watcher.tailnetNetwork("100.94.132.100"))
    }

    @Test fun aVpnWithWifiTransportIsNotMistakenForAConnectedLan() {
        val network = connectivity.activeNetwork!!
        val capabilities = capabilities(NetworkCapabilities.TRANSPORT_VPN)
        shadowOf(capabilities).addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
        shadowConnectivity.setNetworkCapabilities(network, capabilities)
        shadowConnectivity.setLinkProperties(network, properties(localAddress = "100.70.0.1/10"))
        assertEquals(emptyList<LocalIPv4Network>(), watcher.localNetworks())
    }

    @Test fun defaultNetworkReturningAfterLossTriggersRecovery() {
        val initial = connectivity.activeNetwork!!
        val mobile = ShadowNetwork.newInstance(101)
        watcher.start()
        try {
            val callbacks = shadowConnectivity.networkCallbacks
            callbacks.forEach { it.onAvailable(initial) }
            assertEquals(emptyList<String>(), events)

            callbacks.forEach { it.onLost(initial) }
            callbacks.forEach { it.onAvailable(mobile) }
            assertEquals(listOf("network_lost", "network_available"), events.filter { it.startsWith("network_") })
            assertEquals(listOf("network"), updates)
        } finally {
            watcher.stop()
        }
    }

    @Test fun firstNetworkAfterStartingOfflineTriggersRecovery() {
        shadowConnectivity.setActiveNetworkInfo(null)
        watcher.start()
        try {
            shadowConnectivity.networkCallbacks.forEach { it.onAvailable(ShadowNetwork.newInstance(101)) }
            assertEquals(listOf("network_available"), events)
            assertEquals(listOf("network"), updates)
        } finally {
            watcher.stop()
        }
    }

    @Test fun aRouteChangeOnTheSameVpnTriggersRecovery() {
        val network = connectivity.activeNetwork!!
        watcher.start()
        try {
            val callbacks = shadowConnectivity.networkCallbacks
            callbacks.forEach { it.onAvailable(network) }
            callbacks.forEach { it.onLinkPropertiesChanged(network, properties()) }
            assertEquals(emptyList<String>(), events)
            callbacks.forEach { it.onLinkPropertiesChanged(network, properties(route("100.64.0.0/10"))) }
            assertEquals(listOf("link_change"), events)
            assertEquals(listOf("network"), updates)
        } finally {
            watcher.stop()
        }
    }
}
