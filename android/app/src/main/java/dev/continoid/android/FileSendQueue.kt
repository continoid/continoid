package dev.continoid.android

internal const val FILES_PARALLEL_FEATURE_KEY = "files_parallel_draft1"
internal const val PARALLEL_FILE_CAPACITY = 4

/** Starts outgoing files in queue order, with a bounded number active at once. */
internal class FileSendQueue<T> {
    private val pending = ArrayDeque<Pair<String, T>>()
    private val active = linkedSetOf<String>()

    @Synchronized fun currentId(): String? = active.firstOrNull()

    @Synchronized fun pendingIds(): List<String> = pending.map { it.first }

    @Synchronized fun isEmpty(): Boolean = active.isEmpty() && pending.isEmpty()

    @Synchronized fun enqueue(id: String, item: T) {
        if (id in active || pending.any { it.first == id }) return
        pending.addLast(id to item)
    }

    @Synchronized fun startNext(capacity: Int = 1): Pair<String, T>? {
        if (active.size >= capacity) return null
        val next = pending.removeFirstOrNull() ?: return null
        active += next.first
        return next
    }

    /** Capture this queue before dispatch. Row cleanup may discard transfer metadata before completion. */
    fun dispatchNext(start: (String, T, () -> Unit) -> Unit, advance: () -> Unit, capacity: Int = 1) {
        while (true) {
            val (id, item) = startNext(capacity) ?: return
            start(id, item) { if (finish(id)) advance() }
        }
    }

    /** Marks the current file as done. Returns false when the ID is not the current file. */
    @Synchronized fun finish(id: String): Boolean = active.remove(id)

    /** Removes a file that has not started yet. */
    @Synchronized fun removePending(id: String): Boolean = pending.removeAll { it.first == id }

    /** Removes every file that has not started yet and returns their IDs in queue order. */
    @Synchronized fun removeAllPending(): List<String> = pendingIds().also { pending.clear() }

    /** Forgets the current and waiting files and returns their IDs, current file first. */
    @Synchronized fun removeAll(): List<String> = (active.toList() + pendingIds()).also {
        active.clear()
        pending.clear()
    }
}

/** Transfers that get an ongoing notification: running ones only. Queued files wait silently until they start. */
internal fun notifiableTransfers(transfers: Map<String, FileTransferState>): List<FileTransferState> =
    transfers.values.filter { it.active && !it.queued }
