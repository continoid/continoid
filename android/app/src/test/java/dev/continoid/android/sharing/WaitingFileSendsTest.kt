package dev.continoid.android.sharing

import android.app.Application
import androidx.core.content.FileProvider
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class WaitingFileSendsTest {
    @Before
    fun attachProviderToCurrentApplication() {
        // Each Robolectric test gets new files/cache directories. Attach the manifest provider
        // before getUriForFile so AndroidX refreshes its process-wide cache of configured roots.
        val app = ApplicationProvider.getApplicationContext<Application>()
        requireNotNull(app.contentResolver.acquireContentProviderClient("${app.packageName}.fileprovider")).close()
    }

    @Test
    fun stagingFailureLeavesNoPartialCopiesAndCanBeRetried() = runBlocking {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val first = File(app.cacheDir, "camera/first.txt")
        val second = File(app.cacheDir, "camera/second.txt")
        first.parentFile?.mkdirs()
        first.writeText("first")
        val sources = listOf(first, second).map { file ->
            FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", file) to file.name
        }
        val queue = WaitingFileSends(app)
        assertTrue(queue.stage(sources, "a").isEmpty())
        assertTrue(queue.entries.isEmpty())
        assertTrue(File(app.filesDir, "waiting-file-sends").listFiles().isNullOrEmpty())
        second.writeText("now accessible")
        val staged = queue.stage(sources, "a")
        assertEquals(2, staged.size)
        staged.forEach(queue::delete)
    }

    @Test
    fun removingAMixedBatchPersistsBeforeCallbacksAndDoesNotAffectAnotherMac() = runBlocking {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val source = File(app.cacheDir, "camera/file.txt")
        source.parentFile?.mkdirs()
        source.writeText("copy")
        val uri = FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", source)
        val queue = WaitingFileSends(app)
        val waiting = queue.stage(listOf(uri to "one"), "mac").single()
        val live = queue.stage(listOf(uri to "two"), "mac").single().copy(attempted = true)
        val other = queue.stage(listOf(uri to "three"), "other").single()
        assertTrue(queue.replace(listOf(waiting, live, other)))
        val stopped = mutableListOf<String>()
        val ids = setOf(waiting.id, live.id)
        assertTrue(queue.remove(ids) {
            assertEquals(listOf(other), WaitingFileSends(app).entries)
            stopped += it.id
            queue.delete(it)
        })
        assertTrue(queue.remove(ids) { error("Already stopped") })
        assertEquals(ids.toList(), stopped)
        assertTrue(source.isFile)
        assertEquals(listOf(other), queue.entries)
        queue.delete(other)
        assertTrue(WaitingFileSends(app).entries.isEmpty())
    }

    @Test
    fun longNamesKeepTheirExtensionAndMimeTypeAcrossReload() = runBlocking {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val file = File(app.cacheDir, "camera/source.pdf")
        file.parentFile?.mkdirs()
        file.writeText("test")
        val uri = FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", file)
        val names = listOf("a".repeat(120) + ".pdf", "📄".repeat(150) + ".pdf")
        val queue = WaitingFileSends(app)
        val staged = queue.stage(names.map { uri to it }, "mac")
        assertEquals(2, staged.size)
        assertTrue(queue.replace(staged))
        val reopened = WaitingFileSends(app)
        assertEquals(staged, reopened.entries)
        assertEquals(names.first(), staged.first().name)
        assertEquals("📄".repeat(62) + ".pdf", staged.last().name)
        reopened.entries.forEach {
            val copy = requireNotNull(reopened.uri(it))
            assertEquals("application/pdf", app.contentResolver.getType(copy))
            assertEquals(it.name, copy.lastPathSegment)
        }
        assertTrue(reopened.remove(staged.map { it.id }.toSet(), reopened::delete))
    }

    @Test
    fun queuedFileSurvivesSourceRemovalAndLedgerReload() = runBlocking {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val source = File(app.cacheDir, "camera/original.txt")
        source.parentFile?.mkdirs()
        source.writeText("Original bytes")
        val sourceUri = FileProvider.getUriForFile(app, "${app.packageName}.fileprovider", source)

        val queue = WaitingFileSends(app)
        val item = queue.stage(listOf(sourceUri to "original.txt"), "work-mac").single()
        assertTrue(queue.replace(listOf(item)))
        assertTrue(source.delete())

        val reopened = WaitingFileSends(app)
        val waiting = reopened.entries.single()
        assertEquals("work-mac", waiting.deviceId)
        assertFalse(waiting.attempted)
        val staged = requireNotNull(reopened.uri(waiting))
        assertEquals("Original bytes", app.contentResolver.openInputStream(staged)?.bufferedReader()?.use { it.readText() })

        assertTrue(reopened.replace(listOf(waiting.copy(attempted = true))))
        assertTrue(WaitingFileSends(app).entries.single().attempted)
        assertTrue(reopened.replace(emptyList()))
        reopened.delete(waiting)
        assertNull(reopened.uri(waiting))
    }
}
