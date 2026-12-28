package dev.continoid.android.dialer

import android.app.Application
import android.database.MatrixCursor
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(sdk = [35], application = Application::class)
class DialerProviderPageTest {
    private fun cursor() = MatrixCursor(arrayOf("id", "name", "number", "type", "label", "starred")).apply {
        for (id in 1..25) {
            addRow(arrayOf<Any>(id, "Contact $id", "100$id", 2, "", if (id == 9) 1 else 0))
            if (id == 20) addRow(arrayOf<Any>(id, "Contact $id", "200$id", 3, "", 0))
        }
    }

    @Test fun browsePreservesOrderAndDoesNotSplitMultipleNumbersAtThePageBoundary() {
        val provider = DialerProvider(ApplicationProvider.getApplicationContext())
        val first = provider.readContactPage(cursor(), 0)
        assertEquals((1L..20L).toList(), first.contacts.map { it.id })
        assertEquals(2, first.contacts.last().numbers.size)
        assertEquals(21, first.nextOffset)
        val last = provider.readContactPage(cursor(), first.nextOffset)
        assertEquals((21L..25L).toList(), last.contacts.map { it.id })
        assertNull(last.nextOffset)
        assertEquals(9L, provider.readContactPage(cursor(), null).contacts.first().id)
    }
}
