package dev.continoid.android

import android.content.ClipboardManager
import android.content.Context
import android.os.SystemClock
import java.io.BufferedReader
import java.io.InputStreamReader
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** How the optional background clipboard source is doing, shown as one status line in Settings. */
enum class BackgroundClipboardStatus { OFF, WAITING_FOR_SETUP, READY, DENIED }

/**
 * A seam for an optional source of clipboard changes that works while Continoid is closed. The
 * foreground listener and the one-tap sends cover the supported paths; this interface lets an
 * advanced, opt-in source be added without touching the rest. [LogcatClipboardSource] is the only
 * implementation today (KDE Connect's READ_LOGS workaround).
 */
interface ClipboardChangeSource {
    val status: StateFlow<BackgroundClipboardStatus>
    fun start()
    fun stop()
}

private val BRIEF_LOG_LINE = Regex("""^[VDIWEFA]/([^(\s]+)(?:\(\s*\d+\))?:\s*(.*)$""")
private val THREADTIME_LOG_LINE = Regex("""^\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\.\d+\s+\d+\s+\d+\s+[VDIWEFA]\s+([^:\s]+)\s*:\s*(.*)$""")
private val TAG_LOG_LINE = Regex("""^[VDIWEFA]\s+([^:\s]+)\s*:\s*(.*)$""")

/** Matches Android's ClipboardService denial line for our package, not arbitrary app logs. */
internal fun isClipboardDenialLine(line: String, packageName: String): Boolean {
    // Supports `-v brief` ("W/ClipboardService(123): ..."), `-v threadtime` ("MM-DD HH:MM:SS.mmm PID TID W ClipboardService: ..."),
    // and `-v tag` ("W ClipboardService: ...").
    val match = BRIEF_LOG_LINE.matchEntire(line)
        ?: THREADTIME_LOG_LINE.matchEntire(line)
        ?: TAG_LOG_LINE.matchEntire(line)
        ?: return false
    val tag = match.groupValues[1]
    val message = match.groupValues[2]
    if (!tag.equals("ClipboardService", ignoreCase = true)) return false
    val target = "Denying clipboard access to $packageName"
    val idx = message.indexOf(target, ignoreCase = true)
    if (idx < 0) return false
    val after = idx + target.length
    return after == message.length || !(message[after].isLetterOrDigit() || message[after] == '.' || message[after] == '_')
}

/** Folds a burst of matches into one action within [windowMillis]. Pure, so it is unit tested. */
internal class Debouncer(private val windowMillis: Long) {
    private var lastFireMillis = Long.MIN_VALUE

    @Synchronized fun shouldFire(nowMillis: Long): Boolean {
        if (lastFireMillis != Long.MIN_VALUE && nowMillis - lastFireMillis < windowMillis) return false
        lastFireMillis = nowMillis
        return true
    }
}

/**
 * The optional background clipboard source (off by default). KDE Connect's approach: with a one-time
 * ADB grant of READ_LOGS (and SYSTEM_ALERT_WINDOW to start an activity from the background), register
 * a clip-change listener and read system logs for the line that denies our own read attempt. On a
 * match, start a transparent, excluded-from-recents activity that reads the clipboard once it has
 * window focus and hands it to the same send path, with the same skip rules. No log content is ever
 * stored, logged or forwarded.
 *
 * This cannot be verified without a device and an ADB grant; the line matcher and debounce are the
 * unit-tested parts.
 */
class LogcatClipboardSource(
    private val context: Context,
    private val packageName: String,
    private val hasLogPermission: () -> Boolean,
    private val onClipboardChangeDenied: () -> Unit,
) : ClipboardChangeSource {
    private val mutableStatus = MutableStateFlow(BackgroundClipboardStatus.OFF)
    override val status: StateFlow<BackgroundClipboardStatus> = mutableStatus.asStateFlow()
    private val debouncer = Debouncer(DEBOUNCE_MILLIS)
    private val clipboard = context.getSystemService(ClipboardManager::class.java)

    @Volatile private var running = false
    private var activeRun: java.util.concurrent.atomic.AtomicBoolean? = null
    private var worker: Thread? = null
    @Volatile private var process: Process? = null

    // A copy triggers a read attempt; in the background the system denies it and logs the denial,
    // which the log reader below catches. Reading never succeeds here, so nothing is leaked.
    private val clipListener = ClipboardManager.OnPrimaryClipChangedListener {
        runCatching { clipboard.primaryClip }
    }

    @Synchronized
    override fun start() {
        if (running) return
        if (!hasLogPermission()) {
            mutableStatus.value = BackgroundClipboardStatus.WAITING_FOR_SETUP
            return
        }
        val active = java.util.concurrent.atomic.AtomicBoolean(true)
        activeRun = active
        running = true
        runCatching { clipboard.addPrimaryClipChangedListener(clipListener) }
        worker = Thread({ readLogs(active) }, "continoid-clipboard-logcat").apply { isDaemon = true; start() }
    }

    override fun stop() {
        val thread: Thread?
        synchronized(this) {
            running = false
            activeRun?.set(false)
            activeRun = null
            runCatching { clipboard.removePrimaryClipChangedListener(clipListener) }
            process?.destroy()
            process = null
            thread = worker
            worker = null
            thread?.interrupt()
            mutableStatus.value = BackgroundClipboardStatus.OFF
        }
        if (thread != null && thread !== Thread.currentThread()) {
            runCatching { thread.join(STOP_JOIN_MILLIS) }
        }
    }

    private fun readLogs(active: java.util.concurrent.atomic.AtomicBoolean) {
        var backoffMillis = INITIAL_BACKOFF_MILLIS
        while (active.get()) {
            val started = SystemClock.elapsedRealtime()
            val exited = runCatching {
                // -T 1 starts at the newest line, so only new denials are read.
                val proc = ProcessBuilder("/system/bin/logcat", "-T", "1", "-v", "brief").redirectErrorStream(true).start()
                try {
                    val shouldRead = synchronized(this) {
                        if (!active.get()) {
                            false
                        } else {
                            process = proc
                            mutableStatus.value = BackgroundClipboardStatus.READY
                            true
                        }
                    }
                    if (!shouldRead) return@runCatching
                    BufferedReader(InputStreamReader(proc.inputStream)).use { reader ->
                        while (active.get()) {
                            val line = reader.readLine() ?: break
                            if (isClipboardDenialLine(line, packageName) && debouncer.shouldFire(SystemClock.elapsedRealtime())) {
                                onClipboardChangeDenied()
                            }
                        }
                    }
                } finally {
                    synchronized(this) {
                        if (process === proc) process = null
                    }
                    proc.destroy()
                }
            }.isSuccess
            if (!active.get()) break
            // A quick failure right after a granted start means the Android 13+ log prompt was denied.
            if (!exited || SystemClock.elapsedRealtime() - started < DENIED_THRESHOLD_MILLIS) {
                mutableStatus.value = BackgroundClipboardStatus.DENIED
            }
            try {
                Thread.sleep(backoffMillis)
            } catch (_: InterruptedException) {
                break
            }
            backoffMillis = (backoffMillis * 2).coerceAtMost(MAX_BACKOFF_MILLIS)
        }
    }

    private companion object {
        const val DEBOUNCE_MILLIS = 500L
        const val INITIAL_BACKOFF_MILLIS = 1_000L
        const val MAX_BACKOFF_MILLIS = 30_000L
        const val DENIED_THRESHOLD_MILLIS = 1_500L
        const val STOP_JOIN_MILLIS = 500L
    }
}
