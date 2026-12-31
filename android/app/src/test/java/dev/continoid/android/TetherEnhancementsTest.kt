package dev.continoid.android

import android.app.Application
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class TetherEnhancementsTest {
    @Test
    fun batteryTelemetryMathNormalisesCurrentPowerAndEta() {
        assertEquals(2_500, BatteryTelemetryMath.normaliseCurrentMa(-2_500, "realme"))
        assertEquals(-450, BatteryTelemetryMath.normaliseCurrentMa(450, "OnePlus"))
        assertEquals(1_800, BatteryTelemetryMath.normaliseCurrentMa(1_800_000, "Google"))
        assertNull(BatteryTelemetryMath.normaliseCurrentMa(0, "Google"))
        assertNull(BatteryTelemetryMath.normaliseCurrentMa(Int.MIN_VALUE, "OPPO"))

        assertEquals(10_000, BatteryTelemetryMath.powerMw(2_500, 4_000))
        assertNull(BatteryTelemetryMath.powerMw(-500, 3_900))
        assertEquals(18_000, BatteryTelemetryMath.chargerMw(2_000_000, 9_000_000))

        assertEquals(60, BatteryTelemetryMath.minutesToFull(50, 2_500_000L, 2_500))
        assertNull(BatteryTelemetryMath.minutesToFull(100, 5_000_000L, 500))
        assertEquals(300, BatteryTelemetryMath.minutesToEmpty(50, 2_500_000L, -500))
        assertNull(BatteryTelemetryMath.minutesToEmpty(50, 2_500_000L, 500))
    }

    @Test
    fun decodeBatteryStatusReadsDetailsLeniently() {
        val valid = JSONObject()
            .put("level", 72)
            .put("isCharging", true)
            .put("plugged", true)
            .put("source", "ac")
            .put("currentMa", 3_100)
            .put("voltageMv", 4_120)
            .put("powerMw", 12_772)
            .put("chargerMw", 33_000)
            .put("tempDeciC", 315)
            .put("timeToFullMin", 42)
            .toString()
            .toByteArray(Charsets.UTF_8)
        val decoded = decodeBatteryStatus(valid)
        assertNotNull(decoded)
        assertEquals(true, decoded?.plugged)
        assertEquals("ac", decoded?.source)
        assertEquals(12_772, decoded?.powerMw)
        assertEquals(42, decoded?.timeToFullMin)

        val outOfRange = JSONObject()
            .put("level", 50)
            .put("isCharging", false)
            .put("source", "核")
            .put("voltageMv", 99_999)
            .put("powerMw", -10)
            .put("timeToEmptyMin", 99_999)
            .toString()
            .toByteArray(Charsets.UTF_8)
        val lenient = decodeBatteryStatus(outOfRange)
        assertNotNull(lenient)
        assertEquals(50, lenient?.level)
        assertNull(lenient?.source)
        assertNull(lenient?.voltageMv)
        assertNull(lenient?.powerMw)
        assertNull(lenient?.timeToEmptyMin)
    }

    @Test
    fun callDeclineSmsProtocolAndNumberSanitizer() {
        val reqId = "550e8400-e29b-41d4-a716-446655440000"
        val req = CallDeclineSmsRequest(reqId, "call-1", "On my way.")
        val decodedReq = decodeCallDeclineSmsRequest(req.toJson().toString().toByteArray(Charsets.UTF_8))
        assertEquals(req, decodedReq)

        assertNull(decodeCallDeclineSmsRequest(
            JSONObject().put("version", 1).put("requestId", reqId).put("notificationId", "c").put("message", "   ").toString().toByteArray(),
        ))

        val res = decodeCallDeclineSmsResult(
            JSONObject()
                .put("version", 1)
                .put("requestId", reqId)
                .put("notificationId", "call-1")
                .put("declined", true)
                .put("smsSent", false)
                .put("reason", "unknown_future_reason")
                .toString()
                .toByteArray(Charsets.UTF_8),
        )
        assertEquals(CallDeclineSmsRefusal.FAILED, res?.reason)

        assertEquals("+919876543210", sanitizeDeclineSmsNumber("+91 98765-43210"))
        assertEquals("5550100", sanitizeDeclineSmsNumber("tel:555-0100"))
        assertNull(sanitizeDeclineSmsNumber("*21*1234#"))
        assertNull(sanitizeDeclineSmsNumber("#31#5550100"))
        assertNull(sanitizeDeclineSmsNumber("12"))
    }

    @Test
    fun cameraMediaFolderAndFilterRules() {
        assertTrue(isCameraMediaFolder("DCIM/Camera/", "Camera", null))
        assertTrue(isCameraMediaFolder("dcim/camera/raw", "raw", null))
        assertTrue(isCameraMediaFolder(null, null, "/storage/emulated/0/DCIM/Camera/IMG_1.jpg"))
        assertFalse(isCameraMediaFolder("DCIM/Screenshots/", "Screenshots", null))
        assertFalse(isCameraMediaFolder("Pictures/Camera/", "Camera", null))

        val base = 1_700_000_000_000L
        val rows = (1L..25L).map { id ->
            CameraMediaRow(
                id = id,
                isVideo = id % 2L == 0L,
                relativePath = "DCIM/Camera/",
                bucket = "Camera",
                dataPath = null,
                dateAddedSeconds = (base + id * 1_000L) / 1_000L,
                dateTakenMillis = base + id * 1_000L,
                size = 1_024L,
                pending = false,
            )
        } + CameraMediaRow(99L, false, "DCIM/Camera/", "Camera", null, base / 1_000L + 10, base + 10_000L, 1_024L, pending = true)

        val picked = newCameraMedia(rows, seen = setOf(false to 1L), sinceMillis = base)
        assertEquals(20, picked.size)
        assertEquals(true to 2L, picked.first().let { it.isVideo to it.id })
    }

    @Test
    fun settingsPersistHiddenContentAndCameraAutoSync() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val prefs = context.getSharedPreferences("continoid.settings", Context.MODE_PRIVATE)
        prefs.edit().clear().commit()
        val settings = ContinoidSettings(context, "Phone")
        assertFalse(settings.state.value.cameraMediaAutoSyncEnabled)
        assertTrue(settings.state.value.hiddenContentNotificationPackages.isEmpty())

        settings.setCameraMediaAutoSyncEnabled(true)
        settings.observeNotificationApplication("com.example.chat", "Chat")
        settings.setNotificationContentHidden("com.example.chat", true)
        settings.setNotificationContentHidden("com.example.unknown", true)

        val reloaded = ContinoidSettings(context, "Phone")
        assertTrue(reloaded.state.value.cameraMediaAutoSyncEnabled)
        assertTrue(reloaded.isNotificationContentHidden("com.example.chat"))
        assertFalse(reloaded.isNotificationContentHidden("com.example.unknown"))
    }
}
