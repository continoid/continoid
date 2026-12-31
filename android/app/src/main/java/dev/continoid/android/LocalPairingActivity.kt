package dev.continoid.android

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.ui.res.stringResource
import dev.continoid.android.ui.theme.ContinoidTheme
import java.time.Instant
import java.util.UUID

/** A browser QR link starts the ordinary LAN pairing only after the person approves. */
class LocalPairingActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val target = LocalPairingTarget.decode(intent.data)
        val app = application as ContinoidApplication
        if (target == null || !app.isPrimaryUser || intent.action != Intent.ACTION_VIEW) {
            finish()
            return
        }
        setContent {
            ContinoidTheme {
                AlertDialog(
                    onDismissRequest = ::finish,
                    title = { Text(stringResource(R.string.local_pair_title)) },
                    text = { Text(stringResource(R.string.local_pair_detail, target.address)) },
                    confirmButton = {
                        TextButton(onClick = {
                            if (target.hasExpired()) {
                                Toast.makeText(this, R.string.local_pair_expired, Toast.LENGTH_LONG).show()
                            } else {
                                app.enableContinoid()
                                app.pairing.pairFromQr(target)
                                startActivity(Intent(this, MainActivity::class.java))
                            }
                            finish()
                        }) { Text(stringResource(R.string.local_pair_start)) }
                    },
                    dismissButton = { TextButton(onClick = ::finish) { Text(stringResource(android.R.string.cancel)) } },
                )
            }
        }
    }
}

internal data class LocalPairingTarget(val address: String, val port: Int, val device: String, private val expiresAt: Long? = null) {
    fun hasExpired(now: Long = Instant.now().epochSecond): Boolean = expiresAt?.let { it <= now } ?: false

    companion object {
        private val appLinkPayload = Regex("""([0-9.]{7,15}):([0-9]{4,5}):([0-9a-fA-F-]{36}):([0-9]{1,12}):[0-9]{4,5}:[0-9a-f]{32}""")

        fun decode(uri: Uri?, now: Long = Instant.now().epochSecond): LocalPairingTarget? {
            if (uri?.scheme?.equals("https", ignoreCase = true) == true) {
                if (uri.encodedAuthority?.equals("continoid.github.io", ignoreCase = true) != true ||
                    uri.encodedPath != "/pair/" || uri.encodedQuery != null) return null
                val payload = appLinkPayload.matchEntire(uri.encodedFragment.orEmpty()) ?: return null
                val (host, port, device, expires) = payload.destructured
                return validated(host, port, device, expires.toLong())?.takeUnless { it.hasExpired(now) }
            }
            if (uri?.scheme?.equals("continoid", ignoreCase = true) != true ||
                uri.authority?.equals("lan-pair", ignoreCase = true) != true) return null
            return validated(uri.getQueryParameter("host"), uri.getQueryParameter("port"), uri.getQueryParameter("device"))
        }

        private fun validated(host: String?, portText: String?, device: String?, expiresAt: Long? = null): LocalPairingTarget? {
            if (host == null || device == null) return null
            val ip = host.split('.').map { it.toIntOrNull() ?: return null }
            if (ip.size != 4 || ip.any { it !in 0..255 } || host != ip.joinToString(".")) return null
            val local = ip[0] == 10 || (ip[0] == 172 && ip[1] in 16..31) || (ip[0] == 192 && ip[1] == 168)
            if (!local) return null
            val port = portText?.toIntOrNull()?.takeIf { it in 1024..65535 } ?: return null
            val normalizedDevice = device.lowercase()
            if (runCatching { UUID.fromString(device).toString() }.getOrNull() != normalizedDevice) return null
            return LocalPairingTarget(host, port, normalizedDevice, expiresAt)
        }
    }
}
