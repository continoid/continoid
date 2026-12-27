package dev.continoid.android

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.SystemClock
import androidx.annotation.RequiresApi
import java.util.concurrent.Executor
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

interface CallAudioPlatform {
    fun isMicrophoneMute(): Boolean
    fun setMicrophoneMute(muted: Boolean): Boolean
    fun isSpeakerOn(): Boolean
    fun setSpeakerOn(on: Boolean): Boolean
    fun restoreSpeaker(previous: Boolean)
    fun releaseSpeakerOverride()
    fun startObserving(onChanged: () -> Unit)
    fun stopObserving()
}

class AndroidCallAudioPlatform(context: Context) : CallAudioPlatform {
    private val appContext = context.applicationContext
    private val audioManager: AudioManager? by lazy { appContext.getSystemService(AudioManager::class.java) }

    private var observing = false
    private var receiver: BroadcastReceiver? = null
    private var commDeviceListener: Any? = null
    private var previousNonSpeakerDeviceId: Int? = null

    override fun isMicrophoneMute(): Boolean =
        runCatching { audioManager?.isMicrophoneMute == true }.getOrDefault(false)

    override fun setMicrophoneMute(muted: Boolean): Boolean {
        val manager = audioManager ?: return false
        return runCatching {
            manager.isMicrophoneMute = muted
            true
        }.getOrDefault(false)
    }

    @Suppress("DEPRECATION")
    override fun isSpeakerOn(): Boolean {
        val manager = audioManager ?: return false
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                manager.communicationDevice?.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            } else {
                manager.isSpeakerphoneOn
            }
        }.getOrDefault(false)
    }

    @Suppress("DEPRECATION")
    override fun setSpeakerOn(on: Boolean): Boolean {
        val manager = audioManager ?: return false
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val devices = manager.availableCommunicationDevices
                if (on) {
                    val speaker = devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                        ?: return false
                    val previous = manager.communicationDevice?.takeUnless { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                    manager.setCommunicationDevice(speaker).also { accepted ->
                        if (accepted && previous != null) previousNonSpeakerDeviceId = previous.id
                    }
                } else {
                    val route = devices.firstOrNull { it.id == previousNonSpeakerDeviceId }
                        ?: devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
                    if (route != null) manager.setCommunicationDevice(route) else {
                        manager.clearCommunicationDevice()
                        true
                    }
                }
            } else {
                manager.isSpeakerphoneOn = on
                true
            }
        }.getOrDefault(false)
    }

    override fun restoreSpeaker(previous: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) releaseSpeakerOverride() else setSpeakerOn(previous)
    }

    override fun releaseSpeakerOverride() {
        previousNonSpeakerDeviceId = null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        try {
            audioManager?.clearCommunicationDevice()
        } catch (_: RuntimeException) {
            // The audio service can go away during call teardown.
        }
    }

    @Synchronized
    override fun startObserving(onChanged: () -> Unit) {
        if (observing) return
        val filter = IntentFilter().apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                addAction(AudioManager.ACTION_MICROPHONE_MUTE_CHANGED)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                addAction(AudioManager.ACTION_SPEAKERPHONE_STATE_CHANGED)
            }
        }
        if (filter.countActions() > 0) {
            val br = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    onChanged()
                }
            }
            if (Build.VERSION.SDK_INT >= 33) {
                appContext.registerReceiver(br, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                appContext.registerReceiver(br, filter)
            }
            receiver = br
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = audioManager
            if (manager != null) {
                commDeviceListener = registerCommDeviceListener(manager, appContext.mainExecutor, onChanged)
            }
        }
        observing = true
    }

    @Synchronized
    override fun stopObserving() {
        if (!observing) return
        observing = false
        receiver?.let { runCatching { appContext.unregisterReceiver(it) } }
        receiver = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = audioManager
            val listener = commDeviceListener
            if (manager != null && listener != null) {
                unregisterCommDeviceListener(manager, listener)
            }
        }
        commDeviceListener = null
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private fun registerCommDeviceListener(
        manager: AudioManager,
        executor: Executor,
        onChanged: () -> Unit,
    ): AudioManager.OnCommunicationDeviceChangedListener {
        val listener = AudioManager.OnCommunicationDeviceChangedListener { onChanged() }
        runCatching { manager.addOnCommunicationDeviceChangedListener(executor, listener) }
        return listener
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private fun unregisterCommDeviceListener(manager: AudioManager, listener: Any) {
        val typed = listener as? AudioManager.OnCommunicationDeviceChangedListener ?: return
        runCatching { manager.removeOnCommunicationDeviceChangedListener(typed) }
    }
}

/**
 * Tracks call microphone mute and speaker state plus whether Continoid itself changed them, so manual
 * phone adjustments drop Continoid ownership and Continoid restores only its own changes when the call
 * ends or Calls is disabled.
 */
internal class CallAudioController(
    private val platform: CallAudioPlatform,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
) {
    data class State(val muted: Boolean, val speakerOn: Boolean)
    data class SetOutcome(val applied: Boolean, val active: Boolean)

    private var muteOwned = false
    private var mutePrevious = false
    private var muteExpected: Boolean? = null
    private var muteEchoUntilMs = 0L

    private class SpeakerRequest(val before: Boolean, val target: Boolean)

    private val speakerLane = Mutex()
    private var pendingSpeaker: SpeakerRequest? = null
    private var speakerPrevious: Boolean? = null

    @Synchronized
    fun currentState(): State {
        val now = clock()
        val actualMute = platform.isMicrophoneMute()
        val effectiveMute = if (muteExpected != null && now < muteEchoUntilMs) {
            if (actualMute == muteExpected) actualMute else muteExpected!!
        } else {
            if (now >= muteEchoUntilMs && muteExpected != null && actualMute == muteExpected) muteEchoUntilMs = 0L
            actualMute
        }

        return State(muted = effectiveMute, speakerOn = platform.isSpeakerOn())
    }

    @Synchronized
    fun setMute(desired: Boolean?): SetOutcome {
        val before = currentState().muted
        val target = desired ?: !before
        val preExisting = if (!muteOwned) platform.isMicrophoneMute() else mutePrevious
        if (!platform.setMicrophoneMute(target)) return SetOutcome(applied = false, active = before)
        if (!muteOwned) {
            if (target != preExisting) {
                muteOwned = true
                mutePrevious = preExisting
            }
        } else if (target == mutePrevious) {
            muteOwned = false
        }
        muteExpected = target
        muteEchoUntilMs = clock() + MUTE_ECHO_WINDOW_MS
        return SetOutcome(applied = true, active = target)
    }

    suspend fun setSpeaker(
        desired: Boolean?,
        allowed: () -> Boolean = { true },
        changeThroughDialer: (suspend (Boolean) -> Unit)? = null,
    ): SetOutcome = speakerLane.withLock {
        val target = desired ?: !platform.isSpeakerOn()
        if (!allowed()) return@withLock SetOutcome(applied = false, active = platform.isSpeakerOn())
        if (target == platform.isSpeakerOn()) return@withLock SetOutcome(applied = true, active = target)
        // Telecom owns cellular call routing. Prefer the opted-in dialer's actual route control
        // and use AudioManager only if that path is unavailable or did not change the route.
        changeThroughDialer?.invoke(target)
        if (!allowed()) return@withLock SetOutcome(applied = false, active = platform.isSpeakerOn())
        val request = synchronized(this) {
            val before = platform.isSpeakerOn()
            if (target == before) return@withLock SetOutcome(applied = true, active = before)
            if (!platform.setSpeakerOn(target)) return@withLock SetOutcome(applied = false, active = before)
            SpeakerRequest(before, target).also { pendingSpeaker = it }
        }
        try {
            // AudioManager acknowledges a request before the call's audio owner applies the route.
            withTimeoutOrNull(SPEAKER_SETTLE_WINDOW_MS) {
                while (allowed() && synchronized(this@CallAudioController) {
                    pendingSpeaker === request && platform.isSpeakerOn() != request.target
                }) delay(50)
            }
            val stillAllowed = allowed()
            synchronized(this) {
                val actual = platform.isSpeakerOn()
                val confirmed = stillAllowed && pendingSpeaker === request && actual == request.target
                if (confirmed) {
                    pendingSpeaker = null
                    speakerPrevious = speakerPrevious ?: request.before
                    if (actual == speakerPrevious) {
                        speakerPrevious = null
                        platform.releaseSpeakerOverride()
                    }
                }
                SetOutcome(applied = confirmed, active = actual)
            }
        } finally {
            synchronized(this) {
                if (pendingSpeaker === request) {
                    pendingSpeaker = null
                    platform.restoreSpeaker(request.before)
                }
            }
        }
    }

    @Synchronized
    fun onPlatformAudioChanged() {
        val now = clock()
        val actualMute = platform.isMicrophoneMute()
        val expectedMute = muteExpected
        if (expectedMute != null) {
            if (actualMute == expectedMute) {
                muteEchoUntilMs = 0L
            } else if (now >= muteEchoUntilMs) {
                muteOwned = false
                muteExpected = null
            }
        }

        val previousSpeaker = speakerPrevious
        if (pendingSpeaker == null && previousSpeaker != null && previousSpeaker == platform.isSpeakerOn()) {
            speakerPrevious = null
            platform.releaseSpeakerOverride()
        }
    }

    @Synchronized
    fun restoreOwned() {
        if (muteOwned) {
            platform.setMicrophoneMute(mutePrevious)
            muteOwned = false
        }
        muteExpected = null
        muteEchoUntilMs = 0L

        (speakerPrevious ?: pendingSpeaker?.before)?.let(platform::restoreSpeaker)
        speakerPrevious = null
        pendingSpeaker = null
    }

    @Synchronized
    fun hasOwnedState(): Boolean = muteOwned || speakerPrevious != null

    companion object {
        const val MUTE_ECHO_WINDOW_MS = 1_200L
        const val SPEAKER_SETTLE_WINDOW_MS = 1_500L
    }
}
