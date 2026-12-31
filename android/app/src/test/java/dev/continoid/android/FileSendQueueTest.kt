package dev.continoid.android

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FileSendQueueTest {
    @Test fun parallelSendsFillFourSlotsAndAdvanceOnlyForAFinishedFile() {
        val queue = FileSendQueue<String>()
        val completions = linkedMapOf<String, () -> Unit>()
        listOf("a", "b", "c", "d", "e").forEach { queue.enqueue(it, "$it.txt") }
        fun dispatch() {
            queue.dispatchNext({ id, _, done -> completions[id] = done }, ::dispatch, capacity = 4)
        }

        dispatch()
        assertEquals(listOf("a", "b", "c", "d"), completions.keys.toList())
        assertEquals(listOf("e"), queue.pendingIds())
        completions.getValue("b")()
        completions.getValue("b")()
        assertEquals(listOf("a", "b", "c", "d", "e"), completions.keys.toList())
        assertEquals(listOf("a", "c", "d", "e"), queue.removeAll())
    }

    @Test fun failedWaitingFileAdvancesExactlyOnceEvenWhenRowCleanupWins() = runBlocking {
        for (cleanupFirst in listOf(true, false)) {
            val queue = FileSendQueue<String>()
            val owners = mutableMapOf("a" to "mac", "b" to "mac")
            owners.keys.forEach { queue.enqueue(it, "$it.txt") }
            val started = mutableListOf<String>()
            lateinit var complete: () -> Unit
            fun dispatch() {
                queue.dispatchNext({ id, _, done ->
                    started += id
                    complete = done
                }, ::dispatch)
            }
            dispatch()
            val finishFirst = complete
            val failurePublished = CompletableDeferred<Unit>()
            val cleaned = CompletableDeferred<Unit>()
            val completed = CompletableDeferred<Unit>()
            val worker = launch {
                failurePublished.complete(Unit)
                if (cleanupFirst) cleaned.await()
                finishFirst()
                completed.complete(Unit)
            }
            failurePublished.await()
            if (!cleanupFirst) completed.await()
            owners.remove("a")
            cleaned.complete(Unit)
            worker.join()
            finishFirst()
            assertEquals(listOf("a", "b"), started)
            assertEquals("b", queue.currentId())
            complete()
            assertTrue(queue.isEmpty())
        }
    }

    @Test fun filesStartOneAfterAnotherInSelectionOrder() {
        val queue = FileSendQueue<String>()
        queue.enqueue("a", "first.txt")
        queue.enqueue("b", "second.txt")

        assertEquals("a" to "first.txt", queue.startNext())
        assertNull(queue.startNext())
        assertEquals(listOf("b"), queue.pendingIds())

        assertTrue(queue.finish("a"))
        assertEquals("b" to "second.txt", queue.startNext())
        assertTrue(queue.finish("b"))
        assertNull(queue.startNext())
        assertTrue(queue.isEmpty())
    }

    @Test fun finishingAnotherTransferDoesNotAdvanceTheQueue() {
        val queue = FileSendQueue<String>()
        queue.enqueue("a", "first.txt")
        queue.enqueue("b", "second.txt")
        queue.startNext()

        assertFalse(queue.finish("incoming"))
        assertFalse(queue.finish("b"))
        assertEquals("a", queue.currentId())
        assertTrue(queue.finish("a"))
        assertFalse(queue.finish("a"))
    }

    @Test fun cancellingAWaitingFileKeepsTheRest() {
        val queue = FileSendQueue<String>()
        listOf("a", "b", "c").forEach { queue.enqueue(it, "$it.txt") }
        queue.startNext()

        assertTrue(queue.removePending("b"))
        assertFalse(queue.removePending("a"))
        assertEquals("a", queue.currentId())
        assertEquals(listOf("c"), queue.pendingIds())
    }

    @Test fun cancellingTheRemainingQueueLeavesTheCurrentFile() {
        val queue = FileSendQueue<String>()
        listOf("a", "b", "c").forEach { queue.enqueue(it, "$it.txt") }
        queue.startNext()

        assertEquals(listOf("b", "c"), queue.removeAllPending())
        assertEquals("a", queue.currentId())
        assertTrue(queue.finish("a"))
        assertNull(queue.startNext())
    }

    @Test fun interruptionForgetsCurrentAndWaitingFiles() {
        val queue = FileSendQueue<String>()
        listOf("a", "b").forEach { queue.enqueue(it, "$it.txt") }
        queue.startNext()

        assertEquals(listOf("a", "b"), queue.removeAll())
        assertTrue(queue.isEmpty())
        assertFalse(queue.finish("a"))
    }

    @Test fun duplicateIdsAreIgnored() {
        val queue = FileSendQueue<String>()
        queue.enqueue("a", "first.txt")
        queue.enqueue("a", "again.txt")
        queue.startNext()
        queue.enqueue("a", "again.txt")

        assertEquals(emptyList<String>(), queue.pendingIds())
    }

    @Test fun queuedFilesPostNoNotificationUntilTheyStart() {
        val transfers = (1..50).associate { index ->
            "q$index" to FileTransferState("q$index", "file$index.txt", "Queued", active = true, progressPercent = null, queued = true)
        } + ("running" to FileTransferState("running", "now.txt", "Sending now.txt: 10%", active = true, progressPercent = 10)) +
            ("done" to FileTransferState("done", "old.txt", "old.txt saved on Mac", active = false, progressPercent = null))

        assertEquals(listOf("running"), notifiableTransfers(transfers).map { it.id })
    }

    @Test fun liveCardsShowRunningFirstThenTheQueueInOrder() {
        val transfers = listOf(
            FileTransferState("b", "b", "Queued", active = true, progressPercent = null, startedAtMillis = 2, queued = true),
            FileTransferState("a", "a", "Sending a: 5%", active = true, progressPercent = 5, startedAtMillis = 1),
            FileTransferState("c", "c", "Queued", active = true, progressPercent = null, startedAtMillis = 3, queued = true),
        ).associateBy { it.id }

        assertEquals(listOf("a", "b", "c"), dev.continoid.android.ui.liveTransfers(transfers).map { it.id })
        assertTrue(dev.continoid.android.ui.showsCancelAll(transfers.values))
        assertFalse(dev.continoid.android.ui.showsCancelAll(listOf(transfers.getValue("a"))))
    }
}
