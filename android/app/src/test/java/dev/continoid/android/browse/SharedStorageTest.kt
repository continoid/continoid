package dev.continoid.android.browse

import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.continoid.android.browse.engine.BrowseHarness
import dev.continoid.android.folders.*
import java.io.IOException
import java.nio.file.Files
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(sdk = [35], application = android.app.Application::class)
class SharedStorageTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun nestedFilesAreReadOnlyAndConfined() {
        val root = temp.newFolder("storage")
        val docs = root.resolve("Documents").apply { mkdir() }
        docs.resolve("a b.txt").writeText("example")
        Files.createSymbolicLink(root.resolve("escape").toPath(), temp.root.toPath())
        var granted = true
        val store = SharedStorage(root) { granted }
        assertEquals("Documents", store.children("").single().name)
        val entry = store.entries("Documents").single()
        assertEquals(7L, entry.size)
        assertEquals("example", store.openInput(entry.id).bufferedReader().use { it.readText() })
        assertThrows(IOException::class.java) { store.entries("escape") }
        assertThrows(IOException::class.java) { store.entries("..") }
        assertThrows(IOException::class.java) { store.delete(entry.id) }
        granted = false
        assertThrows(IOException::class.java) { store.openInput(entry.id) }
    }

    @Test fun cachedPagesRequireCurrentPermission() {
        val phone = BrowseHarness(writable = true)
        val fields = JSONObject().put("placeId", SHARED_STORAGE_ID).put("path", "")
        fun page() = phone.answer(phone.request(BrowseKinds.PLACES_FILES, JSONObject(fields.toString())))!!
        assertEquals(FolderKinds.PLACES_ERROR, page().first)
        phone.sharedStorage = PlaceRef(SHARED_STORAGE_ID, "Internal storage", true, { phone.pictures })
        assertFalse(page().second.getBoolean("writable"))
        assertNull(phone.places.place(SHARED_STORAGE_ID))
        phone.sharedStorage = null
        fields.put("cursor", "o1")
        assertEquals(FolderKinds.PLACES_ERROR, page().first)
    }
}
