package dev.continoid.android.codes

import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The phone's preview gate (the shared [looksLikeCodeText]) gives the answers of `looks_like_email_code` in the Phase 0 email eval
 * (outputs/continoid/research/otp-tiny-model/email/email_guard.py), stored as `phoneGate` in
 * protocol/test-vectors/email-codes-v1.json. The Mac checks its rules against the same file.
 */
class EmailCodeVectorsTest {
    private val vectors = JSONObject(
        File(File(System.getProperty("continoid.repoRoot") ?: "../.."), "protocol/test-vectors/email-codes-v1.json").readText(),
    ).getJSONArray("vectors")

    @Test fun thePhoneGateMatchesTheEvalReference() {
        assertTrue(vectors.length() > 400)
        val failures = (0 until vectors.length()).filter { index ->
            val vector = vectors.getJSONObject(index)
            looksLikeMacCodePreview(vector.getString("text")) != vector.getBoolean("phoneGate")
        }
        assertEquals("vectors that differ from email_guard.py (indexes only; texts are not printed)", emptyList<Int>(), failures)
    }

    @Test fun digitBoxCodesAreJoinedBeforeTheGate() {
        assertEquals("Your code is 482913", joinCodeDigitBoxes("Your code is 4 8 2 9 1 3"))
        assertEquals("OTP 602731.", joinCodeDigitBoxes("OTP 6-0-2-7-3-1."))
        assertEquals("Due 31-10-26", joinCodeDigitBoxes("Due 31-10-26"))
        assertTrue(looksLikeCodeText("Your verification code: 4 8 2 9 1 3"))
        assertTrue(looksLikeCodeText("Sign in with 7Q3-9XT"))
        assertFalse(looksLikeCodeText("Lunch on Friday at 1 2 or 3?"))
        assertEquals(
            "Your code\n4 8 2 9 1 3",
            emailPreview(EmailNotificationContent(text = "Your code", bigText = "4 8 2 9 1 3"), redacted = false),
        )
    }

    @Test fun phonePreservesTheOriginalPreviewForTheMacsExtendedFormats() {
        for (token in listOf("３９８２０１", "٧٤٥٣١٩", "०४७५८२", "007\u2011406", "9qX 4uT",
            "00\u200b74\u200b06", "1\u202f0\u202f2\u202f3\u202f4\u202f5")) {
            val body = "Your verification code is $token"
            val content = EmailNotificationContent(text = "Sign in", bigText = body)
            assertEquals("Sign in\n$body", emailPreview(content, redacted = false))
            assertEquals(null, emailPreview(content, redacted = true))
        }
        assertFalse(looksLikeMacCodePreview("Fractions ¼⅓²³"))
        assertEquals(null, smsCandidateText("OTP ９５３０２１"))
    }
}
