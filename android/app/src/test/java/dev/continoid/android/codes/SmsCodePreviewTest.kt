package dev.continoid.android.codes

import android.app.Application
import android.app.Notification
import android.app.Person
import androidx.test.core.app.ApplicationProvider
import dev.continoid.android.smsCodePreview
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class SmsCodePreviewTest {
    private val short = "OTP for payment of Rs. 5400…"
    private val full = "OTP for payment of Rs. 5400 on card XX4417 is 017294. Do not share."
    private val bank = Person.Builder().setName("Bank").build()
    private val me = Person.Builder().setName("Me").build()

    private fun builder() = Notification.Builder(ApplicationProvider.getApplicationContext<Application>(), "sms")
        .setSmallIcon(android.R.drawable.ic_dialog_email).setContentText(short)

    private fun big(body: String) = builder().setStyle(Notification.BigTextStyle().bigText(body)).build()

    @Test fun bigTextExtendsTheSameBankMessageOnly() {
        assertEquals(full, smsCodePreview(big(full), short, null))
        assertEquals(full, smsCodePreview(big(full), short.replace("…", "..."), null))
        assertNull(smsCodePreview(big(full), full, null))
        assertNull(smsCodePreview(big(full), "Other bank…", null))
        assertNull(smsCodePreview(big(full), "", null))
        assertNull(smsCodePreview(big(full), "…", null))
        assertNull(smsCodePreview(big("Monthly balance 5400"), "Monthly balance", null))
        assertNull(smsCodePreview(big(full + "x".repeat(600)), short, null))
    }

    @Test fun hiddenAndSummaryNotificationsNeverExpand() {
        assertNull(smsCodePreview(big(full), short, short))
        assertNull(smsCodePreview(big(full), short, full))
        val summary = big(full).apply { flags = flags or Notification.FLAG_GROUP_SUMMARY }
        assertNull(smsCodePreview(summary, short, null))
        val inbox = builder().setStyle(Notification.InboxStyle().addLine(full).addLine("OTP 111111")).build()
        assertNull(smsCodePreview(inbox, short, null))
    }

    @Test fun onlyTheOptedInMacGetsAnUnredactedSmsPreview() {
        assertEquals(full, smsPreviewForPeer(full, true, false, true, false, true))
        assertNull(smsPreviewForPeer(full, true, false, true, false, false))
        assertNull(smsPreviewForPeer(full, true, false, false, false, true))
        assertNull(smsPreviewForPeer(full, true, false, true, true, true))
        assertNull(smsPreviewForPeer(full, false, false, true, false, true))
        assertNull(smsPreviewForPeer(full, true, true, true, false, true))
        assertNull(smsPreviewForPeer(full, true, null, true, false, true))
        assertNull(smsPreviewForPeer("x".repeat(601), true, false, true, false, true))
    }

    @Test fun messagingStyleUsesOnlyTheLastIncomingMessage() {
        fun message(body: String, sender: Person?) = builder().setStyle(Notification.MessagingStyle(me)
            .addMessage(full, 1000, bank).addMessage(body, 2000, sender)).build()
        val newest = full.replace("017294", "345679")
        assertEquals(newest, smsCodePreview(message(newest, bank), short, null))
        assertNull(smsCodePreview(message("Payment successful", bank), short, null))
        assertNull(smsCodePreview(message(newest, null), short, null))
        assertNull(smsCodePreview(message(DEFAULT_REDACTED_TEXT, bank), short, null))
    }
}
