package dev.continoid.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FreshScreenshotTest {
    private val now = 1_790_000_000_000L

    private fun shot(
        id: Long,
        ageMillis: Long,
        relativePath: String? = "DCIM/Screenshots/",
        bucket: String? = "Screenshots",
        dataPath: String? = null,
        size: Long = 420_000,
        pending: Boolean = false,
        dateTakenMillis: Long = 0,
    ) = ScreenshotRow(
        id = id,
        relativePath = relativePath,
        bucket = bucket,
        dataPath = dataPath,
        dateAddedSeconds = (now - ageMillis) / 1000,
        dateTakenMillis = dateTakenMillis,
        size = size,
        pending = pending,
        mime = "image/png",
        name = "Screenshot_$id.png",
    )

    @Test
    fun screenshotsFolderMatchesOxygenOsPathsCaseInsensitively() {
        assertTrue(isScreenshotsFolder("DCIM/Screenshots/", null, null))
        assertTrue(isScreenshotsFolder("Pictures/Screenshots/", null, null))
        assertTrue(isScreenshotsFolder("pictures/SCREENSHOTS", null, null))
        assertTrue(isScreenshotsFolder(null, "screenshots", null))
        assertTrue(isScreenshotsFolder(null, null, "/storage/emulated/0/Pictures/Screenshots/Screenshot_1.png"))
        assertFalse(isScreenshotsFolder("DCIM/Camera/", "Camera", null))
        assertFalse(isScreenshotsFolder("Pictures/WhatsApp/", "WhatsApp", "/storage/emulated/0/Pictures/Screenshots.png"))
        assertFalse(isScreenshotsFolder("Pictures/Screenshots-old/", "Screenshots-old", null))
    }

    @Test
    fun dateTakenGivesMillisecondsOnlyWhenItAgreesWithDateAdded() {
        val added = shot(1, ageMillis = 20_000)
        val precise = added.copy(dateTakenMillis = added.dateAddedSeconds * 1000 + 700)
        assertEquals(added.dateAddedSeconds * 1000 + 700, precise.timeMillis)
        // EXIF in the wrong time zone: ignore it.
        val wrongZone = added.copy(dateTakenMillis = added.dateAddedSeconds * 1000 + 5L * 60 * 60 * 1000)
        assertEquals(added.dateAddedSeconds * 1000, wrongZone.timeMillis)
    }
}
