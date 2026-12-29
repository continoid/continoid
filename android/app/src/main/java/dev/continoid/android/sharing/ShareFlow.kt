package dev.continoid.android.sharing

import dev.continoid.android.routing.ObservedPresence

data class ShareMac(
    val id: String,
    val name: String,
    val sessionId: String?,
    val allowed: Boolean,
    val presence: ObservedPresence? = null,
    val canWait: Boolean = false,
) {
    val eligible: Boolean get() = sessionId != null && allowed
    val selectable: Boolean get() = eligible || canWait
}

/** Caller supplies trusted Macs only. No wall clock or selected-device preference is used. */
fun shareDestination(macs: List<ShareMac>, lastShared: String?, now: Long): String? {
    val eligible = macs.filter { it.eligible }
    val active = eligible.mapNotNull { mac -> mac.presence?.activeAge(now)?.let { mac.id to it } }
        .sortedWith(compareBy<Pair<String, Long>> { it.second }.thenBy { it.first }).firstOrNull()
    return active?.first ?: eligible.firstOrNull { it.id == lastShared }?.id ?: eligible.singleOrNull()?.id
}

enum class SharePhase { CHOOSING, GRACE, SENDING, SUCCEEDED, PARKED, FAILED, CANCELLED }
data class ShareFlow(
    val phase: SharePhase,
    val target: String? = null,
    val sessionId: String? = null,
    val message: String? = null,
) {
    companion object {
        fun begin(macs: List<ShareMac>, lastShared: String?, alwaysAsk: Boolean, now: Long): ShareFlow {
            val suggestion = shareDestination(macs, lastShared, now)
            val mac = macs.firstOrNull { it.id == suggestion }
            return ShareFlow(if (mac != null && !alwaysAsk) SharePhase.GRACE else SharePhase.CHOOSING, mac?.id, mac?.sessionId)
        }
    }

    fun choose(mac: ShareMac): ShareFlow = if (phase == SharePhase.CHOOSING && mac.selectable)
        copy(target = mac.id, sessionId = mac.sessionId, message = null) else this

    /** A tap on Send must never silently become consent to store a private copy for later, or vice versa. */
    fun matchesChoice(shown: ShareMac, current: ShareMac?): Boolean =
        shown.id == target && shown.selectable && current?.id == shown.id && current.selectable &&
            current.sessionId == shown.sessionId && current.canWait == shown.canWait
    fun change(): ShareFlow = if (phase in setOf(SharePhase.GRACE, SharePhase.FAILED))
        copy(phase = SharePhase.CHOOSING, message = null) else this
    fun cancel(): ShareFlow = if (phase != SharePhase.SENDING) copy(phase = SharePhase.CANCELLED) else this
    fun send(macs: List<ShareMac>, unavailable: String): ShareFlow {
        if (phase !in setOf(SharePhase.GRACE, SharePhase.CHOOSING, SharePhase.FAILED)) return this
        val mac = macs.firstOrNull { it.id == target && it.sessionId == sessionId && it.eligible }
        return if (mac == null) copy(phase = SharePhase.FAILED, message = unavailable)
            else copy(phase = SharePhase.SENDING, message = null)
    }
    /** A failed staging attempt retains the selection and requires a new explicit tap, even offline. */
    fun finishStaging(queued: Boolean, message: String): ShareFlow =
        if (phase == SharePhase.SENDING && !queued) copy(phase = SharePhase.CHOOSING, message = message)
        else finish(queued, message)

    fun finish(success: Boolean, message: String, parked: Boolean = false): ShareFlow = if (phase == SharePhase.SENDING)
        copy(phase = if (!success) SharePhase.FAILED else if (parked) SharePhase.PARKED else SharePhase.SUCCEEDED, message = message) else this
}
