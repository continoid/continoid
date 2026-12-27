package dev.continoid.android.dialer

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import dev.continoid.android.ContinoidNotificationListenerService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

internal data class DialerCallScope(val id: String, val packages: Set<String>)

internal enum class DialerButton {
    SPEAKER, AUDIO, HANDSET, MUTE, HOLD, RESUME,
}

private val dialerLabels = mapOf(
    DialerButton.SPEAKER to setOf("speaker", "phone speaker", "speakerphone", "loudspeaker", "turn speaker on", "turn speaker off", "turn on speaker", "turn off speaker", "speaker on", "speaker off", "динамик", "громкая связь"),
    DialerButton.AUDIO to setOf("audio", "audio output", "audio route", "sound output", "вывод звука"),
    DialerButton.HANDSET to setOf("phone", "handset", "earpiece", "phone earpiece", "this phone", "телефон"),
    DialerButton.MUTE to setOf("mute", "unmute", "mute microphone", "unmute microphone", "микрофон"),
    DialerButton.HOLD to setOf("hold", "hold call", "put on hold", "удержание"),
    DialerButton.RESUME to setOf("unhold", "resume", "resume call", "возобновить"),
)

private val dialerIds = mapOf(
    "incall_audio_button" to DialerButton.AUDIO, "audio_button" to DialerButton.AUDIO, "audio_route_button" to DialerButton.AUDIO,
    "speaker_button" to DialerButton.SPEAKER, "speakerphone_button" to DialerButton.SPEAKER, "toggle_speaker" to DialerButton.SPEAKER,
)

internal fun dialerButton(description: String?, text: String?, resource: String?): DialerButton? {
    for (label in listOfNotNull(description, text)) {
        val normalized = label.trim().lowercase().replace(",", "")
        if (normalized.startsWith("audio output ") || normalized.startsWith("audio route ")) return DialerButton.AUDIO
        dialerLabels.entries.firstOrNull { normalized in it.value }?.let { return it.key }
    }
    return dialerIds[resource?.substringAfterLast('/')]
}

/** Separate opt-in service. Only reads button metadata from the dialer during a tracked call. */
class DialerControlsService : AccessibilityService() {
    private val speakerLane = Mutex()

    override fun onServiceConnected() {
        super.onServiceConnected()
        current = this
        ContinoidNotificationListenerService.dialerControlsChanged()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit
    override fun onInterrupt() = Unit

    private fun disconnect() {
        if (current === this) {
            current = null
            ContinoidNotificationListenerService.dialerControlsChanged()
        }
    }

    override fun onUnbind(intent: Intent?): Boolean {
        disconnect()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        disconnect()
        super.onDestroy()
    }

    private fun buttons(scope: DialerCallScope): Map<DialerButton, AccessibilityNodeInfo> {
        if (getSystemService(KeyguardManager::class.java)?.isKeyguardLocked != false) return emptyMap()
        val root = rootInActiveWindow ?: return emptyMap()
        if (root.packageName?.toString() !in scope.packages) {
            if (android.os.Build.VERSION.SDK_INT < 33) @Suppress("DEPRECATION") root.recycle()
            return emptyMap()
        }
        val matches = linkedMapOf<DialerButton, AccessibilityNodeInfo>()
        val ambiguous = hashSetOf<DialerButton>()
        val toRecycle = if (android.os.Build.VERSION.SDK_INT < 33) mutableListOf<AccessibilityNodeInfo>() else null
        var visited = 0
        var hasInCallResource = false
        fun visit(node: AccessibilityNodeInfo, parentButton: AccessibilityNodeInfo? = null, buttonDepth: Int = 0, depth: Int = 0) {
            toRecycle?.add(node)
            if (++visited > 320 || depth > 24 || !node.isVisibleToUser || node.packageName?.toString() !in scope.packages) return
            val resource = node.viewIdResourceName
            val name = resource?.substringAfterLast('/').orEmpty()
            if (name.startsWith("incall_") || name.startsWith("in_call_")) hasInCallResource = true
            val clickable = node.isClickable && node.isEnabled
            val target = if (clickable) node else parentButton?.takeIf { depth - buttonDepth <= 2 }
            if (target != null && node.isEnabled) {
                val button = dialerButton(node.contentDescription?.toString(), node.text?.toString(), resource)
                if (button != null) {
                    val prior = matches.putIfAbsent(button, target)
                    if (prior != null && prior != target) ambiguous.add(button)
                }
            }
            for (i in 0 until node.childCount.coerceAtMost(48)) {
                node.getChild(i)?.let { visit(it, target, if (clickable) depth else buttonDepth, depth + 1) }
            }
        }
        var result: Map<DialerButton, AccessibilityNodeInfo> = emptyMap()
        try {
            visit(root)
            matches.keys.removeAll(ambiguous)
            val anchors = matches.keys.count { it in inCallAnchors }
            val audioPicker = DialerButton.HANDSET in matches && DialerButton.SPEAKER in matches
            val valid = anchors >= 2 || (anchors > 0 && hasInCallResource) || audioPicker
            result = if (valid) matches else emptyMap()
        } finally {
            if (toRecycle != null) {
                val kept = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<AccessibilityNodeInfo, Boolean>())
                kept.addAll(result.values)
                toRecycle.forEach { node -> if (node !in kept) @Suppress("DEPRECATION") node.recycle() }
            }
        }
        return result
    }

    private suspend fun perform(id: String, desiredSpeaker: Boolean?, allowed: () -> Boolean, openCallScreen: () -> Boolean, readSpeaker: () -> Boolean): Boolean =
        withContext(Dispatchers.Main.immediate) {
            speakerLane.withLock {
                val scope = callScope(id, allowed) ?: return@withLock false
                val desired = desiredSpeaker ?: !readSpeaker()
                val available = buttons(scope)
                val speakerControls = if (DialerButton.SPEAKER in available || DialerButton.AUDIO in available) {
                    available
                } else if (readSpeaker() != desired && openCallScreen()) {
                    withTimeoutOrNull(2_000) {
                        var controls = buttons(scope)
                        while (callScope(id, allowed) == scope &&
                            DialerButton.SPEAKER !in controls && DialerButton.AUDIO !in controls) {
                            delay(100)
                            controls = buttons(scope)
                        }
                        controls
                    }.orEmpty()
                } else emptyMap()
                callScope(id, allowed) == scope &&
                    changeSpeaker(scope, speakerControls, desired, allowed, readSpeaker)
            }
        }

    private fun callScope(id: String, allowed: () -> Boolean): DialerCallScope? {
        if (!allowed() || current !== this) return null
        return ContinoidNotificationListenerService.dialerCallScope()?.takeIf { it.id == id }
    }

    private suspend fun changeSpeaker(
        scope: DialerCallScope,
        available: Map<DialerButton, AccessibilityNodeInfo>,
        desired: Boolean,
        allowed: () -> Boolean,
        readSpeaker: () -> Boolean,
    ): Boolean {
        if (readSpeaker() == desired) return true
        if (!(DialerButton.HANDSET in available && DialerButton.SPEAKER in available)) {
            val button = available[DialerButton.SPEAKER] ?: available[DialerButton.AUDIO] ?: return false
            if (!button.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return false
        }
        var selectedRoute = false
        return withTimeoutOrNull(1_800) {
            while (allowed() && current === this@DialerControlsService && ContinoidNotificationListenerService.dialerCallScope() == scope) {
                if (readSpeaker() == desired) return@withTimeoutOrNull true
                val menu = buttons(scope)
                val handset = menu[DialerButton.HANDSET]
                val speaker = menu[DialerButton.SPEAKER]
                if (!selectedRoute && handset != null && speaker != null) {
                    selectedRoute = true
                    if (!(if (desired) speaker else handset).performAction(AccessibilityNodeInfo.ACTION_CLICK)) return@withTimeoutOrNull false
                }
                delay(100)
            }
            false
        } ?: false
    }

    companion object {
        private val inCallAnchors = setOf(DialerButton.SPEAKER, DialerButton.AUDIO, DialerButton.MUTE, DialerButton.HOLD, DialerButton.RESUME)
        @Volatile private var current: DialerControlsService? = null

        internal fun enabled(): Boolean = current?.let { enabled(it) } == true

        fun enabled(context: Context): Boolean {
            val list = Settings.Secure.getString(context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
                ?: return false
            val component = ComponentName(context, DialerControlsService::class.java)
            return list.split(':').any { ComponentName.unflattenFromString(it) == component }
        }

        internal suspend fun invoke(
            id: String,
            speaker: Boolean?,
            allowed: () -> Boolean,
            openCallScreen: () -> Boolean = { false },
            readSpeaker: () -> Boolean,
        ): Boolean =
            current?.perform(id, speaker, allowed, openCallScreen, readSpeaker) == true
    }
}
