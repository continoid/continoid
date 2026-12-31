package dev.continoid.android

import dev.continoid.android.sms.smsRequestId
import org.json.JSONObject

/*
 * Decline incoming call with SMS (draft call_decline_sms_draft1, docs/protocol.md).
 * Pure Kotlin + org.json so unit tests run in plain JUnit without Android.
 * Phone numbers and message bodies are never logged.
 */

const val CALL_DECLINE_SMS_FEATURE_KEY = "call_decline_sms_draft1"
const val PHONE_LINKS_OPEN_FEATURE_KEY = "phone_links_open_draft1"

object CallDeclineSmsKinds {
    const val REQUEST = "calls.decline_sms"
    const val RESULT = "calls.decline_sms_result"
}

object CallDeclineSmsLimits {
    const val REQUEST_MAX_BYTES = 1_024
    const val RESULT_MAX_BYTES = 512
    const val NOTIFICATION_ID_MAX = 512
    const val MESSAGE_MAX_CHARS = 320
}

enum class CallDeclineSmsRefusal(val wire: String) {
    DISABLED("disabled"),
    NOT_FOUND("not_found"),
    PERMISSION_REQUIRED("permission_required"),
    NO_NUMBER("no_number"),
    FAILED("failed"),
    ;

    companion object {
        fun fromWireOrFailed(value: Any?): CallDeclineSmsRefusal =
            (value as? String)?.let { raw -> entries.firstOrNull { it.wire == raw } } ?: FAILED
    }
}

data class CallDeclineSmsRequest(
    val requestId: String,
    val notificationId: String,
    val message: String,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("version", 1)
        .put("requestId", requestId.lowercase())
        .put("notificationId", notificationId)
        .put("message", message)
}

data class CallDeclineSmsResult(
    val requestId: String,
    val notificationId: String,
    val declined: Boolean,
    val smsSent: Boolean,
    val reason: CallDeclineSmsRefusal? = null,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("version", 1)
        .put("requestId", requestId.lowercase())
        .put("notificationId", notificationId)
        .put("declined", declined)
        .put("smsSent", smsSent)
        .apply {
            if (reason != null) put("reason", reason.wire)
        }
}

fun decodeCallDeclineSmsRequest(plaintext: ByteArray): CallDeclineSmsRequest? {
    if (plaintext.size > CallDeclineSmsLimits.REQUEST_MAX_BYTES) return null
    val payload = strictJsonObjectNoDuplicates(plaintext) ?: return null
    if (jsonInteger(payload.opt("version")) != 1L) return null
    val requestId = smsRequestId(payload.opt("requestId")) ?: return null
    val notificationId = (payload.opt("notificationId") as? String)
        ?.takeIf { it.isNotBlank() && it.length <= CallDeclineSmsLimits.NOTIFICATION_ID_MAX }
        ?: return null
    val message = (payload.opt("message") as? String)
        ?.trim()
        ?.takeIf { it.isNotEmpty() && it.length <= CallDeclineSmsLimits.MESSAGE_MAX_CHARS }
        ?: return null
    return CallDeclineSmsRequest(requestId = requestId, notificationId = notificationId, message = message)
}

fun decodeCallDeclineSmsResult(plaintext: ByteArray): CallDeclineSmsResult? {
    if (plaintext.size > CallDeclineSmsLimits.RESULT_MAX_BYTES) return null
    val payload = strictJsonObjectNoDuplicates(plaintext) ?: return null
    if (jsonInteger(payload.opt("version")) != 1L) return null
    val requestId = smsRequestId(payload.opt("requestId")) ?: return null
    val notificationId = (payload.opt("notificationId") as? String)
        ?.takeIf { it.isNotBlank() && it.length <= CallDeclineSmsLimits.NOTIFICATION_ID_MAX }
        ?: return null
    val declined = payload.opt("declined") as? Boolean ?: return null
    val smsSent = payload.opt("smsSent") as? Boolean ?: return null
    val reason = if (!payload.has("reason") || payload.isNull("reason")) {
        null
    } else {
        CallDeclineSmsRefusal.fromWireOrFailed(payload.opt("reason"))
    }
    return CallDeclineSmsResult(requestId, notificationId, declined, smsSent, reason)
}

/**
 * Accepts plain phone numbers only (optional leading `+`, 3..20 digits after stripping formatting
 * spaces/dashes/parentheses). Rejects `*`/`#` so remote MMI/USSD codes can never be sent.
 */
internal fun sanitizeDeclineSmsNumber(raw: String?): String? {
    val trimmed = raw?.trim().orEmpty()
    if (trimmed.isEmpty()) return null
    val withoutTel = if (trimmed.startsWith("tel:", ignoreCase = true)) trimmed.substring(4).trim() else trimmed
    if (withoutTel.contains('*') || withoutTel.contains('#')) return null
    val plus = withoutTel.startsWith('+')
    val stripped = withoutTel.filter { it.isDigit() }
    if (stripped.length !in 3..20) return null
    return if (plus) "+$stripped" else stripped
}
