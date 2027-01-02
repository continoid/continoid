package dev.continoid.core.discovery

data class DiscoveryContact(val id: String, val name: String, val key: String) {
    fun fingerprint(alias: String): String {
        val text = "continoid-nearby-v1\u0000" + alias.lowercase() + "\u0000" + id.lowercase() + "\u0000" + key
        return java.util.Base64.getEncoder().encodeToString(java.security.MessageDigest.getInstance("SHA-256").digest(text.toByteArray()))
    }
}

data class DiscoveredPeer(
    val serviceName: String,
    val deviceIdHint: String?,
    val deviceNameHint: String,
    val platformHint: String?,
    val protocolVersionHint: Int?,
    val host: String?,
    val port: Int?,
    /** Resolved IP addresses, IPv4 first. Dialling an IP works even when mDNS name lookups do not. */
    val addresses: List<String> = emptyList(),
    val alias: String? = null,
    val fingerprint: String? = null,
    val anonymousName: String? = null,
) {
    val key: String get() = serviceName

    fun resolved(contacts: List<DiscoveryContact>): DiscoveredPeer {
        val token = alias ?: return this
        val contact = contacts.firstOrNull { it.fingerprint(token) == fingerprint }
        return copy(deviceIdHint = contact?.id, deviceNameHint = contact?.name ?: anonymousName ?: serviceName)
    }
}

object DiscoveryTxtRecord {
    private const val MAX_ID_BYTES = 36
    private const val MAX_NAME_BYTES = 64
    private const val MAX_VERSION_BYTES = 8
    private const val MAX_PLATFORM_BYTES = 16

    fun attributes(local: DiscoveryContact, alias: String) = mapOf(
        "alias" to alias, "pairfp" to local.fingerprint(alias), "name" to "Android · " + alias.take(4),
        "version" to "1", "platform" to "android",
    )

    fun parse(serviceName: String, attributes: Map<String, ByteArray>): DiscoveredPeer {
        val id = decode(attributes["id"], MAX_ID_BYTES)?.takeIf(::isUuid)
        val name = decode(attributes["name"], MAX_NAME_BYTES)
            ?.takeIf { it.isNotBlank() }
            ?: serviceName.take(64)
        val platform = decode(attributes["platform"], MAX_PLATFORM_BYTES)
            ?.takeIf { it.matches(Regex("[a-z][a-z0-9-]{0,15}")) }
        val version = decode(attributes["version"], MAX_VERSION_BYTES)
            ?.toIntOrNull()
            ?.takeIf { it in 1..Int.MAX_VALUE }

        val alias = decode(attributes["alias"], MAX_ID_BYTES)?.takeIf(::isUuid)?.lowercase()
        return DiscoveredPeer(serviceName, id.takeIf { alias == null }, name, platform, version, null, null,
            alias = alias, fingerprint = decode(attributes["pairfp"], 44), anonymousName = name.takeIf { alias != null })
    }

    private fun decode(value: ByteArray?, maxBytes: Int): String? {
        if (value == null || value.isEmpty() || value.size > maxBytes) return null
        return value.toString(Charsets.UTF_8).takeIf { it.toByteArray(Charsets.UTF_8).contentEquals(value) }
    }

    private fun isUuid(value: String): Boolean = runCatching {
        java.util.UUID.fromString(value).toString().equals(value, ignoreCase = true)
    }.getOrDefault(false)
}

interface DiscoveryService {
    val peers: kotlinx.coroutines.flow.StateFlow<List<DiscoveredPeer>>
    fun start()
    fun stop()
}

