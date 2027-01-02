package dev.continoid.android

import android.Manifest
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import androidx.annotation.RequiresApi
import java.util.UUID
import java.io.InputStream
import java.io.IOException
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.net.SocketTimeoutException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

internal object BluetoothService {
    private const val PREFIX = "c4a84c19-1467-43a0-8cb3-803c710d"
    fun port(uuid: UUID): Int? {
        val value = uuid.toString()
        if (!value.startsWith(PREFIX)) return null
        return value.takeLast(4).toInt(16).takeIf { it in 0x80..0xff }
    }

    fun advertisedPort(connectable: Boolean, services: Sequence<UUID>): Int? =
        if (connectable) services.firstNotNullOfOrNull(::port) else null

    data class Peer(val device: BluetoothDevice, val psm: Int)

    @RequiresApi(31)
    suspend fun find(context: Context): Peer? {
        check(context.checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED)
        check(context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED)
        val adapter = checkNotNull(context.getSystemService(BluetoothManager::class.java)?.adapter)
        val scanner = checkNotNull(adapter.bluetoothLeScanner)
        val found = CompletableDeferred<Peer>()
        val callback = object : ScanCallback() {
            private fun consider(result: ScanResult) {
                if (found.isCompleted) return
                val services = result.scanRecord?.serviceUuids ?: return
                val psm = advertisedPort(result.isConnectable, services.asSequence().map { it.uuid }) ?: return
                found.complete(Peer(result.device, psm))
            }

            override fun onScanResult(callbackType: Int, result: ScanResult) {
                consider(result)
            }

            override fun onBatchScanResults(results: MutableList<ScanResult>) {
                results.forEach(::consider)
            }

            override fun onScanFailed(errorCode: Int) {
                if (found.completeExceptionally(IllegalStateException("Bluetooth scan failed"))) {
                    android.util.Log.w("Continoid", "BLUETOOTH scan failed code=$errorCode")
                }
            }
        }
        // The UUID suffix varies with the Mac's PSM. Match it in the foreground
        // callback so discovery does not depend on controller UUID masking.
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
            .setLegacy(!adapter.isLeExtendedAdvertisingSupported)
            .build()
        return try {
            scanner.startScan(null, settings, callback)
            withTimeoutOrNull(20_000) { found.await() }
        } finally {
            found.cancel()
            scanner.stopScan(callback)
        }
    }

    @RequiresApi(31)
    suspend fun open(context: Context, timeout: Long): BluetoothTransport? {
        val peer = find(context) ?: return null
        check(context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED)
        val socket = peer.device.createL2capChannel(peer.psm)
        try {
            withTimeout(30_000) {
                // connect() blocks on this IO worker. Closing the socket interrupts it
                // on cancellation, including a timeout during system pairing.
                suspendCancellableCoroutine<Unit> { continuation ->
                    continuation.invokeOnCancellation { runCatching { socket.close() } }
                    continuation.resumeWith(runCatching { socket.connect() })
                }
            }
            return BluetoothTransport(socket, timeout)
        } catch (failure: Throwable) {
            runCatching { socket.close() }
            throw failure
        }
    }
}

internal class BluetoothTransport(private val socket: android.bluetooth.BluetoothSocket, timeout: Long) : java.io.Closeable {
    val output = socket.outputStream
    val input = BluetoothInput(socket.inputStream, timeout)

    override fun close() {
        input.close()
        socket.close()
    }
}

/** BluetoothSocket lacks SO_TIMEOUT. A bounded reader lets the existing heartbeat and
 * handshake deadlines run even when the remote has gone silent mid-frame. */
internal class BluetoothInput(private val source: InputStream, private val timeout: Long) : InputStream() {
    private val queue = ArrayBlockingQueue<ByteArray>(16)
    private val eof = ByteArray(0)
    private var current = eof
    private var offset = 0
    @Volatile private var closed = false
    private val reader = kotlin.concurrent.thread(name = "continoid-ble-reader", isDaemon = true) {
        try {
            val buffer = ByteArray(4096)
            while (!closed) {
                val count = source.read(buffer)
                if (count < 0) break
                if (count > 0) queue.put(buffer.copyOf(count))
            }
        } catch (_: IOException) {
            // Wake the session with EOF after it consumes any buffered data.
        } catch (_: InterruptedException) {
            return@thread
        }
        if (!closed) runCatching { queue.put(eof) }
    }

    override fun read(): Int {
        val one = ByteArray(1)
        return if (read(one, 0, 1) < 0) -1 else one[0].toInt() and 255
    }

    override fun read(bytes: ByteArray, start: Int, length: Int): Int {
        if (length == 0) return 0
        if (closed) return -1
        if (offset == current.size) {
            current = queue.poll(timeout, TimeUnit.MILLISECONDS) ?: throw SocketTimeoutException()
            offset = 0
            if (current === eof) {
                closed = true
                return -1
            }
        }
        val size = minOf(length, current.size - offset)
        current.copyInto(bytes, start, offset, offset + size)
        offset += size
        return size
    }

    override fun close() {
        closed = true
        reader.interrupt()
        queue.clear()
        queue.offer(eof)
        runCatching { source.close() }
    }
}
