package dev.continoid.android.dialer

import android.app.Application
import android.database.MatrixCursor
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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

    @Test fun browseRewindsMultiNumberContactSplitAtRowLimit() {
        val provider = DialerProvider(ApplicationProvider.getApplicationContext())
        val rows = MatrixCursor(arrayOf("id", "name", "number", "type", "label", "starred")).apply {
            // 19 contacts x 10 numbers = 190 rows (under CONTACTS_MAX = 20).
            for (i in 1..19) {
                for (n in 1..10) {
                    addRow(arrayOf<Any>(i, "Contact $i", "100$i$n", 2, "", 0))
                }
            }
            // Contact 20 spans ROWS_READ_MAX (200): rows 190..201 (12 numbers).
            for (n in 1..12) {
                addRow(arrayOf<Any>(20, "Multi 20", "500$n", 2, "", 0))
            }
            addRow(arrayOf<Any>(21, "Contact 21", "2000", 2, "", 0))
        }
        val first = provider.readContactPage(rows, 0)
        assertEquals(190, first.nextOffset)
        assertEquals((1L..19L).toList(), first.contacts.map { it.id })
        val second = provider.readContactPage(rows, first.nextOffset)
        val multi = second.contacts.first { it.id == 20L }
        assertEquals(DialerLimits.NUMBERS_MAX, multi.numbers.size)
        assertTrue(second.contacts.any { it.id == 21L })
        assertNull(second.nextOffset)
    }
}
