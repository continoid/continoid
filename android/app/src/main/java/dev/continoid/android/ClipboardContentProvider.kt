package dev.continoid.android

import android.content.ClipDescription
import android.content.ContentProvider
import android.content.ContentResolver
import android.content.ContentValues
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.OutputStream
import java.util.concurrent.Executor
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** One pipe a pasting app reads from while the data arrives from the Mac. */
internal interface ClipPipe {
    val readSide: ParcelFileDescriptor
    val output: OutputStream
    fun finish()
    fun fail(message: String)
}

internal fun interface ClipPipeFactory {
    fun create(): ClipPipe
}

/** createReliablePipe, so a failure reaches the reader as an error instead of a short file. */
internal object ReliableClipPipeFactory : ClipPipeFactory {
    override fun create(): ClipPipe {
        val (read, write) = ParcelFileDescriptor.createReliablePipe()
        val closed = AtomicBoolean(false)
        val rawOutput = FileOutputStream(write.fileDescriptor)
        return object : ClipPipe {
            override val readSide = read
            override val output: OutputStream = object : OutputStream() {
                override fun write(b: Int) = rawOutput.write(b)
                override fun write(b: ByteArray, off: Int, len: Int) = rawOutput.write(b, off, len)
                override fun flush() = rawOutput.flush()
                override fun close() = finish()
            }
            override fun finish() {
                if (!closed.compareAndSet(false, true)) return
                runCatching { rawOutput.flush() }
                runCatching { write.close() }
            }
            override fun fail(message: String) {
                if (!closed.compareAndSet(false, true)) return
                runCatching { write.closeWithError(message) }.onFailure { runCatching { write.close() } }
            }
        }
    }
}

/**
 * Serves clips from the Mac to the app that pastes them: content://${applicationId}.clipboard/
 * <offerId>/<index>/<name>. Not exported; the clipboard grants a pasting app temporary read
 * access to the URIs on the clip. Cached items open as files; lazy items stream through a pipe
 * while they arrive. Thumbnail requests never start a transfer.
 */
class ClipboardContentProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    private fun backend(): ClipProviderBackend? = backendOverride ?: runCatching {
        (context?.applicationContext as? ContinoidApplication)?.takeIf { it.isPrimaryUser }?.pairing?.clipboardInbox
    }.getOrNull()

    private fun item(uri: Uri): Pair<String, Int>? {
        val segments = uri.pathSegments
        if (segments.size < 2) return null
        val offerId = segments[0].takeIf(::isUuid) ?: return null
        val index = segments[1].toIntOrNull()?.takeIf { it in 0 until ClipLimits.MAX_ITEMS } ?: return null
        return offerId to index
    }

    private fun describe(uri: Uri): ClipItemInfo? = item(uri)?.let { (offerId, index) -> backend()?.describe(offerId, index) }

    override fun getType(uri: Uri): String? = describe(uri)?.mime

    override fun getStreamTypes(uri: Uri, mimeTypeFilter: String): Array<String>? =
        getType(uri)?.takeIf { ClipDescription.compareMimeTypes(it, mimeTypeFilter) }?.let { arrayOf(it) }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? {
        val info = describe(uri) ?: return null
        val columns = projection?.takeIf { it.isNotEmpty() } ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(columns, 1).apply {
            addRow(columns.map { column ->
                when (column) {
                    OpenableColumns.DISPLAY_NAME -> info.name
                    OpenableColumns.SIZE -> info.size
                    MIME_TYPE_COLUMN -> info.mime
                    else -> null
                }
            })
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Read only")
        return open(uri, allowFetch = true)
    }

    override fun openTypedAssetFile(uri: Uri, mimeTypeFilter: String, opts: Bundle?): AssetFileDescriptor? {
        // A thumbnail (the clipboard preview, a keyboard's suggestion strip) must not pull a 2 GB
        // item from the Mac; it gets the data only when it is already here.
        if (opts?.containsKey(ContentResolver.EXTRA_SIZE) == true) {
            return AssetFileDescriptor(open(uri, allowFetch = false), 0, AssetFileDescriptor.UNKNOWN_LENGTH)
        }
        return super.openTypedAssetFile(uri, mimeTypeFilter, opts)
    }

    private fun open(uri: Uri, allowFetch: Boolean): ParcelFileDescriptor {
        val (offerId, index) = item(uri) ?: throw FileNotFoundException("Unknown clipboard item")
        val backend = backend() ?: throw FileNotFoundException("Continoid is not running")
        return when (val result = backend.open(offerId, index, allowFetch)) {
            is ClipOpen.Cached -> ParcelFileDescriptor.open(result.file, ParcelFileDescriptor.MODE_READ_ONLY)
            is ClipOpen.Failed -> throw FileNotFoundException(failureMessage(result.code))
            is ClipOpen.Streaming -> {
                val pipe = pipeFactory.create()
                val submitted = try {
                    executor.execute {
                        var settled = false
                        try {
                            result.stream.copyTo(pipe.output)
                            settled = true
                            pipe.finish()
                        } catch (error: ClipStreamException) {
                            settled = true
                            pipe.fail(failureMessage(error.code))
                        } catch (_: Exception) {
                            // The reading app went away; the transfer itself carries on into the cache.
                            settled = true
                            pipe.fail(failureMessage(ClipErrorCode.CANCELLED))
                        } finally {
                            if (!settled) pipe.fail(failureMessage(ClipErrorCode.UNAVAILABLE))
                        }
                    }
                    true
                } catch (_: java.util.concurrent.RejectedExecutionException) {
                    false
                } catch (error: Throwable) {
                    pipe.fail(failureMessage(ClipErrorCode.UNAVAILABLE))
                    runCatching { pipe.readSide.close() }
                    throw error
                }
                if (!submitted) {
                    pipe.fail(failureMessage(ClipErrorCode.UNAVAILABLE))
                    runCatching { pipe.readSide.close() }
                    throw FileNotFoundException("Too many concurrent clipboard streams")
                }
                pipe.readSide
            }
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    internal companion object {
        const val MIME_TYPE_COLUMN = "mime_type"

        /** Tests replace the inbox, the pipe and the thread the copy runs on. */
        @Volatile var backendOverride: ClipProviderBackend? = null
        @Volatile var pipeFactory: ClipPipeFactory = ReliableClipPipeFactory
        @Volatile var executor: Executor = ThreadPoolExecutor(
            MAX_PIPE_THREADS,
            MAX_PIPE_THREADS,
            60L,
            TimeUnit.SECONDS,
            LinkedBlockingQueue(MAX_QUEUED_PIPES),
            { runnable -> Thread(runnable, "continoid-clipboard-pipe").apply { isDaemon = true } },
            ThreadPoolExecutor.AbortPolicy(),
        ).apply { allowCoreThreadTimeOut(true) }
        private const val MAX_PIPE_THREADS = 8
        private const val MAX_QUEUED_PIPES = 32

        fun failureMessage(code: String): String = when (code) {
            ClipErrorCode.NOT_CONNECTED -> "The other device is not connected"
            ClipErrorCode.CHANGED -> "The copy changed on the other device"
            ClipErrorCode.EXPIRED, ClipErrorCode.SUPERSEDED -> "Something newer was copied"
            ClipErrorCode.TOO_LARGE -> "Too large"
            ClipErrorCode.DISABLED -> "Clipboard is turned off on the other device"
            ClipErrorCode.TIMEOUT -> "The other device did not respond"
            ClipErrorCode.CANCELLED -> "Cancelled"
            else -> "Not available"
        }
    }
}
