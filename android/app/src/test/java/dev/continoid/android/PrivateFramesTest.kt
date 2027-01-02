package dev.continoid.android

import dev.continoid.core.discovery.DiscoveryContact
import dev.continoid.core.discovery.DiscoveryTxtRecord
import java.io.ByteArrayInputStream
import java.io.File
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.net.SocketTimeoutException
import java.util.Base64
import java.util.UUID
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class PrivateFramesTest {
    private val root = File(System.getProperty("continoid.repoRoot") ?: "../..")
    private val fixture = JSONObject(File(root, "protocol/test-vectors/private-v3.json").readText())
    private fun bytes(name: String) = Base64.getDecoder().decode(fixture.getString(name))
    private val sender = PrivateFrames(bytes("key"), true)
    private val receiver = PrivateFrames(bytes("key"), false)

    @Test fun rotatingIdentityAndForgetting() {
        val alias = fixture.getString("alias")
        val me = DiscoveryContact(fixture.getString("device"), "Private phone", fixture.getString("publicKey"))
        val attrs = DiscoveryTxtRecord.attributes(me, alias)
        assertEquals(fixture.getString("fingerprint"), attrs["pairfp"])
        assertEquals("Android · 6a7b", attrs["name"])
        assertNull(attrs["id"])
        assertFalse(attrs["pairfp"] == me.fingerprint(UUID.randomUUID().toString()))
        val raw = DiscoveryTxtRecord.parse("Continoid", attrs.mapValues { it.value.toByteArray() })
        assertNull(raw.deviceIdHint)
        val matched = raw.resolved(listOf(me))
        assertEquals(me.id, matched.deviceIdHint)
        assertEquals(me.name, matched.deviceNameHint)
        assertEquals(raw, matched.resolved(emptyList()))
        assertNull(raw.resolved(listOf(me.copy(key = "wrong"))).deviceIdHint)
    }

    @Test fun commonWireRecordsAndHandshakeBoundary() {
        val legacy = "{\"kind\":\"pairing.answer\",\"sessionId\":\"vector\",\"protocolVersion\":3}"
        val reader = ProtocolStreamReader(ByteArrayInputStream((legacy + "\n").toByteArray() + bytes("confirm")))
        assertEquals(legacy, (reader.next() as ProtocolFrame.Json).text)
        reader.channel = receiver
        assertEquals("pairing.confirm", JSONObject((reader.next() as ProtocolFrame.Json).text).getString("kind"))
        assertNull(reader.next())
        val wire = bytes("binary")
        assertThrows(Exception::class.java) { ProtocolStreamReader(wire.inputStream()).apply { channel = sender }.next() }
        val other = ProtocolStreamReader(wire.inputStream()).apply { channel = sender; binaryAllowed = true }
        val frame = other.next() as ProtocolFrame.Binary
        assertEquals(1, frame.kind)
        assertArrayEquals("abc".toByteArray(), frame.body)
    }

    @Test fun splitLargeFramesAndRejectTamperingOrDowngrade() {
        val plain = "{\"kind\":\"clipboard.update\",\"sessionId\":\"abc\"}".toByteArray()
        val wire = sender.seal(plain)
        assertFalse(wire.decodeToString().contains("clipboard.update"))
        assertFalse(wire.contentEquals(sender.seal(plain)))
        val large = ByteArray(300000) { 7 }
        val wrapped = sender.seal(java.nio.ByteBuffer.allocate(6 + large.size)
            .put(FastFrame.MARKER).put(1).putInt(large.size).put(large).array())
        val input = object : ByteArrayInputStream(wrapped + wire) {
            override fun read(b: ByteArray, off: Int, len: Int) = super.read(b, off, minOf(47, len))
        }
        val reader = ProtocolStreamReader(input, reuseBinaryBuffer = true).apply { channel = receiver; binaryAllowed = true }
        assertArrayEquals(large, (reader.next() as ProtocolFrame.Binary).body)
        assertEquals(plain.decodeToString(), (reader.next() as ProtocolFrame.Json).text)
        val changed = wire.copyOf().apply { this[lastIndex] = (last().toInt() xor 1).toByte() }
        for (invalid in listOf(plain + 10.toByte(), changed, wire.copyOf(5), wire.copyOf(wire.size - 1),
            receiver.seal(plain), sender.seal(plain + 10.toByte() + plain), byteArrayOf(PrivateFrames.MARKER, 0, -1, -1, -1, -1))) {
            assertThrows(Exception::class.java) {
                ProtocolStreamReader(invalid.inputStream()).apply { channel = receiver }.next()
            }
        }
    }

    @Test fun bluetoothOnlyAcceptsConnectableContinoidChannelsAndHonorsTimeouts() {
        fun port(suffix: String, connectable: Boolean = true) = BluetoothService.advertisedPort(
            connectable, sequenceOf(UUID.randomUUID(), UUID.fromString("c4a84c19-1467-43a0-8cb3-803c710d" + suffix)),
        )
        assertEquals(128, port("0080"))
        assertNull(port("007f"))
        assertNull(port("0100"))
        assertNull(port("00ff", false))
        assertTrue(SessionTier.BLUETOOTH.rank < SessionTier.LAN.rank)
        assertTrue(SessionTier.BLUETOOTH.rank > SessionTier.SOCKET.rank)
        val pipe = PipedInputStream()
        val output = PipedOutputStream(pipe)
        BluetoothInput(pipe, 100).use { input ->
            assertThrows(SocketTimeoutException::class.java) { input.read() }
            output.write(128)
            output.close()
            assertEquals(128, input.read())
            assertEquals(-1, input.read())
        }
    }
}
