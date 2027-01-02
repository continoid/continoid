package dev.continoid.android.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import dev.continoid.android.R
import dev.continoid.android.connect.ConnectRoute

/** A connected device's route in plain words: Same Wi-Fi, Private network, Direct, or the relay's city. */
@Composable
fun connectRouteLabel(route: ConnectRoute): String = when (route.route) {
    "usb" -> stringResource(R.string.route_usb)
    "bluetooth" -> stringResource(R.string.route_bluetooth)
    "lan" -> stringResource(R.string.ring_same_wifi)
    "vpn" -> stringResource(if (route.vpn == "tailscale") R.string.route_tailscale else R.string.route_private_network)
    "direct" -> stringResource(R.string.route_direct)
    else -> when (route.relay) {
        "bom" -> stringResource(R.string.route_relay_named, stringResource(R.string.relay_city_bom))
        "sin" -> stringResource(R.string.route_relay_named, stringResource(R.string.relay_city_sin))
        "sxb" -> stringResource(R.string.route_relay_named, stringResource(R.string.relay_city_sxb))
        else -> stringResource(R.string.route_relay)
    }
}
