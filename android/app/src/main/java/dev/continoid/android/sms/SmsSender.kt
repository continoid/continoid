package dev.continoid.android.sms

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.telephony.SmsManager
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/*
 * Sends one SMS with SmsManager from a chosen SIM and reports sent and delivered through
 * PendingIntents to [SmsResultReceiver] (not exported). Continoid is never the default SMS app, so
 * Android writes the sent message to the provider itself. Bodies and numbers are never logged.
 */
class SmsSender(private val context: Context) {
    /** Outcomes for one send: sent (or failed with a reason), then delivered when the network says so. */
    fun interface Listener {
        fun update(state: SendState, reason: SendReason?)
    }

    /** False when nothing could be handed to Android (the listener has already heard why). SmsServer checks SEND_SMS first. */
    @android.annotation.SuppressLint("MissingPermission")
    fun send(address: String, body: String, subId: Int?, listener: Listener): Boolean {
        val manager = manager(subId)
        if (manager == null) {
            listener.update(SendState.FAILED, SendReason.NO_SIM)
            return false
        }
        val parts = runCatching { manager.divideMessage(body) }.getOrNull()?.takeIf { it.isNotEmpty() } ?: arrayListOf(body)
        val token = "${System.nanoTime()}-${counter.incrementAndGet()}"
        synchronized(pending) {
            pending[token] = Pending(parts.size, listener)
            while (pending.size > 64) pending.entries.iterator().let { it.next(); it.remove() }
        }
        val sent = ArrayList<PendingIntent>(parts.size)
        val delivered = ArrayList<PendingIntent>(parts.size)
        parts.indices.forEach { index ->
            sent += resultIntent(ACTION_SENT, token, index)
            delivered += resultIntent(ACTION_DELIVERED, token, index)
        }
        return runCatching {
            if (parts.size == 1) {
                manager.sendTextMessage(address, null, parts[0], sent[0], delivered[0])
            } else {
                manager.sendMultipartTextMessage(address, null, parts, sent, delivered)
            }
            true
        }.getOrElse {
            synchronized(pending) { pending.remove(token) }
            listener.update(SendState.FAILED, SendReason.FAILED)
            false
        }
    }

    private fun manager(subId: Int?): SmsManager? = runCatching {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val base = context.getSystemService(SmsManager::class.java) ?: return@runCatching null
            if (subId != null) base.createForSubscriptionId(subId) else base
        } else {
            @Suppress("DEPRECATION")
            if (subId != null) SmsManager.getSmsManagerForSubscriptionId(subId) else SmsManager.getDefault()
        }
    }.getOrNull()

    private fun resultIntent(action: String, token: String, index: Int): PendingIntent {
        val intent = Intent(context, SmsResultReceiver::class.java).setAction(action).putExtra(EXTRA_TOKEN, token).putExtra(EXTRA_PART, index)
        // Mutable so Android can add the delivery report's PDU; the intent names Continoid's own receiver.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(context, requestCodes.incrementAndGet(), intent, flags)
    }

    private class Pending(val parts: Int, val listener: Listener) {
        var sent = 0
        var delivered = 0
        var failed = false
    }

    companion object {
        const val ACTION_SENT = "dev.continoid.android.sms.SENT"
        const val ACTION_DELIVERED = "dev.continoid.android.sms.DELIVERED"
        const val EXTRA_TOKEN = "token"
        const val EXTRA_PART = "part"

        private val counter = AtomicInteger()
        private val requestCodes = AtomicInteger(40_000)
        private val pending = LinkedHashMap<String, Pending>()
        private val callbackExecutor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "continoid-sms-result").apply { isDaemon = true }
        }

        /** From [SmsResultReceiver]: one part was sent, or failed, or was delivered. */
        internal fun result(action: String?, token: String?, resultCode: Int, deliveryStatus: Int?) {
            val key = token ?: return
            val entry = synchronized(pending) { pending[key] } ?: return
            var notify: Pair<SendState, SendReason?>? = null
            synchronized(entry) {
                when (action) {
                    ACTION_SENT -> {
                        if (entry.failed) return
                        if (resultCode != Activity.RESULT_OK) {
                            entry.failed = true
                            synchronized(pending) { pending.remove(key) }
                            notify = SendState.FAILED to sentFailure(resultCode)
                        } else {
                            entry.sent++
                            if (entry.sent == entry.parts) notify = SendState.SENT to null
                        }
                    }
                    ACTION_DELIVERED -> {
                        if (entry.failed) return
                        // TP-Status 0 to 31: delivered; 32 to 63: the network is still trying; 64 and up: permanent failure.
                        if (deliveryStatus != null && deliveryStatus >= 64) {
                            entry.failed = true
                            synchronized(pending) { pending.remove(key) }
                            notify = SendState.FAILED to SendReason.FAILED
                        } else if (deliveryStatus != null && deliveryStatus >= 32) {
                            return
                        } else {
                            entry.delivered++
                            if (entry.delivered == entry.parts) {
                                synchronized(pending) { pending.remove(key) }
                                notify = SendState.DELIVERED to null
                            }
                        }
                    }
                }
                notify?.let { (state, reason) ->
                    callbackExecutor.execute { entry.listener.update(state, reason) }
                }
            }
            // Delivery reports may never come; evict oldest entries first.
            synchronized(pending) {
                while (pending.size > 64) {
                    val iterator = pending.entries.iterator()
                    iterator.next()
                    iterator.remove()
                }
            }
        }

        internal fun sentFailure(resultCode: Int): SendReason = when (resultCode) {
            SmsManager.RESULT_ERROR_RADIO_OFF -> SendReason.RADIO_OFF
            SmsManager.RESULT_ERROR_NO_SERVICE -> SendReason.NO_SERVICE
            else -> SendReason.FAILED
        }
    }
}

/** Sent and delivery results for [SmsSender]; not exported, only Continoid's own PendingIntents reach it. */
class SmsResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = if (intent.action == SmsSender.ACTION_DELIVERED) deliveryStatus(intent) else null
        SmsSender.result(intent.action, intent.getStringExtra(SmsSender.EXTRA_TOKEN), resultCode, status)
    }

    /** The TP-Status of the delivery report, when Android attached it. */
    private fun deliveryStatus(intent: Intent): Int? = runCatching {
        val pdu = intent.getByteArrayExtra("pdu") ?: return null
        val format = intent.getStringExtra("format")
        @Suppress("DEPRECATION")
        val message = if (format != null) android.telephony.SmsMessage.createFromPdu(pdu, format) else android.telephony.SmsMessage.createFromPdu(pdu)
        message?.status
    }.getOrNull()
}
