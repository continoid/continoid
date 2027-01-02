package dev.continoid.android

import java.net.ProtocolException
import java.nio.ByteBuffer
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** After key exchange both JSON messages and complete fast frames have identical outer framing. */
internal class PrivateFrames(key: ByteArray, initiator: Boolean) {
    private val random = SecureRandom()
    private val outbound = derive(key, initiator)
    private val inbound = derive(key, !initiator)

    private fun derive(key: ByteArray, sender: Boolean): SecretKeySpec {
        val label = "continoid-frame-v3/" + if (sender) "initiator" else "responder"
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return SecretKeySpec(mac.doFinal(label.toByteArray()), "AES")
    }

    fun seal(data: ByteArray, length: Int = data.size): ByteArray {
        val nonce = ByteArray(12).also(random::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, outbound, GCMParameterSpec(128, nonce))
        val wire = ByteBuffer.allocate(6 + OVERHEAD + length)
            .put(MARKER).put(0).putInt(OVERHEAD + length).put(nonce)
        cipher.doFinal(data, 0, length, wire.array(), wire.position())
        return wire.array()
    }

    fun open(body: ByteArray, length: Int, binaryAllowed: Boolean, maxJson: Int): ProtocolFrame {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, inbound, GCMParameterSpec(128, body, 0, 12))
        val data = cipher.doFinal(body, 12, length - 12)
        if (data[0] == FastFrame.MARKER) {
            val size = data.size - FastFrame.HEADER_BYTES
            if (!binaryAllowed || size !in 1..FastFrame.MAXIMUM_BODY || ByteBuffer.wrap(data, 2, 4).int != size) {
                throw ProtocolException("Invalid inner binary frame")
            }
            return ProtocolFrame.Binary(data[1].toInt() and 0xff, data.copyOfRange(FastFrame.HEADER_BYTES, data.size))
        }
        if (data.size > maxJson || '\n'.code.toByte() in data) throw ProtocolException("Invalid inner JSON frame")
        return ProtocolFrame.Json(Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(data)).toString())
    }

    companion object {
        const val VERSION = 3L
        const val MARKER = 0xC3.toByte()
        const val OVERHEAD = 12 + 16
    }
}
