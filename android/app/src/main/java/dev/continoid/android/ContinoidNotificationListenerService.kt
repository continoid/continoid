package dev.continoid.android

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.telecom.InCallService
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import android.util.Base64
import androidx.core.app.NotificationCompat
import java.io.ByteArrayOutputStream
import dev.continoid.android.codes.EmailNotificationContent
import dev.continoid.android.codes.StyleMessage
import dev.continoid.android.codes.emailPreview
import dev.continoid.android.codes.isEmailAppNotification
import dev.continoid.android.codes.isMailAppPackage
import dev.continoid.android.codes.isRedactedEmailNotification
import dev.continoid.android.codes.isRedactedNotificationText
import dev.continoid.android.dialer.DialerCallScope
import dev.continoid.android.dialer.DialerControlsService
import java.security.MessageDigest

class ContinoidNotificationListenerService : NotificationListenerService() {
    // A call in progress is never evicted: its removal must still reach the Mac when it ends.
    private val forwardedNotifications = ForwardedNotificationRegistry(isPinned = { callLifecycle.isTrackedId(it) })
    private val storedActions = linkedMapOf<String, StoredNotificationAction>()
    private val actionTokensByNotificationId = mutableMapOf<String, List<String>>()
    private val activeCallMetaById = mutableMapOf<String, ActiveCallMeta>()
    private val activeCallControlsById = mutableMapOf<String, List<StoredCallControlRef>>()
    private val audioPlatform by lazy { AndroidCallAudioPlatform(this) }
    private val applicationIcons = linkedMapOf<String, String>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val smsLookupExecutor = java.util.concurrent.Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "continoid-sms-lookup").apply { isDaemon = true }
    }
    private val notificationStateLock = Any()
    private val pendingCallPosts = mutableMapOf<String, Runnable>()
    private val forwardedNotificationIds = mutableSetOf<String>()
    private val smsLookups = SmsLookupTracker()
    private val phoneCallStateObserver = PhoneCallStateObserver(this, ::onPhoneCallStateChanged)
    private val callLifecycle = CallLifecycle(
        scheduler = { delayMs, task ->
            val runnable = Runnable(task)
            mainHandler.postDelayed(runnable, delayMs)
            val cancel: () -> Unit = { mainHandler.removeCallbacks(runnable) }
            cancel
        },
        telephonyState = ::currentTelephonyCallType,
        endCall = ::endForwardedCall,
        log = ::logCallEvent,
    )

    override fun onDestroy() {
        (application as? ContinoidApplication)?.pairing?.let { pairing ->
            pairing.callQuietNotificationsDisconnected()
            pairing.phoneMedia?.listenerDisconnected()
            pairing.refreshFeatureStateForAll()
        }
        unregisterTelephonyCallback()
        restoreAllCallAudio()
        audioPlatform.stopObserving()
        activeCallMetaById.clear()
        activeCallControlsById.clear()
        callLifecycle.clear()
        val pending = synchronized(notificationStateLock) {
            smsLookups.disconnect()
            pendingCallPosts.values.toList().also { pendingCallPosts.clear() }
        }
        pending.forEach(mainHandler::removeCallbacks)
        if (activeService?.get() === this) activeService = null
        smsLookupExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun submitSmsLookup(task: () -> Unit): java.util.concurrent.Future<*>? {
        if (smsLookupExecutor.isShutdown) return null
        return try {
            smsLookupExecutor.submit(task)
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            // Listener is tearing down.
            null
        }
    }

    private fun beginSmsLookup(notificationId: String): Long = synchronized(notificationStateLock) {
        smsLookups.begin(notificationId)
    }

    private fun isCurrentSmsLookup(notificationId: String, generation: Long): Boolean = synchronized(notificationStateLock) {
        activeService?.get() === this && smsLookups[notificationId] == generation
    }

    private fun invalidateSmsLookup(notificationId: String, expectedGeneration: Long? = null) {
        synchronized(notificationStateLock) {
            if (expectedGeneration == null || smsLookups[notificationId] == expectedGeneration) {
                smsLookups.remove(notificationId)
            }
        }
    }

    private fun putPendingCallPost(notificationId: String, runnable: Runnable) {
        val replaced = synchronized(notificationStateLock) {
            pendingCallPosts.put(notificationId, runnable)
        }
        replaced?.let(mainHandler::removeCallbacks)
    }

    private fun cancelPendingCallPost(notificationId: String) {
        val removed = synchronized(notificationStateLock) {
            pendingCallPosts.remove(notificationId)
        }
        removed?.let(mainHandler::removeCallbacks)
    }

    private fun clearPendingCallPost(notificationId: String) {
        synchronized(notificationStateLock) {
            pendingCallPosts.remove(notificationId)
        }
    }

    private fun recordForwardedNotificationId(notificationId: String): Boolean = synchronized(notificationStateLock) {
        forwardedNotificationIds.add(notificationId)
    }

    private fun removeForwardedNotificationId(notificationId: String): Boolean = synchronized(notificationStateLock) {
        forwardedNotificationIds.remove(notificationId)
    }

    private fun evictForwardedNotifications() {
        while (true) {
            val snapshot = synchronized(notificationStateLock) {
                if (forwardedNotificationIds.size <= MAX_TRACKED_FORWARDED_NOTIFICATIONS) return
                forwardedNotificationIds.toList()
            }
            val oldest = snapshot.firstOrNull { !callLifecycle.isTrackedId(it) } ?: return
            synchronized(notificationStateLock) {
                if (forwardedNotificationIds.size <= MAX_TRACKED_FORWARDED_NOTIFICATIONS) return
                forwardedNotificationIds.remove(oldest)
            }
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        activeService = java.lang.ref.WeakReference(this)
        val active = runCatching { activeNotifications }.getOrNull().orEmpty().filterNot { it.packageName == packageName }
        val continoid = application as ContinoidApplication
        if (continoid.isPrimaryUser && continoid.isContinoidEnabled && continoid.settings.state.value.globalFeatures[ContinoidFeature.CALL_QUIET] == true) {
            continoid.pairing.callQuietNotificationsConnected(active.map {
                it to (it.notification.category == Notification.CATEGORY_CALL && isTelephonyCallSource(it.packageName))
            })
        }
        // A tracked call keeps its own id even when the dialer re-posted it under a new key.
        active.filterNot { callLifecycle.isTracked(it.key) }
            .forEach { forwardedNotifications.record(notificationToken(it.key), it.key, it.packageName) }
        // Removals are not delivered while unbound, so retract anything that disappeared meanwhile.
        retractStaleForwardedNotifications(active.mapTo(mutableSetOf()) { notificationToken(it.key) })
        val epoch = synchronized(notificationStateLock) { smsLookups.epoch }
        submitSmsLookup { runCatching { restoreSmsTargets(active, epoch) } }
        updateTelephonyCallback()
        refreshActiveCallNotifications()
        // Media sessions are readable now: pick up what is already playing.
        continoid.pairing.refreshFeatureStateForAll()
        continoid.pairing.phoneMedia?.rescan()
        ContinoidLogging.i(LogCategory.NOTIFICATIONS, "PLUGIN notification listener connected")
    }

    override fun onInterruptionFilterChanged(interruptionFilter: Int) {
        val continoid = application as ContinoidApplication
        if (continoid.isPrimaryUser && continoid.isContinoidEnabled) {
            continoid.pairing.interruptionFilterChanged()
        }
    }

    override fun onListenerDisconnected() {
        synchronized(notificationStateLock) {
            if (activeService?.get() === this) activeService = null
            smsLookups.disconnect()
        }
        runCatching { (application as ContinoidApplication).pairing.callQuietNotificationsDisconnected() }
        unregisterTelephonyCallback()
        restoreAllCallAudio()
        audioPlatform.stopObserving()
        super.onListenerDisconnected()
        // The system can unbind a listener (process trim, OEM battery policy) without rebinding it.
        // A revoked listener stays unbound: the platform only rebinds approved components.
        runCatching { requestRebind(ComponentName(this, javaClass)) }
            .onFailure { ContinoidLogging.w(LogCategory.NOTIFICATIONS, "PLUGIN notification listener rebind request failed", it) }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification, rankingMap: RankingMap) {
        ContinoidLogging.d(LogCategory.NOTIFICATIONS, "PLUGIN notification observed package=${sbn.packageName}")
        val continoid = application as ContinoidApplication
        if (!continoid.isPrimaryUser || !continoid.isContinoidEnabled || sbn.packageName == packageName) return
        if (continoid.settings.state.value.globalFeatures[ContinoidFeature.CALL_QUIET] == true) {
            continoid.pairing.callQuietNotificationPosted(sbn,
                sbn.notification.category == Notification.CATEGORY_CALL && isTelephonyCallSource(sbn.packageName))
        }

        // An update that is no longer forwardable retracts any earlier mirrored state for the same key,
        // except a call: its card stays until the call ends (see CallLifecycle).
        val notification = sbn.notification
        val ranking = Ranking()
        val importance = if (rankingMap.getRanking(sbn.key, ranking)) ranking.importance else null
        val title = notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val text = notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        val outcome = classifyNotificationUpdate(
            NotificationUpdate(
                systemKey = sbn.key,
                flags = notification.flags,
                category = notification.category,
                visibility = notification.visibility,
                importance = importance,
                hasContent = title.isNotEmpty() || text.isNotEmpty(),
            ),
            callLifecycle,
        )
        val isCall = when (outcome) {
            is UpdateOutcome.KeepCall -> return
            is UpdateOutcome.Retract -> return retractForwardedNotification(sbn.key)
            is UpdateOutcome.Forward -> outcome.isCall
        }

        val applicationName = runCatching {
            val info = packageManager.getApplicationInfo(sbn.packageName, 0)
            packageManager.getApplicationLabel(info).toString()
        }.getOrDefault(sbn.packageName)
        continoid.settings.observeNotificationApplication(sbn.packageName, applicationName)
        if (!continoid.settings.isNotificationApplicationEnabled(sbn.packageName)) {
            // The app was turned off: an explicit choice, so its call card goes too.
            return retractForwardedNotification(sbn.key)
        }
        val hideContent = continoid.settings.isNotificationContentHidden(sbn.packageName)
        val applicationIcon = applicationIcon(sbn.packageName)
        // Codes from messages: the Mac reads codes only in SMS from the default SMS app, and needs to
        // know when Android hid the text from Continoid. The text is looked at here, never logged.
        val codeAccess = continoid.codeAccess
        val smsDefaultApp = !isCall && !hideContent && sbn.packageName == codeAccess.defaultSmsPackage()
        // A group summary ("2 new messages") stands for several conversations or mails.
        val groupSummary = notification.flags and Notification.FLAG_GROUP_SUMMARY != 0
        // Codes from email: the four supported mail apps, not summaries, not calls. Same rule for hidden text as SMS.
        val emailApp = !smsDefaultApp && !hideContent && isEmailAppNotification(sbn.packageName, packageName, groupSummary, isCall)
        val emailContent = if (emailApp) emailNotificationContent(notification, text) else null
        val redacted = when {
            smsDefaultApp -> isRedactedNotificationText(text, codeAccess.redactedPlaceholder)
            emailContent != null -> isRedactedEmailNotification(emailContent, codeAccess.redactedPlaceholder)
            else -> null
        }
        if (smsDefaultApp) codeAccess.observeSms(redacted == true, text)
        if (emailApp) codeAccess.observeEmail(redacted == true)
        // Built only while Also read codes in email is on; each Mac then gets it only if it showed the key.
        val mailPreview = if (emailContent != null && continoid.settings.state.value.emailCodes) {
            emailPreview(emailContent, redacted == true)
        } else {
            null
        }

        val isTelephonyCall = isCall && (callLifecycle.isTelephonyCall(sbn.key) || isTelephonyCallSource(sbn.packageName))
        val telephonyCallType = if (isTelephonyCall) currentTelephonyCallType() else null
        if (telephonyCallType == "idle") {
            // A dialer update while the phone reports no call: a tracked call ends only if IDLE holds.
            if (callLifecycle.isTracked(sbn.key)) return callLifecycle.telephonyChanged("idle")
            retractForwardedNotification(sbn.key)
            return
        }
        val notificationId = if (isCall) {
            callLifecycle.callIdFor(sbn.key, sbn.packageName, notificationToken(sbn.key))
        } else {
            notificationToken(sbn.key)
        }
        forwardedNotifications.record(notificationId, sbn.key, sbn.packageName)
        // Detect codes: when no Mac reads codes, an agent the user allowed may read this text message for its code.
        val detectSmsCodeCandidate = smsDefaultApp && !groupSummary && redacted != true
        val smsPreview = if (detectSmsCodeCandidate) {
            smsCodePreview(notification, text, codeAccess.redactedPlaceholder)
        } else null
        val alertEventId = notificationMessageEventId(notificationId, sbn.packageName, notification, title, text,
            smsDefaultApp, emailApp)
        cancelPendingCallPost(notificationId)
        val callType = if (isCall) resolvedNotificationCallType(notification, telephonyCallType, isTelephonyCall) else null
        val candidates = if (hideContent) emptyList() else notificationActionCandidates(notification, callType, isTelephonyCall && canControlSystemCalls())
        val storedActionResult = storeActions(
            notificationId,
            candidates,
            isCall = callType != null,
        )
        val actions = storedActionResult.forwarded
        // Text messages (sms_draft1): a Mac may answer an SMS notification, through the app's own reply or
        // by SMS to the conversation it belongs to. Found off the main thread; the text is matched, never logged.
        var smsReply = false
        var smsThreadId: Long? = null
        val matchSmsAsync = smsDefaultApp && !groupSummary && continoid.settings.smsOn()
        fun forwardWithSms(replyAllowed: Boolean, threadId: Long?, expectedSmsGeneration: Long? = null) {
            if (expectedSmsGeneration != null && !isCurrentSmsLookup(notificationId, expectedSmsGeneration)) return
            try {
                clearPendingCallPost(notificationId)
                if (forwardedNotifications.systemKey(notificationId) == sbn.key) {
                val effectiveTitle = if (hideContent) applicationName else title
                val effectiveText = if (hideContent) getString(R.string.notification_content_hidden) else text
                val forwardedTo = continoid.pairing.sendNotification(
                    packageName = sbn.packageName,
                    applicationName = applicationName,
                    notificationId = notificationId,
                    title = effectiveTitle,
                    text = effectiveText,
                    timestamp = sbn.postTime,
                    actions = if (hideContent) emptyList() else actions,
                    applicationIcon = applicationIcon,
                    callType = callType,
                    callerPhoto = if (callType != null && !hideContent) notificationCallerPhoto(notification) else null,
                    smsDefaultApp = smsDefaultApp,
                    redacted = redacted,
                    smsReply = !hideContent && replyAllowed,
                    smsThreadId = if (hideContent) null else threadId,
                    emailApp = emailApp,
                    preview = if (hideContent) null else mailPreview,
                    smsCodePreview = if (hideContent) null else smsPreview,
                    detectSmsCodeCandidate = !hideContent && detectSmsCodeCandidate,
                    alertEventId = if (callType == null) alertEventId else null,
                )
                if (callType != null) {
                    callLifecycle.forwarded(notificationId, sbn.key, sbn.packageName, isTelephonyCall)
                    ContinoidLogging.line(LogLines.call(ContinoidLogging.policy, "forwarded", notificationId, callType, caller = if (hideContent) "" else title))
                    recordAndPushCallControls(
                        notificationId = notificationId,
                        callType = callType,
                        isTelephonyCall = isTelephonyCall,
                        sourcePackage = sbn.packageName,
                        openCall = notification.contentIntent?.takeIf { it.creatorPackage == sbn.packageName },
                        stored = storedActionResult,
                        sentTo = forwardedTo.map { it.deviceId }.toSet(),
                        callerNumber = if (hideContent) null else extractCallerNumberForDecline(notification, title),
                    )
                }
                val firstForward = recordForwardedNotificationId(notificationId)
                if (firstForward && (callType == null || callType == "incoming") && forwardedTo.isNotEmpty()) {
                    continoid.activity.notificationForwarded(
                        devices = forwardedTo,
                        isCall = callType == "incoming",
                        appName = applicationName,
                        // The caller is the call notification's title; it is already read for forwarding.
                        caller = if (callType == "incoming" && !hideContent) title else null,
                    )
                }
                    evictForwardedNotifications()
                }
            } finally {
                if (expectedSmsGeneration != null) invalidateSmsLookup(notificationId, expectedSmsGeneration)
            }
        }
        val forward = Runnable { forwardWithSms(smsReply, smsThreadId) }
        if (matchSmsAsync) {
            val smsGeneration = beginSmsLookup(notificationId)
            val provider = dev.continoid.android.sms.SmsProvider(this)
            val replyToken = actions.firstOrNull { it.allowsReply }?.token
            // The app's own Mark as read, for a conversation read on the Mac (sms.mark_read).
            val markReadToken = actions.firstOrNull { it.markRead }?.token ?: storeHiddenMarkRead(notificationId, notification)
            val existingThreadId = dev.continoid.android.sms.SmsNotificationTargets.get(notificationId)?.threadId
            val future = submitSmsLookup {
                val resolvedThreadId = (if (provider.canRead) {
                    runCatching {
                        dev.continoid.android.sms.matchNotificationThread(
                            title, text, sbn.postTime,
                            provider.recentInbox(sbn.postTime - dev.continoid.android.sms.MATCH_WINDOW_BEFORE_MILLIS),
                            messageTime = notification.`when`,
                        )
                    }.getOrNull()
                } else {
                    null
                }) ?: existingThreadId
                val target = dev.continoid.android.sms.SmsNotificationTarget(
                    notificationId, title, text, sbn.postTime, resolvedThreadId,
                    messageTime = notification.`when`, replyToken = replyToken, markReadToken = markReadToken,
                )
                val recorded = synchronized(notificationStateLock) {
                    if (activeService?.get() === this && smsLookups[notificationId] == smsGeneration &&
                        forwardedNotifications.systemKey(notificationId) == sbn.key &&
                        continoid.isContinoidEnabled && continoid.settings.isNotificationApplicationEnabled(sbn.packageName)) {
                        dev.continoid.android.sms.SmsNotificationTargets.record(target)
                        true
                    } else {
                        if (smsLookups[notificationId] == smsGeneration) {
                            smsLookups.remove(notificationId)
                        }
                        false
                    }
                }
                if (!recorded) return@submitSmsLookup
                // With the sender hidden and no conversation found, a reply could only fail: no Reply on the Mac.
                val resolvedReply = replyToken != null || (provider.canSend && provider.canRead && (resolvedThreadId != null || title.isNotBlank()))
                if (!mainHandler.post { forwardWithSms(resolvedReply, resolvedThreadId, smsGeneration) }) {
                    invalidateSmsLookup(notificationId, smsGeneration)
                }
            }
            if (future == null) {
                invalidateSmsLookup(notificationId, smsGeneration)
            }
        } else {
            invalidateSmsLookup(notificationId)
            if (shouldDelayCallPost(callType)) {
                putPendingCallPost(notificationId, forward)
                mainHandler.postDelayed(forward, CALL_POST_SETTLE_DELAY_MS)
            } else {
                forward.run()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun notificationCallerPhoto(notification: Notification): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        return runCatching {
            val callPerson = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                notification.extras.getParcelable<android.app.Person>(Notification.EXTRA_CALL_PERSON)
            } else null
            val person = callPerson ?: notification.extras.getParcelableArrayList<android.app.Person>(Notification.EXTRA_PEOPLE_LIST)?.firstOrNull()
            val icon = person?.icon ?: return null
            icon.loadDrawable(this)?.let { smallPhonePhoto(it, 72, 3_500) }
        }.getOrNull()
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        super.onNotificationRemoved(sbn)
        runCatching { (application as ContinoidApplication).pairing.callQuietNotificationRemoved(sbn) }
        // A call's card waits for the call to end; a re-posted call continues it.
        callLifecycle.notificationRemoved(sbn.key)?.let { callId ->
            cancelPendingCallPost(callId)
            invalidateSmsLookup(callId)
            return
        }
        // Routing ownership outlives the bounded forwarding indexes. Android still reports a real
        // removal for an evicted entry, whose stable ordinary ID can be derived from its system key.
        val notificationId = forwardedNotifications.removedBySystem(sbn.key)
        cancelPendingCallPost(notificationId)
        invalidateSmsLookup(notificationId)
        removeActions(notificationId)
        dev.continoid.android.sms.SmsNotificationTargets.remove(notificationId)
        val wasForwarded = removeForwardedNotificationId(notificationId)
        val continoid = application as ContinoidApplication
        if (!wasForwarded && !continoid.pairing.hasNotificationRoute(notificationId)) return
        if (continoid.isPrimaryUser && continoid.isContinoidEnabled) continoid.pairing.sendNotificationRemoved(notificationId)
        else continoid.pairing.forgetNotificationRoute(notificationId)
    }

    private fun dismissForwardedNotification(notificationId: String): Boolean {
        val systemKey = forwardedNotifications.systemKey(notificationId) ?: return false
        android.os.Handler(android.os.Looper.getMainLooper()).post { cancelNotification(systemKey) }
        return true
    }

    @Synchronized
    private fun applyApplicationFilter(packageName: String, enabled: Boolean) {
        if (enabled) return
        val continoid = application as ContinoidApplication
        forwardedNotifications.removePackage(packageName).forEach { notificationId ->
            callLifecycle.forget(notificationId)
            clearCallControlsFor(notificationId)
            cancelPendingCallPost(notificationId)
            invalidateSmsLookup(notificationId)
            removeActions(notificationId)
            if (removeForwardedNotificationId(notificationId) && continoid.isPrimaryUser && continoid.isContinoidEnabled) {
                continoid.pairing.sendNotificationRemoved(notificationId)
            }
        }
    }

    @Synchronized
    private fun storeActions(
        notificationId: String,
        actions: List<NotificationActionCandidate>,
        isCall: Boolean,
    ): StoredActionsResult {
        removeActions(notificationId)
        val maxToStore = if (isCall) MAX_STORED_CALL_ACTIONS else MAX_FORWARDED_ACTIONS
        val forwarded = ArrayList<ForwardedNotificationAction>(MAX_FORWARDED_ACTIONS)
        val storedTokens = ArrayList<String>(maxToStore)
        val systemActions = ArrayList<Pair<String, String>>()
        val fallbackSystemActions = mutableMapOf<String, String>()
        val extraNotificationActions = ArrayList<Pair<String, String>>()

        actions.take(maxToStore).forEachIndexed { index, action ->
            val title = action.title.trim().take(64)
            val pendingIntent = action.pendingIntent
            if (title.isEmpty()) return@forEachIndexed
            val remoteInputs = action.remoteInputs.filter(RemoteInput::getAllowFreeFormInput).toTypedArray()
            val token = if (isCall) {
                notificationToken("$notificationId\u0000$index\u0000$title\u0000${pendingIntent?.hashCode()}")
            } else {
                notificationActionToken(notificationId, index)
            }
            val role = classifyExtraCallControlRole(title).first
            storedActions[token] = StoredNotificationAction(
                notificationId = notificationId,
                pendingIntent = pendingIntent,
                remoteInputs = remoteInputs,
                systemCallAction = action.systemCallAction,
                isCall = isCall || action.systemCallAction != null,
                isAnswer = isCall && role == CallControlRole.ANSWER,
            )
            storedTokens.add(token)
            val forwardAction = !isCall || (remoteInputs.isEmpty() &&
                (action.systemCallAction != null || action.fallbackSystemRole != null ||
                    role in SYSTEM_CALL_ROLES || role == CallControlRole.MUTE))
            if (forwardAction && forwarded.size < MAX_FORWARDED_ACTIONS) {
                forwarded.add(
                    ForwardedNotificationAction(
                        token = token,
                        title = title,
                        allowsReply = remoteInputs.isNotEmpty(),
                        markRead = action.markRead,
                    ),
                )
            }
            if (isCall) {
                when {
                    action.systemCallAction != null -> {
                        val roleKey = if (action.systemCallAction == SystemCallAction.ANSWER) {
                            "answer"
                        } else if (action.fallbackSystemRole == "decline") {
                            "decline"
                        } else {
                            "hang_up"
                        }
                        systemActions.add(roleKey to title)
                    }
                    action.fallbackSystemRole != null && remoteInputs.isEmpty() -> {
                        systemActions.add(action.fallbackSystemRole to title)
                        val controlId = when (action.fallbackSystemRole) {
                            "answer" -> SYSTEM_ANSWER_CONTROL_ID
                            "decline" -> SYSTEM_DECLINE_CONTROL_ID
                            else -> SYSTEM_HANG_UP_CONTROL_ID
                        }
                        fallbackSystemActions[controlId] = token
                    }
                    remoteInputs.isEmpty() -> extraNotificationActions.add(token to title)
                }
            }
        }
        actionTokensByNotificationId[notificationId] = storedTokens
        while (storedActions.size > MAX_STORED_ACTIONS) storedActions.remove(storedActions.keys.first())
        return StoredActionsResult(
            forwarded = forwarded,
            systemActions = systemActions,
            fallbackSystemTokens = fallbackSystemActions,
            extraNotificationActions = extraNotificationActions,
        )
    }

    /**
     * Text messages: the default SMS app's notifications already showing when the listener connects
     * (Continoid restarted or updated, or Android rebound it) are found again, with their actions, so a
     * Mac can still answer them and mark them read (sms.mark_read). Seen live: after an update the
     * phone answered not_shown for a notification still on screen. Nothing is forwarded again.
     */
    private fun restoreSmsTargets(active: List<StatusBarNotification>, epoch: Long) {
        val continoid = application as ContinoidApplication
        val skipped = when {
            !continoid.isPrimaryUser -> "user"
            !continoid.isContinoidEnabled -> "off"
            !continoid.settings.smsOn() -> "sms_off"
            else -> null
        }
        val smsPackage = if (skipped == null) runCatching { continoid.codeAccess.defaultSmsPackage() }.getOrNull() else null
        if (skipped != null || smsPackage == null) {
            ContinoidLogging.i(LogCategory.NOTIFICATIONS, "SMS notifications not looked at reason=${skipped ?: "no_default_app"}")
            return
        }
        val provider = dev.continoid.android.sms.SmsProvider(this)
        var restored = 0
        var matched = 0
        active.filter {
            it.packageName == smsPackage && it.notification.flags and Notification.FLAG_GROUP_SUMMARY == 0 &&
                continoid.settings.isNotificationApplicationEnabled(it.packageName)
        }.forEach { sbn ->
            val notificationId = notificationToken(sbn.key)
            // Keep any existing lookup generation untouched so a pending onNotificationPosted forward is not invalidated.
            val lookupGuard = synchronized(notificationStateLock) {
                if (activeService?.get() !== this || smsLookups.epoch != epoch ||
                    forwardedNotifications.systemKey(notificationId) != sbn.key ||
                    dev.continoid.android.sms.SmsNotificationTargets.get(notificationId) != null
                ) {
                    null
                } else {
                    val existing = smsLookups[notificationId]
                    if (existing != null) {
                        existing to false
                    } else {
                        smsLookups.begin(notificationId) to true
                    }
                }
            } ?: return@forEach
            val (expectedGeneration, allocatedGeneration) = lookupGuard
            try {
                val notification = sbn.notification
                val title = notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
                val text = notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
                // The same tokens as when it was forwarded: they are derived from the notification and the action's place.
                val (actions, markReadToken) = synchronized(this) {
                    val stillCurrent = synchronized(notificationStateLock) {
                        activeService?.get() === this &&
                            forwardedNotifications.systemKey(notificationId) == sbn.key &&
                            smsLookups[notificationId] == expectedGeneration &&
                            dev.continoid.android.sms.SmsNotificationTargets.get(notificationId) == null
                    }
                    if (!stillCurrent) return@synchronized null
                    val stored = storeActions(notificationId, notificationActionCandidates(notification, null, false), isCall = false)
                    stored to (stored.forwarded.firstOrNull { it.markRead }?.token ?: storeHiddenMarkRead(notificationId, notification))
                } ?: return@forEach
                // Run ContentResolver IPC outside the service monitor.
                val threadId = if (provider.canRead) {
                    runCatching {
                        dev.continoid.android.sms.matchNotificationThreadAnyTime(title, text, sbn.postTime, notification.`when`, provider::recentInbox)
                    }.getOrNull()
                } else {
                    null
                }
                val recorded = synchronized(notificationStateLock) {
                    if (activeService?.get() === this &&
                        forwardedNotifications.systemKey(notificationId) == sbn.key &&
                        smsLookups[notificationId] == expectedGeneration &&
                        dev.continoid.android.sms.SmsNotificationTargets.get(notificationId) == null &&
                        continoid.isPrimaryUser && continoid.isContinoidEnabled && continoid.settings.smsOn()
                    ) {
                        dev.continoid.android.sms.SmsNotificationTargets.record(
                            dev.continoid.android.sms.SmsNotificationTarget(
                                notificationId, title, text, sbn.postTime, threadId, messageTime = notification.`when`,
                                replyToken = actions.forwarded.firstOrNull { it.allowsReply }?.token,
                                markReadToken = markReadToken,
                            ),
                        )
                        true
                    } else {
                        false
                    }
                }
                if (recorded) {
                    restored++
                    if (threadId != null) matched++
                }
            } finally {
                if (allocatedGeneration) {
                    synchronized(notificationStateLock) {
                        if (smsLookups[notificationId] == expectedGeneration) {
                            smsLookups.remove(notificationId)
                        }
                    }
                }
            }
        }
        ContinoidLogging.i(LogCategory.NOTIFICATIONS, "SMS notifications found again restored=$restored matched=$matched")
    }

    /**
     * A Mark as read the Mac is not shown (past the forwarded four, untitled, or only in the wearable
     * extension): retained under its own token so sms.mark_read can run it. Null when there is none.
     */
    @Synchronized
    private fun storeHiddenMarkRead(notificationId: String, notification: Notification): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        val candidates = notification.actions.orEmpty().toList() + Notification.WearableExtender(notification).actions
        val action = candidates.firstOrNull { it.semanticAction == Notification.Action.SEMANTIC_ACTION_MARK_AS_READ && it.actionIntent != null } ?: return null
        val token = notificationActionToken(notificationId, HIDDEN_MARK_READ_INDEX)
        storedActions[token] = StoredNotificationAction(notificationId, action.actionIntent, emptyArray(), null, isCall = false)
        actionTokensByNotificationId[notificationId] = actionTokensByNotificationId[notificationId].orEmpty() + token
        while (storedActions.size > MAX_STORED_ACTIONS) storedActions.remove(storedActions.keys.first())
        return token
    }

    @Synchronized
    private fun removeActions(notificationId: String) {
        actionTokensByNotificationId.remove(notificationId).orEmpty().forEach(storedActions::remove)
    }

    @Synchronized
    private fun applicationIcon(packageName: String): String? {
        applicationIcons[packageName]?.let { return it }
        val drawable = runCatching { packageManager.getApplicationIcon(packageName) }.getOrNull() ?: return null
        val encoded = ICON_SIZES.firstNotNullOfOrNull { size ->
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            val bytes = ByteArrayOutputStream().use { output ->
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
                output.toByteArray()
            }
            bitmap.recycle()
            bytes.takeIf { it.size <= MAX_ICON_BYTES }
                ?.let { Base64.encodeToString(it, Base64.NO_WRAP) }
        } ?: return null
        applicationIcons[packageName] = encoded
        while (applicationIcons.size > MAX_CACHED_ICONS) applicationIcons.remove(applicationIcons.keys.first())
        return encoded
    }

    @Synchronized
    private fun performAction(notificationId: String, actionToken: String, replyText: String?, callsEnabled: Boolean): Boolean {
        val action = storedActions[actionToken]?.takeIf { it.notificationId == notificationId } ?: return false
        // Answer, decline and hang up need Calls on for the Mac that asked, not only Notifications.
        if (!notificationActionAllowed(action.isCall, callsEnabled)) return false
        if (replyText != null && action.remoteInputs.isEmpty()) return false
        return runCatching {
            val succeeded = if (action.systemCallAction != null) {
                performSystemCallAction(action.systemCallAction)
            } else if (replyText != null && action.remoteInputs.isNotEmpty()) {
                val results = Bundle().apply {
                    action.remoteInputs.forEach { putCharSequence(it.resultKey, replyText.take(MAX_REPLY_LENGTH)) }
                }
                val fillInIntent = Intent()
                RemoteInput.addResultsToIntent(action.remoteInputs, fillInIntent, results)
                action.pendingIntent?.send(this, 0, fillInIntent)
                true
            } else if (action.isAnswer && action.pendingIntent != null) {
                val appLabel = activeCallMetaById[notificationId]?.sourcePackage?.let { pkg ->
                    runCatching { packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString() }.getOrNull()
                } ?: getString(R.string.app_name)
                val pi = action.pendingIntent
                OverlayLaunchHelper.launchWithPill(this, getString(R.string.overlay_answering_call, appLabel)) { options ->
                    runCatching { pi.send(this, 0, null, null, null, null, options) }
                        .onFailure { ContinoidLogging.w(LogCategory.CALLS, "CALL answer overlay launch failed", it) }
                }
                true
            } else {
                action.pendingIntent?.send()
                true
            }
            if (succeeded && !shouldRetainActionTokenAfterPerform(action.isCall, action.systemCallAction?.name)) {
                storedActions.remove(actionToken)
            }
            ContinoidLogging.i(
                LogCategory.NOTIFICATIONS,
                "PLUGIN notification action performed system=${action.systemCallAction != null} success=$succeeded",
            )
            succeeded
        }.getOrElse {
            ContinoidLogging.w(LogCategory.NOTIFICATIONS, "PLUGIN notification action failed", it)
            false
        }
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun performSystemCallAction(action: SystemCallAction): Boolean {
        if (!canControlSystemCalls()) return false
        val telecom = getSystemService(TelecomManager::class.java) ?: return false
        // Call integration requires READ_PHONE_STATE; a revoked grant must not act on an unknown call.
        val isRinging = runCatching {
            getSystemService(TelephonyManager::class.java).callState == TelephonyManager.CALL_STATE_RINGING
        }.getOrDefault(false)
        val isInCall = runCatching { telecom.isInCall }.getOrDefault(false)
        if (!canPerformSystemCallAction(action, isRinging, isInCall, Build.VERSION.SDK_INT)) return false
        return when (action) {
            SystemCallAction.ANSWER -> {
                telecom.acceptRingingCall()
                true
            }
            SystemCallAction.END -> Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && telecom.endCall()
        }
    }

    @Suppress("DEPRECATION")
    private fun currentTelephonyCallType(): String? {
        if (!isCallIntegrationEnabled()) return null
        if (checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) return null
        // The grant can be revoked between the permission check and this binder call.
        return runCatching {
            telephonyCallType(getSystemService(TelephonyManager::class.java).callState)
        }.getOrNull()
    }

    private fun canControlSystemCalls(): Boolean =
        (application as ContinoidApplication).settings.isEnabled(ContinoidFeature.CALLS, null) &&
            isCallIntegrationEnabled() &&
            checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED

    private fun isCallIntegrationEnabled(): Boolean =
        (application as ContinoidApplication).settings.state.value.directCallsEnabled

    private fun canShowCallKeypad(): Boolean =
        isCallIntegrationEnabled() && checkSelfPermission(Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED

    // Phone state and Telecom controls describe the cellular call only. VoIP apps keep their own
    // CallStyle state and actions; Samsung and Xiaomi post call notifications from a separate
    // system in-call UI package rather than from the default dialer.
    private fun isTelephonyCallSource(packageName: String): Boolean {
        val telecom = runCatching { getSystemService(TelecomManager::class.java) }.getOrNull()
        val defaultDialer = runCatching { telecom?.defaultDialerPackage }.getOrNull()
        val systemDialer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runCatching { telecom?.systemDialerPackage }.getOrNull()
        } else {
            null
        }
        return isTelephonyCallSource(packageName, defaultDialer, systemDialer) { isSystemInCallService(packageName) }
    }

    @Suppress("DEPRECATION")
    private fun isSystemInCallService(packageName: String): Boolean = runCatching {
        val info = packageManager.getApplicationInfo(packageName, 0)
        if (info.flags and ApplicationInfo.FLAG_SYSTEM == 0) return@runCatching false
        val intent = Intent(InCallService.SERVICE_INTERFACE).setPackage(packageName)
        packageManager.queryIntentServices(intent, 0).isNotEmpty()
    }.getOrDefault(false)

    private fun updateTelephonyCallback() {
        unregisterTelephonyCallback()
        if (!isCallIntegrationEnabled()) return
        if (checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) return
        runCatching {
            phoneCallStateObserver.start()
        }.onFailure { ContinoidLogging.w(LogCategory.CALLS, "CALL phone-state listener registration failed", it) }
    }

    private fun unregisterTelephonyCallback() {
        phoneCallStateObserver.stop()
    }

    private fun refreshActiveCallNotifications() {
        val ranking = currentRanking ?: return
        runCatching { activeNotifications }.getOrNull().orEmpty()
            .filter {
                it.packageName != packageName &&
                    (it.notification.category == Notification.CATEGORY_CALL || callLifecycle.isTracked(it.key))
            }
            .forEach { onNotificationPosted(it, ranking) }
    }

    private fun retractStaleForwardedNotifications(activeNotificationIds: Set<String>) {
        val continoid = application as ContinoidApplication
        continoid.pairing.reconcileNotificationRoutes(activeNotificationIds, callLifecycle::isTrackedId)
        val tracked = synchronized(notificationStateLock) {
            forwardedNotificationIds + pendingCallPosts.keys + smsLookups.takeReconciliationIds()
        } + dev.continoid.android.sms.SmsNotificationTargets.all().map { it.notificationId }
        staleForwardedNotificationIds(tracked, activeNotificationIds).forEach { notificationId ->
            // A call's id stays after a re-key, so compare its current key; its end is decided by the lifecycle.
            if (callLifecycle.isTrackedId(notificationId)) {
                val key = forwardedNotifications.systemKey(notificationId)
                if (key == null || notificationToken(key) !in activeNotificationIds) {
                    key?.let(callLifecycle::notificationRemoved)
                }
                return@forEach
            }
            forwardedNotifications.systemKey(notificationId)?.let(forwardedNotifications::removeSystemKey)
            cancelPendingCallPost(notificationId)
            invalidateSmsLookup(notificationId)
            dev.continoid.android.sms.SmsNotificationTargets.remove(notificationId)
            removeActions(notificationId)
            if (
                removeForwardedNotificationId(notificationId) &&
                continoid.isPrimaryUser && continoid.isContinoidEnabled
            ) {
                continoid.pairing.sendNotificationRemoved(notificationId)
            }
        }
    }

    /** The call ended: its card goes from every Mac, marked as ended so they drop it at once. */
    private fun endForwardedCall(notificationId: String, reason: String) {
        forwardedNotifications.removeNotificationId(notificationId)
        clearCallControlsFor(notificationId)
        cancelPendingCallPost(notificationId)
        invalidateSmsLookup(notificationId)
        removeActions(notificationId)
        val continoid = application as ContinoidApplication
        if (
            removeForwardedNotificationId(notificationId) &&
            continoid.isPrimaryUser && continoid.isContinoidEnabled
        ) {
            continoid.pairing.sendNotificationRemoved(notificationId, callEnded = true)
        }
    }

    private fun logCallEvent(event: String, notificationId: String?, reason: String) {
        ContinoidLogging.line(LogLines.call(ContinoidLogging.policy, event, notificationId, reason))
        (application as? ContinoidApplication)?.pairing?.recordCallDiagnostic(event, reason)
    }

    private fun retractForwardedNotification(systemKey: String) {
        val notificationId = forwardedNotifications.removeSystemKey(systemKey) ?: return
        callLifecycle.forget(notificationId)
        clearCallControlsFor(notificationId)
        cancelPendingCallPost(notificationId)
        invalidateSmsLookup(notificationId)
        removeActions(notificationId)
        val continoid = application as ContinoidApplication
        if (
            removeForwardedNotificationId(notificationId) &&
            continoid.isPrimaryUser && continoid.isContinoidEnabled
        ) {
            continoid.pairing.sendNotificationRemoved(notificationId)
        }
    }

    private fun onPhoneCallStateChanged(state: Int) {
        ContinoidLogging.d(LogCategory.CALLS, "CALL phone state=${telephonyCallType(state) ?: "idle"}")
        callLifecycle.telephonyChanged(telephonyCallType(state))
        when (state) {
            TelephonyManager.CALL_STATE_RINGING,
            TelephonyManager.CALL_STATE_OFFHOOK,
            -> refreshActiveCallNotifications()
        }
    }

    /** Read only what current forwarding policy and Android's listener access permit. Never cached. */
    private fun agentSnapshot(limit: Int): dev.continoid.android.agents.AgentNotificationsSnapshot {
        val continoid = application as? ContinoidApplication ?: return dev.continoid.android.agents.AgentNotificationsSnapshot(false)
        fun enabled() = continoid.isPrimaryUser && continoid.isContinoidEnabled &&
            continoid.settings.isEnabled(ContinoidFeature.NOTIFICATIONS, null) &&
            NotificationAccess.isEnabled(this) && activeService?.get() === this
        if (!enabled()) return dev.continoid.android.agents.AgentNotificationsSnapshot(false)
        // A revoked or disconnected listener cannot fall back to previously mirrored notifications.
        val active = runCatching { activeNotifications }.getOrNull()
            ?: return dev.continoid.android.agents.AgentNotificationsSnapshot(false)
        val rankingMap = runCatching { currentRanking }.getOrNull()
        val eligible = ArrayList<dev.continoid.android.agents.AgentNotification>()
        val max = limit.coerceIn(1, 20)
        for (sbn in active.sortedByDescending { it.postTime }) {
            if (sbn.packageName == packageName || !continoid.settings.isNotificationApplicationEnabled(sbn.packageName)) continue
            val notification = sbn.notification
            val title = notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
            val text = notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
            val ranking = Ranking()
            val importance = if (rankingMap?.getRanking(sbn.key, ranking) == true) ranking.importance else null
            val update = NotificationUpdate(sbn.key, notification.flags, notification.category, notification.visibility, importance, title.isNotEmpty() || text.isNotEmpty())
            if (notificationForwardingFilterReason(update, notification.category == Notification.CATEGORY_CALL) != null) continue
            val emailContent = if (isMailAppPackage(sbn.packageName)) emailNotificationContent(notification, text) else null
            // Keep Android-redacted code text hidden; do not read expanded extras or reconstruct it.
            if (isRedactedNotificationText(title, continoid.codeAccess.redactedPlaceholder) ||
                isRedactedNotificationText(text, continoid.codeAccess.redactedPlaceholder) ||
                (emailContent != null && isRedactedEmailNotification(emailContent, continoid.codeAccess.redactedPlaceholder))
            ) continue
            val name = runCatching {
                packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString()
            }.getOrDefault(sbn.packageName)
            eligible += dev.continoid.android.agents.AgentNotification(notificationToken(sbn.key), sbn.packageName, name, title, text, sbn.postTime.coerceAtLeast(0))
            if (eligible.size > max) break
        }
        if (!enabled()) return dev.continoid.android.agents.AgentNotificationsSnapshot(false)
        // Filters may have changed during the OS query; reapply them before handing text to the Hub.
        val allowed = eligible.filter { continoid.settings.isNotificationApplicationEnabled(it.packageName) }
        return dev.continoid.android.agents.AgentNotificationsSnapshot(true, allowed.take(max), allowed.size > max)
    }

    /** What is on the phone now, for the Mac's on-demand window. Same filters as the agent mirror. */
    private fun macSnapshot(): Pair<List<MacNotificationItem>, Boolean>? {
        val snapshot = agentSnapshot(20)
        if (!snapshot.available) return null
        return snapshot.notifications.map {
            MacNotificationItem(it.applicationName, it.title, it.text, it.postedAt, it.packageName)
        } to snapshot.truncated
    }

    private fun audioController(): CallAudioController = ensureCallAudioController(applicationContext)

    private fun ensureAudioObserving() {
        val hasCalls = synchronized(this) { activeCallMetaById.isNotEmpty() }
        if (hasCalls) {
            audioPlatform.startObserving(::onCallAudioChanged)
        } else {
            audioPlatform.stopObserving()
        }
    }

    private fun onCallAudioChanged() {
        mainHandler.post {
            val controller = audioController()
            controller.onPlatformAudioChanged()
            val snapshots = buildAllOngoingCallSnapshots(controller)
            val continoid = application as? ContinoidApplication ?: return@post
            if (!continoid.isPrimaryUser || !continoid.isContinoidEnabled) return@post
            snapshots.forEach { continoid.pairing.sendCallControls(it) }
        }
    }

    @Synchronized
    private fun buildAllOngoingCallSnapshots(controller: CallAudioController): List<CallControlsSnapshot> =
        activeCallMetaById.values
            .filter { it.callType == CallControlCallType.ONGOING }
            .map { buildAndStoreCallSnapshotLocked(it, controller) }

    private fun recordAndPushCallControls(
        notificationId: String,
        callType: String,
        isTelephonyCall: Boolean,
        sourcePackage: String,
        openCall: PendingIntent?,
        stored: StoredActionsResult,
        sentTo: Set<String>,
        callerNumber: String? = null,
    ) {
        val typedCallType = CallControlCallType.fromWire(callType) ?: CallControlCallType.UNKNOWN
        val meta = ActiveCallMeta(
            notificationId = notificationId,
            callType = typedCallType,
            isTelephonyCall = isTelephonyCall,
            sourcePackage = sourcePackage,
            openCall = openCall,
            systemActions = stored.systemActions,
            fallbackSystemTokens = stored.fallbackSystemTokens,
            extraNotificationActions = stored.extraNotificationActions,
            callerNumber = callerNumber,
        )
        val snapshot = synchronized(this) {
            activeCallMetaById[notificationId] = meta
            buildAndStoreCallSnapshotLocked(meta, audioController())
        }
        ensureAudioObserving()
        val continoid = application as ContinoidApplication
        if (continoid.isPrimaryUser && continoid.isContinoidEnabled) {
            continoid.pairing.sendCallControls(snapshot, sentTo)
        }
    }

    @Synchronized
    private fun buildAndStoreCallSnapshotLocked(
        meta: ActiveCallMeta,
        controller: CallAudioController,
    ): CallControlsSnapshot {
        val audio = if (meta.callType == CallControlCallType.ONGOING) controller.currentState() else null
        val entries = buildCallControlEntries(
            callType = meta.callType,
            systemActions = meta.systemActions,
            extraNotificationActions = meta.extraNotificationActions,
            audioMuted = audio?.muted,
            speakerOn = audio?.speakerOn?.takeIf { DialerControlsService.enabled() },
            preferNotificationSpeaker = !meta.isTelephonyCall,
        ).map { entry ->
            val fallbackToken = meta.fallbackSystemTokens[entry.controlId]
            when {
                fallbackToken != null -> entry.copy(systemCallAction = null, actionToken = fallbackToken)
                entry.controlId == DIALER_SPEAKER_CONTROL_ID && entry.actionToken == null ->
                    entry.copy(title = getString(R.string.dialer_control_speaker))
                else -> entry
            }
        }
        activeCallControlsById[meta.notificationId] = entries
        fun StoredCallControlRef.toItem() = CallControlItem(controlId, role, title, active, enabled)
        return CallControlsSnapshot(
            notificationId = meta.notificationId,
            callType = meta.callType,
            controls = entries.map { it.toItem() },
        )
    }

    @Synchronized
    private fun dialerCallScopeForSession(): DialerCallScope? {
        val continoid = application as ContinoidApplication
        if (!continoid.isPrimaryUser || !continoid.isContinoidEnabled || !continoid.pairing.hasCallControlsPeer()) return null
        val call = activeCallMetaById.values.filter { it.isTelephonyCall }.singleOrNull() ?: return null
        if (call.callType != CallControlCallType.ONGOING || !continoid.settings.isNotificationApplicationEnabled(call.sourcePackage)) return null
        val telecom = getSystemService(TelecomManager::class.java)
        val defaultDialer = runCatching { telecom?.defaultDialerPackage }.getOrNull()
        val systemDialer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) runCatching { telecom?.systemDialerPackage }.getOrNull() else null
        return DialerCallScope(call.notificationId, setOfNotNull(call.sourcePackage, defaultDialer, systemDialer))
    }

    private fun clearCallControlsFor(notificationId: String) {
        val emptyAfter = synchronized(this) {
            activeCallMetaById.remove(notificationId)
            activeCallControlsById.remove(notificationId)
            activeCallMetaById.isEmpty() && callLifecycle.trackedIds.isEmpty()
        }
        if (emptyAfter) {
            restoreAllCallAudio()
            audioPlatform.stopObserving()
        }
    }

    private fun restoreAllCallAudio() {
        callAudioController?.restoreOwned()
    }

    private fun resendAllCallControls(targetDeviceId: String?) {
        val continoid = application as? ContinoidApplication ?: return
        if (!continoid.isPrimaryUser || !continoid.isContinoidEnabled) return
        val controller = audioController()
        val snapshots = synchronized(this) {
            activeCallMetaById.values.map { buildAndStoreCallSnapshotLocked(it, controller) }
        }
        snapshots.forEach { snapshot ->
            continoid.pairing.sendCallControls(snapshot, targetDeviceId?.let(::setOf))
        }
    }

    @SuppressLint("MissingPermission")
    private fun openTrackedCallScreen(meta: ActiveCallMeta): Boolean = runCatching {
        if (getSystemService(android.app.KeyguardManager::class.java)?.isKeyguardLocked != false) return@runCatching false
        val telecom = getSystemService(TelecomManager::class.java)
        if (canShowCallKeypad() && currentTelephonyCallType() == "ongoing" && telecom != null) {
            telecom.showInCallScreen(false)
        } else {
            val pending = meta.openCall ?: return@runCatching false
            pending.send()
        }
        true
    }.getOrDefault(false)

    private suspend fun performCallControl(request: CallControlRequest, allowedByPeer: () -> Boolean): Pair<CallControlResult, CallControlsSnapshot?> {
        val controller = audioController()
        val meta: ActiveCallMeta
        val control: StoredCallControlRef
        synchronized(this) {
            meta = activeCallMetaById[request.notificationId]
                ?: return CallControlResult(
                    requestId = request.requestId,
                    notificationId = request.notificationId,
                    controlId = request.controlId,
                    status = CallControlStatus.REFUSED,
                    reason = CallControlRefusal.NOT_FOUND,
                ) to null
            control = activeCallControlsById[request.notificationId]
                ?.firstOrNull { it.controlId == request.controlId }
                ?: return CallControlResult(
                    requestId = request.requestId,
                    notificationId = request.notificationId,
                    controlId = request.controlId,
                    status = CallControlStatus.REFUSED,
                    reason = CallControlRefusal.NOT_FOUND,
                ) to null
            if (!control.enabled) {
                return CallControlResult(
                    requestId = request.requestId,
                    notificationId = request.notificationId,
                    controlId = request.controlId,
                    status = CallControlStatus.REFUSED,
                    reason = CallControlRefusal.UNAVAILABLE,
                ) to null
            }
        }

        if (control.controlId == DIALER_SPEAKER_CONTROL_ID && !DialerControlsService.enabled()) {
            val updated = synchronized(this) {
                activeCallMetaById[request.notificationId]?.let { buildAndStoreCallSnapshotLocked(it, controller) }
            }
            return CallControlResult(
                request.requestId, request.notificationId, request.controlId,
                CallControlStatus.REFUSED, reason = CallControlRefusal.PERMISSION_REQUIRED,
            ) to updated
        }
        if (control.controlId == DIALER_SPEAKER_CONTROL_ID && control.actionToken == null) {
            val allowed = {
                allowedByPeer() && DialerControlsService.enabled() && synchronized(this) {
                    activeCallMetaById[request.notificationId]?.callType == CallControlCallType.ONGOING
                }
            }
            val dialerAllowed = {
                allowed() && DialerControlsService.enabled() && dialerCallScopeForSession()?.id == request.notificationId
            }
            val outcome = controller.setSpeaker(request.desiredActive, allowed) { desired ->
                if (dialerAllowed()) {
                    DialerControlsService.invoke(
                        request.notificationId, desired,
                        allowed = dialerAllowed,
                        openCallScreen = { openTrackedCallScreen(meta) },
                    ) { controller.currentState().speakerOn }
                }
            }
            val updated = synchronized(this) {
                activeCallMetaById[request.notificationId]?.let { buildAndStoreCallSnapshotLocked(it, controller) }
            }
            val reason = if (outcome.applied) null else if (!DialerControlsService.enabled()) {
                CallControlRefusal.PERMISSION_REQUIRED
            } else CallControlRefusal.UNAVAILABLE
            return CallControlResult(
                request.requestId, request.notificationId, request.controlId,
                if (outcome.applied) CallControlStatus.DONE else CallControlStatus.REFUSED,
                reason = reason,
                active = outcome.active,
            ) to updated
        }

        when (control.controlId) {
            AUDIO_MUTE_CONTROL_ID -> {
                val outcome = controller.setMute(request.desiredActive)
                if (!outcome.applied) {
                    return CallControlResult(
                        requestId = request.requestId,
                        notificationId = request.notificationId,
                        controlId = request.controlId,
                        status = CallControlStatus.REFUSED,
                        reason = CallControlRefusal.FAILED,
                    ) to null
                }
                val updated = synchronized(this) {
                    activeCallMetaById[request.notificationId]?.let { buildAndStoreCallSnapshotLocked(it, controller) }
                }
                return CallControlResult(
                    requestId = request.requestId,
                    notificationId = request.notificationId,
                    controlId = request.controlId,
                    status = CallControlStatus.DONE,
                    active = outcome.active,
                ) to updated
            }
        }

        if (control.systemCallAction != null) {
            val sysAction = if (control.systemCallAction == "answer") SystemCallAction.ANSWER else SystemCallAction.END
            val (status, reason) = performSystemCallControl(sysAction)
            if (status == CallControlStatus.DONE) {
                val updated = synchronized(this) {
                    activeCallMetaById[request.notificationId]?.let { buildAndStoreCallSnapshotLocked(it, controller) }
                }
                return CallControlResult(
                    requestId = request.requestId,
                    notificationId = request.notificationId,
                    controlId = request.controlId,
                    status = CallControlStatus.DONE,
                ) to updated
            }
            return CallControlResult(
                requestId = request.requestId,
                notificationId = request.notificationId,
                controlId = request.controlId,
                status = CallControlStatus.REFUSED,
                reason = reason,
            ) to null
        }

        val actionToken = control.actionToken
            ?: return CallControlResult(
                requestId = request.requestId,
                notificationId = request.notificationId,
                controlId = request.controlId,
                status = CallControlStatus.REFUSED,
                reason = CallControlRefusal.UNAVAILABLE,
            ) to null

        val storedAction = synchronized(this) {
            storedActions[actionToken]?.takeIf { it.notificationId == request.notificationId }
        } ?: return CallControlResult(
            requestId = request.requestId,
            notificationId = request.notificationId,
            controlId = request.controlId,
            status = CallControlStatus.REFUSED,
            reason = CallControlRefusal.NOT_FOUND,
        ) to null

        val sendResult = runCatching {
            if (control.role == CallControlRole.SPEAKER && !DialerControlsService.enabled()) {
                return@runCatching CallControlRefusal.PERMISSION_REQUIRED
            }
            val pi = storedAction.pendingIntent ?: return@runCatching CallControlRefusal.UNAVAILABLE
            if (control.role == CallControlRole.ANSWER) {
                val appLabel = runCatching {
                    packageManager.getApplicationLabel(packageManager.getApplicationInfo(meta.sourcePackage, 0)).toString()
                }.getOrDefault(getString(R.string.app_name))
                kotlinx.coroutines.suspendCancellableCoroutine<CallControlRefusal?> { cont ->
                    OverlayLaunchHelper.launchWithPill(this, getString(R.string.overlay_answering_call, appLabel)) { options ->
                        val refusal = runCatching {
                            pi.send(this, 0, null, null, null, null, options)
                            null
                        }.getOrElse { error ->
                            if (error is PendingIntent.CanceledException) {
                                synchronized(this) {
                                    storedActions.remove(actionToken)
                                    activeCallMetaById[request.notificationId]?.let { existing ->
                                        activeCallMetaById[request.notificationId] = existing.copy(
                                            extraNotificationActions = existing.extraNotificationActions.filterNot { it.first == actionToken },
                                        )
                                    }
                                }
                                CallControlRefusal.UNAVAILABLE
                            } else {
                                ContinoidLogging.w(LogCategory.CALLS, "CALL control action failed", error)
                                CallControlRefusal.FAILED
                            }
                        }
                        if (cont.isActive) cont.resumeWith(Result.success(refusal))
                    }
                }
            } else {
                pi.send()
                null
            }
        }.getOrElse { error ->
            if (error is PendingIntent.CanceledException) {
                synchronized(this) {
                    storedActions.remove(actionToken)
                    activeCallMetaById[request.notificationId]?.let { existing ->
                        activeCallMetaById[request.notificationId] = existing.copy(
                            extraNotificationActions = existing.extraNotificationActions.filterNot { it.first == actionToken },
                        )
                    }
                }
                CallControlRefusal.UNAVAILABLE
            } else {
                ContinoidLogging.w(LogCategory.CALLS, "CALL control action failed", error)
                CallControlRefusal.FAILED
            }
        }

        val updated = synchronized(this) {
            activeCallMetaById[request.notificationId]?.let { buildAndStoreCallSnapshotLocked(it, controller) }
        }
        return if (sendResult == null) {
            CallControlResult(
                requestId = request.requestId,
                notificationId = request.notificationId,
                controlId = request.controlId,
                status = CallControlStatus.DONE,
            ) to updated
        } else {
            CallControlResult(
                requestId = request.requestId,
                notificationId = request.notificationId,
                controlId = request.controlId,
                status = CallControlStatus.REFUSED,
                reason = sendResult,
            ) to updated
        }
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun performSystemCallControl(action: SystemCallAction): Pair<CallControlStatus, CallControlRefusal?> {
        if (!isCallIntegrationEnabled() ||
            checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED ||
            !(application as ContinoidApplication).settings.isEnabled(ContinoidFeature.CALLS, null)
        ) {
            return CallControlStatus.REFUSED to CallControlRefusal.PERMISSION_REQUIRED
        }
        val telecom = getSystemService(TelecomManager::class.java)
            ?: return CallControlStatus.REFUSED to CallControlRefusal.UNAVAILABLE
        val isRinging = runCatching {
            getSystemService(TelephonyManager::class.java).callState == TelephonyManager.CALL_STATE_RINGING
        }.getOrDefault(false)
        val isInCall = runCatching { telecom.isInCall }.getOrDefault(false)
        if (action == SystemCallAction.END && Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            return CallControlStatus.REFUSED to CallControlRefusal.UNAVAILABLE
        }
        if (!canPerformSystemCallAction(action, isRinging, isInCall, Build.VERSION.SDK_INT)) {
            return CallControlStatus.REFUSED to CallControlRefusal.UNAVAILABLE
        }
        val ok = runCatching {
            when (action) {
                SystemCallAction.ANSWER -> {
                    telecom.acceptRingingCall()
                    true
                }
                SystemCallAction.END -> Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && telecom.endCall()
            }
        }.getOrDefault(false)
        return if (ok) {
            CallControlStatus.DONE to null
        } else {
            CallControlStatus.REFUSED to CallControlRefusal.FAILED
        }
    }

    @SuppressLint("MissingPermission")
    private fun resolveIncomingCallerNumber(meta: ActiveCallMeta): String? {
        meta.callerNumber?.let(::sanitizeDeclineSmsNumber)?.let { return it }
        if (checkSelfPermission(Manifest.permission.READ_CALL_LOG) != PackageManager.PERMISSION_GRANTED) return null
        val cutoff = System.currentTimeMillis() - 60_000L
        return runCatching {
            contentResolver.query(
                android.provider.CallLog.Calls.CONTENT_URI,
                arrayOf(android.provider.CallLog.Calls.NUMBER, android.provider.CallLog.Calls.TYPE, android.provider.CallLog.Calls.DATE),
                "${android.provider.CallLog.Calls.DATE} >= ?",
                arrayOf(cutoff.toString()),
                "${android.provider.CallLog.Calls.DATE} DESC",
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val type = cursor.getInt(1)
                    if (type == android.provider.CallLog.Calls.INCOMING_TYPE || type == android.provider.CallLog.Calls.MISSED_TYPE) {
                        val candidate = sanitizeDeclineSmsNumber(cursor.getString(0))
                        if (candidate != null) return@use candidate
                    }
                }
                null
            }
        }.getOrNull()
    }

    private fun performDeclineWithSms(
        request: CallDeclineSmsRequest,
        callsEnabled: Boolean,
        smsEnabled: Boolean,
    ): CallDeclineSmsResult {
        if (!callsEnabled || !smsEnabled) {
            return CallDeclineSmsResult(request.requestId, request.notificationId, declined = false, smsSent = false, reason = CallDeclineSmsRefusal.DISABLED)
        }
        val meta: ActiveCallMeta
        val declineControl: StoredCallControlRef?
        synchronized(this) {
            meta = activeCallMetaById[request.notificationId]
                ?: return CallDeclineSmsResult(request.requestId, request.notificationId, declined = false, smsSent = false, reason = CallDeclineSmsRefusal.NOT_FOUND)
            if (meta.callType != CallControlCallType.INCOMING) {
                return CallDeclineSmsResult(request.requestId, request.notificationId, declined = false, smsSent = false, reason = CallDeclineSmsRefusal.NOT_FOUND)
            }
            declineControl = activeCallControlsById[request.notificationId]?.firstOrNull {
                it.role == CallControlRole.DECLINE || it.role == CallControlRole.HANG_UP
            }
        }
        val number = resolveIncomingCallerNumber(meta)
        val declined = if (declineControl?.systemCallAction != null) {
            performSystemCallControl(SystemCallAction.END).first == CallControlStatus.DONE
        } else if (declineControl?.actionToken != null) {
            val pi = synchronized(this) {
                storedActions[declineControl.actionToken]?.takeIf { it.notificationId == request.notificationId }?.pendingIntent
            }
            if (pi != null) {
                runCatching { pi.send(); true }.getOrDefault(false)
            } else {
                false
            }
        } else {
            performSystemCallControl(SystemCallAction.END).first == CallControlStatus.DONE
        }
        if (number == null) {
            return CallDeclineSmsResult(
                request.requestId, request.notificationId,
                declined = declined, smsSent = false, reason = CallDeclineSmsRefusal.NO_NUMBER,
            )
        }
        if (checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            return CallDeclineSmsResult(
                request.requestId, request.notificationId,
                declined = declined, smsSent = false, reason = CallDeclineSmsRefusal.PERMISSION_REQUIRED,
            )
        }
        val accepted = dev.continoid.android.sms.SmsSender(this).send(number, request.message, null) { _, _ -> }
        return CallDeclineSmsResult(
            request.requestId, request.notificationId,
            declined = declined,
            smsSent = accepted,
            reason = if (declined && accepted) null else CallDeclineSmsRefusal.FAILED,
        )
    }

    private fun extractCallerNumberForDecline(notification: Notification, title: String): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            val people = notification.extras?.getParcelableArrayList<android.app.Person>(Notification.EXTRA_PEOPLE_LIST)
            people?.forEach { person ->
                val uri = person.uri
                if (uri != null && uri.startsWith("tel:", ignoreCase = true)) {
                    sanitizeDeclineSmsNumber(uri)?.let { return it }
                }
            }
        }
        return sanitizeDeclineSmsNumber(title)
    }

    companion object {
        @Volatile
        private var activeService: java.lang.ref.WeakReference<ContinoidNotificationListenerService>? = null

        /** What is on the phone now, for the Mac's on-demand window (`notifications_snapshot_draft1`). */
        fun macSnapshot(): Pair<List<MacNotificationItem>, Boolean>? = activeService?.get()?.macSnapshot()

        @Volatile
        private var callAudioController: CallAudioController? = null

        private fun ensureCallAudioController(context: Context): CallAudioController {
            callAudioController?.let { return it }
            return synchronized(this) {
                callAudioController ?: CallAudioController(AndroidCallAudioPlatform(context.applicationContext)).also {
                    callAudioController = it
                }
            }
        }

        /** Explicit agent read; no fallback to the Mac history or an unbound listener. */
        fun agentNotificationSnapshot(limit: Int): dev.continoid.android.agents.AgentNotificationsSnapshot =
            activeService?.get()?.agentSnapshot(limit) ?: dev.continoid.android.agents.AgentNotificationsSnapshot(false)

        fun dismiss(notificationId: String): Boolean {
            val service = activeService?.get() ?: return false
            return service.dismissForwardedNotification(notificationId)
        }

        /**
         * sms.mark_read: the SMS notifications showing now, in case some were missed (Continoid just started).
         * Waits up to [waitTimeoutMillis] when called off the main thread so callers do not read stale targets;
         * main-thread calls stay non-blocking.
         */
        fun refreshSmsTargets(waitTimeoutMillis: Long = SMS_TARGET_REFRESH_TIMEOUT_MILLIS) {
            val service = activeService?.get() ?: return
            val epoch = synchronized(service.notificationStateLock) { service.smsLookups.epoch }
            val future = service.submitSmsLookup {
                runCatching {
                    val active = runCatching { service.activeNotifications }.getOrNull().orEmpty().filterNot { it.packageName == service.packageName }
                    service.restoreSmsTargets(active, epoch)
                }
            } ?: return
            if (waitTimeoutMillis > 0 && Looper.myLooper() != Looper.getMainLooper()) {
                try {
                    future.get(waitTimeoutMillis, java.util.concurrent.TimeUnit.MILLISECONDS)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                } catch (_: java.util.concurrent.TimeoutException) {
                    ContinoidLogging.w(LogCategory.NOTIFICATIONS, "SMS notification refresh timed out")
                } catch (_: Exception) {
                    // Best-effort refresh; proceed with targets already recorded.
                }
            }
        }

        /** [callsEnabled]: Calls is on for the Mac that asked; actions on a call need it (SMS replies pass false). */
        fun perform(notificationId: String, actionToken: String, replyText: String?, callsEnabled: Boolean = false): Boolean {
            val service = activeService?.get() ?: return false
            return service.performAction(notificationId, actionToken, replyText, callsEnabled)
        }

        fun filterChanged(packageName: String, enabled: Boolean) {
            activeService?.get()?.applyApplicationFilter(packageName, enabled)
        }

        /** A call card Continoid forwards is showing (Update all devices automatically waits). Main thread. */
        fun callCardsShowing(): Boolean = activeService?.get()?.callLifecycle?.trackedIds?.isNotEmpty() == true

        // A new transport session starts with an empty Mac call card, so resend current calls.
        fun resendActiveCalls() {
            activeService?.get()?.mainHandler?.post {
                activeService?.get()?.refreshActiveCallNotifications()
            }
        }

        fun resendCallControls(deviceId: String? = null) {
            activeService?.get()?.mainHandler?.post {
                activeService?.get()?.resendAllCallControls(deviceId)
            }
        }

        internal fun dialerCallScope(): DialerCallScope? = activeService?.get()?.dialerCallScopeForSession()

        internal fun dialerControlsChanged() {
            activeService?.get()?.let { service -> service.mainHandler.post { service.resendAllCallControls(null) } }
        }

        suspend fun performCallControl(request: CallControlRequest, allowedByPeer: () -> Boolean): Pair<CallControlResult, CallControlsSnapshot?> {
            val service = activeService?.get()
                ?: return CallControlResult(
                    requestId = request.requestId,
                    notificationId = request.notificationId,
                    controlId = request.controlId,
                    status = CallControlStatus.REFUSED,
                    reason = CallControlRefusal.NOT_FOUND,
                ) to null
            return service.performCallControl(request, allowedByPeer)
        }

        fun performDeclineWithSms(
            request: CallDeclineSmsRequest,
            callsEnabled: Boolean,
            smsEnabled: Boolean,
        ): CallDeclineSmsResult {
            val service = activeService?.get()
                ?: return CallDeclineSmsResult(request.requestId, request.notificationId, declined = false, smsSent = false, reason = CallDeclineSmsRefusal.NOT_FOUND)
            return service.performDeclineWithSms(request, callsEnabled, smsEnabled)
        }

        fun restoreOwnedCallAudio() {
            callAudioController?.restoreOwned()
            activeService?.get()?.mainHandler?.post {
                activeService?.get()?.resendAllCallControls(null)
            }
        }

        /**
         * After a companion link: Android decides whether to trust a listener when it connects, so
         * Continoid's listener disconnects and asks to be bound again (onListenerDisconnected rebinds).
         */
        fun rebindForTrust(context: Context) {
            val service = activeService?.get()
            if (service != null) {
                runCatching { service.requestUnbind() }
                    .onFailure { ContinoidLogging.w(LogCategory.NOTIFICATIONS, "PLUGIN notification listener unbind failed", it) }
            } else {
                runCatching { requestRebind(ComponentName(context, ContinoidNotificationListenerService::class.java)) }
            }
        }

        fun callPermissionsChanged() {
            dev.continoid.android.media.CallQuietSources.permissionsChanged()
            activeService?.get()?.mainHandler?.post {
                activeService?.get()?.updateTelephonyCallback()
            }
        }

        fun refreshCallQuietSources() {
            activeService?.get()?.let { service ->
                service.mainHandler.post {
                    val active = runCatching { service.activeNotifications }.getOrNull().orEmpty().filterNot { it.packageName == service.packageName }
                    (service.application as ContinoidApplication).pairing.callQuietNotificationsConnected(
                        active.map { it to (it.notification.category == Notification.CATEGORY_CALL && service.isTelephonyCallSource(it.packageName)) },
                    )
                }
            }
        }

        private const val MAX_FORWARDED_ACTIONS = 4
        private const val MAX_STORED_CALL_ACTIONS = 8
        /** Token index of a Mark as read kept only for sms.mark_read (forwarded actions use 0 to 3). */
        private const val HIDDEN_MARK_READ_INDEX = 100
        private const val MAX_STORED_ACTIONS = 2_048
        private const val MAX_REPLY_LENGTH = 4_096
        private const val MAX_ICON_BYTES = 20 * 1024
        private const val MAX_CACHED_ICONS = 128
        private const val MAX_TRACKED_FORWARDED_NOTIFICATIONS = 512
        private const val CALL_POST_SETTLE_DELAY_MS = 450L
        private const val SMS_TARGET_REFRESH_TIMEOUT_MILLIS = 2_000L
        private val ICON_SIZES = listOf(64, 48, 32)
    }
}

private data class StoredActionsResult(
    val forwarded: List<ForwardedNotificationAction>,
    val systemActions: List<Pair<String, String>>,
    val fallbackSystemTokens: Map<String, String>,
    val extraNotificationActions: List<Pair<String, String>>,
)

private data class ActiveCallMeta(
    val notificationId: String,
    val callType: CallControlCallType,
    val isTelephonyCall: Boolean,
    val sourcePackage: String,
    val openCall: PendingIntent?,
    val systemActions: List<Pair<String, String>>,
    val fallbackSystemTokens: Map<String, String>,
    val extraNotificationActions: List<Pair<String, String>>,
    val callerNumber: String? = null,
)

private data class NotificationActionCandidate(
    val title: String,
    val pendingIntent: PendingIntent? = null,
    val remoteInputs: List<RemoteInput> = emptyList(),
    val systemCallAction: SystemCallAction? = null,
    val fallbackSystemRole: String? = null,
    /** Tagged SEMANTIC_ACTION_MARK_AS_READ by the app (API 28 and later). */
    val markRead: Boolean = false,
)

internal enum class SystemCallAction { ANSWER, END }

/**
 * A mail notification's text as the pure rules in EmailCodes.kt read it: EXTRA_TEXT, EXTRA_BIG_TEXT, InboxStyle lines
 * and MessagingStyle messages. Read here, never logged.
 */
internal fun emailNotificationContent(notification: Notification, text: String): EmailNotificationContent {
    val extras = notification.extras
    @Suppress("DEPRECATION")
    val messages = runCatching { extras.getParcelableArray(Notification.EXTRA_MESSAGES) }.getOrNull()
        ?.mapNotNull { it as? Bundle }
        ?.map { StyleMessage(it.getCharSequence(MESSAGE_TEXT_KEY)?.toString(), it.getLong(MESSAGE_TIME_KEY)) }
    return EmailNotificationContent(
        text = text,
        bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString(),
        textLines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.map { it?.toString().orEmpty() },
        messages = messages,
    )
}

/** The keys Notification.MessagingStyle.Message writes into each EXTRA_MESSAGES bundle. */
private const val MESSAGE_TEXT_KEY = "text"
private const val MESSAGE_TIME_KEY = "time"

/** Only extend the visible start of this SMS. Never search a conversation for an older code. */
internal fun smsCodePreview(notification: Notification, text: String, placeholder: String?): String? {
    if (notification.flags and Notification.FLAG_GROUP_SUMMARY != 0 ||
        text.isBlank() || isRedactedNotificationText(text, placeholder)) return null
    val expanded = runCatching {
        val extras = notification.extras
        if (extras.containsKey(Notification.EXTRA_TEXT_LINES)) return null
        if (extras.containsKey(Notification.EXTRA_MESSAGES)) {
            val latest = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(notification)
                ?.messages?.lastOrNull() ?: return null
            if (latest.person == null) return null // Inline reply from the phone's owner.
            latest.text
        } else extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
    }.getOrNull()?.toString()?.trim() ?: return null
    val start = text.trim().removeSuffix("…").removeSuffix("...").trimEnd()
    if (start.isEmpty() || expanded.length <= start.length || expanded.length > dev.continoid.android.codes.CODE_TEXT_MAX ||
        !expanded.startsWith(start) || isRedactedNotificationText(expanded, placeholder)) return null
    return expanded.takeIf { smsCodeWord.containsMatchIn(it) && dev.continoid.android.codes.looksLikeMacCodePreview(it) }
}

private val smsCodeWord = Regex("""\b(?:otp|code|passcode|pin|2fa|mfa|verification|verify|one[ -]?time|sign[ -]?in|log[ -]?in|код|código)\b|ओटीपी|कोड|验证码|認証コード|رمز التحقق""", RegexOption.IGNORE_CASE)

internal fun canPerformSystemCallAction(
    action: SystemCallAction,
    isRinging: Boolean,
    isInCall: Boolean,
    sdkInt: Int,
): Boolean = when (action) {
    SystemCallAction.ANSWER -> isRinging
    SystemCallAction.END -> isInCall && sdkInt >= Build.VERSION_CODES.P
}

private fun notificationActionCandidates(
    notification: Notification,
    callType: String?,
    canControlSystemCalls: Boolean,
): List<NotificationActionCandidate> {
    val candidates = notification.actions.orEmpty().mapNotNull { action ->
        val pendingIntent = action.actionIntent ?: return@mapNotNull null
        NotificationActionCandidate(
            title = action.title?.toString().orEmpty(),
            pendingIntent = pendingIntent,
            remoteInputs = action.remoteInputs.orEmpty().toList(),
            markRead = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && action.semanticAction == Notification.Action.SEMANTIC_ACTION_MARK_AS_READ,
        )
    }
    if (callType == null) return candidates

    val excludedSystemIntents = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        listOfNotNull(
            notification.extras.pendingIntent(Notification.EXTRA_ANSWER_INTENT),
            notification.extras.pendingIntent(Notification.EXTRA_DECLINE_INTENT),
            notification.extras.pendingIntent(Notification.EXTRA_HANG_UP_INTENT),
        ).toSet()
    } else {
        emptySet()
    }
    val systemOrCallStyleCandidates = if (canControlSystemCalls) {
        systemCallActionCandidates(callType, Build.VERSION.SDK_INT)
    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        callStyleFallbackActions(callType).mapNotNull { action ->
            val intent = notification.extras.pendingIntent(action.extraKey) ?: return@mapNotNull null
            val role = when (action.extraKey) {
                Notification.EXTRA_ANSWER_INTENT -> "answer"
                Notification.EXTRA_DECLINE_INTENT -> "decline"
                else -> "hang_up"
            }
            NotificationActionCandidate(title = action.title, pendingIntent = intent, fallbackSystemRole = role)
        }
    } else {
        emptyList()
    }
    return mergeCallNotificationActions(
        systemActions = systemOrCallStyleCandidates,
        ownActions = candidates,
        titleOf = NotificationActionCandidate::title,
        intentOf = NotificationActionCandidate::pendingIntent,
        excludedSystemIntents = excludedSystemIntents,
    )
}

// System or CallStyle Answer, Decline and Hang Up come first so the forwarded action limit never
// drops them in favour of a dialer's own extra actions (Mute/Speaker/Hold). Dialer actions matching
// a CallStyle intent or system call action title are not repeated, while system actions (whose
// PendingIntent may be null) are all preserved.
internal fun <T> mergeCallNotificationActions(
    systemActions: List<T>,
    ownActions: List<T>,
    titleOf: (T) -> String,
    intentOf: (T) -> Any?,
    excludedSystemIntents: Set<Any> = emptySet(),
): List<T> {
    val coveredSystemRoles = systemActions.mapNotNullTo(HashSet()) { action ->
        classifyExtraCallControlRole(titleOf(action)).first.takeIf { it in SYSTEM_CALL_ROLES }
    }
    val dedupedOwn = ArrayList<T>(ownActions.size)
    val seenOwnIntents = HashSet<Any>()
    for (action in ownActions) {
        val intent = intentOf(action)
        if (intent != null && intent in excludedSystemIntents) continue
        val role = classifyExtraCallControlRole(titleOf(action)).first
        if (role in SYSTEM_CALL_ROLES && !coveredSystemRoles.add(role)) continue
        if (intent != null && !seenOwnIntents.add(intent)) continue
        dedupedOwn.add(action)
    }
    return systemActions + dedupedOwn
}

// CallStyle Answer, Decline and Hang Up come first so the forwarded action limit never drops them
// in favour of a dialer's own extra actions. An own action with the same intent is not repeated.
internal fun <T> prioritizedCallActions(
    callStyleActions: List<T>,
    ownActions: List<T>,
    intentOf: (T) -> Any?,
): List<T> = (callStyleActions + ownActions).distinctBy(intentOf)

private fun resolvedNotificationCallType(
    notification: Notification,
    telephonyCallType: String?,
    isTelephonyCall: Boolean,
): String {
    val reportedType = notificationCallType(notification.extras.getInt("android.callType", 0))
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return reportedType
    val hasAnswer = notification.extras.pendingIntent(Notification.EXTRA_ANSWER_INTENT) != null
    val hasDecline = notification.extras.pendingIntent(Notification.EXTRA_DECLINE_INTENT) != null
    val hasHangUp = notification.extras.pendingIntent(Notification.EXTRA_HANG_UP_INTENT) != null
    val hasFullScreenIntent = notification.fullScreenIntent != null
    val resolvedType = resolvedNotificationCallType(
        reportedType = reportedType,
        hasAnswer = hasAnswer,
        hasDecline = hasDecline,
        hasHangUp = hasHangUp,
        hasFullScreenIntent = hasFullScreenIntent,
        telephonyCallType = telephonyCallType,
        isTelephonyCall = isTelephonyCall,
    )
    ContinoidLogging.d(
        LogCategory.CALLS,
        "CALL state reported=$reportedType resolved=$resolvedType " +
            "phoneState=${telephonyCallType ?: "unavailable"} fullScreen=$hasFullScreenIntent " +
            "answer=$hasAnswer decline=$hasDecline hangUp=$hasHangUp",
    )
    return resolvedType
}

internal fun resolvedNotificationCallType(
    reportedType: String,
    hasAnswer: Boolean,
    hasDecline: Boolean,
    hasHangUp: Boolean,
    hasFullScreenIntent: Boolean = false,
    telephonyCallType: String? = null,
    isTelephonyCall: Boolean = true,
): String = when {
    telephonyCallType == "incoming" -> "incoming"
    telephonyCallType == "ongoing" -> "ongoing"
    // Samsung's dialer reports CALL_TYPE_ONGOING with only a hang-up intent while the phone is
    // still ringing. Its full-screen intent is the stable, language-independent incoming-call signal.
    // Other apps can keep a full-screen intent after answering, so a hang-up-only call stays ongoing.
    hasFullScreenIntent && (isTelephonyCall || !hasHangUp) -> "incoming"
    hasAnswer && hasDecline && !hasHangUp -> "incoming"
    hasAnswer && hasHangUp && !hasDecline -> "screening"
    hasHangUp && !hasAnswer && !hasDecline -> "ongoing"
    else -> reportedType
}

internal fun systemCallActionTitles(callType: String, sdkInt: Int): List<String> = when (callType) {
    "incoming" -> buildList {
        if (sdkInt >= Build.VERSION_CODES.P) add("Decline")
        add("Answer")
    }
    "ongoing" -> if (sdkInt >= Build.VERSION_CODES.P) listOf("Hang Up") else emptyList()
    "screening" -> buildList {
        if (sdkInt >= Build.VERSION_CODES.P) add("Hang Up")
        add("Answer")
    }
    else -> emptyList()
}

private fun systemCallActionCandidates(callType: String, sdkInt: Int): List<NotificationActionCandidate> =
    systemCallActionTitles(callType, sdkInt).map { title ->
        NotificationActionCandidate(
            title = title,
            systemCallAction = if (title == "Answer") SystemCallAction.ANSWER else SystemCallAction.END,
            fallbackSystemRole = when (title) {
                "Answer" -> "answer"
                "Decline" -> "decline"
                else -> "hang_up"
            },
        )
    }

internal fun shouldDelayCallPost(callType: String?): Boolean = callType == "ongoing"

internal data class CallStyleFallbackAction(val title: String, val extraKey: String)

internal fun callStyleFallbackActions(callType: String): List<CallStyleFallbackAction> = when (callType) {
    "incoming" -> listOf(
        CallStyleFallbackAction("Decline", Notification.EXTRA_DECLINE_INTENT),
        CallStyleFallbackAction("Answer", Notification.EXTRA_ANSWER_INTENT),
    )
    "ongoing" -> listOf(CallStyleFallbackAction("Hang Up", Notification.EXTRA_HANG_UP_INTENT))
    "screening" -> listOf(
        CallStyleFallbackAction("Hang Up", Notification.EXTRA_HANG_UP_INTENT),
        CallStyleFallbackAction("Answer", Notification.EXTRA_ANSWER_INTENT),
    )
    else -> emptyList()
}

@Suppress("DEPRECATION")
private fun Bundle.pendingIntent(key: String): PendingIntent? =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        getParcelable(key, PendingIntent::class.java)
    } else {
        getParcelable(key) as? PendingIntent
    }

data class ForwardedNotificationAction(
    val token: String,
    val title: String,
    val allowsReply: Boolean,
    /** The app's own Mark as read: kept on the phone for sms.mark_read, never sent to the Mac. */
    val markRead: Boolean = false,
)

private data class StoredNotificationAction(
    val notificationId: String,
    val pendingIntent: PendingIntent?,
    val remoteInputs: Array<RemoteInput>,
    val systemCallAction: SystemCallAction?,
    /** The action belongs to a call notification (system Answer/End or the dialer's own actions). */
    val isCall: Boolean,
    val isAnswer: Boolean = false,
)

/** An action on a call notification needs Calls on for the asking Mac; other actions need only Notifications. */
internal fun notificationActionAllowed(isCallAction: Boolean, callsEnabled: Boolean): Boolean =
    !isCallAction || callsEnabled

/** The actions a Mac receives with a notification: none on a call when Calls is off for that Mac. */
internal fun <T> forwardedActionsFor(actions: List<T>, isCall: Boolean, callsEnabled: Boolean): List<T> =
    if (isCall && !callsEnabled) emptyList() else actions

internal class ForwardedNotificationRegistry(
    private val limit: Int = 512,
    private val isPinned: (String) -> Boolean = { false },
) {
    private data class Entry(val systemKey: String, val packageName: String)
    private val entriesByNotificationId = linkedMapOf<String, Entry>()

    @Synchronized
    fun record(notificationId: String, systemKey: String, packageName: String) {
        entriesByNotificationId.remove(notificationId)
        entriesByNotificationId[notificationId] = Entry(systemKey, packageName)
        while (entriesByNotificationId.size > limit) {
            val oldest = entriesByNotificationId.keys.firstOrNull { !isPinned(it) } ?: break
            entriesByNotificationId.remove(oldest)
        }
    }

    @Synchronized
    fun systemKey(notificationId: String): String? = entriesByNotificationId[notificationId]?.systemKey

    @Synchronized
    fun removeNotificationId(notificationId: String): String? = entriesByNotificationId.remove(notificationId)?.systemKey

    @Synchronized
    fun removeSystemKey(systemKey: String): String? {
        val notificationId = entriesByNotificationId.entries.firstOrNull { it.value.systemKey == systemKey }?.key ?: return null
        entriesByNotificationId.remove(notificationId)
        return notificationId
    }

    /** Android removals remain useful after this bounded index evicts an ordinary notification. */
    @Synchronized
    fun removedBySystem(systemKey: String): String = removeSystemKey(systemKey) ?: notificationToken(systemKey)

    @Synchronized
    fun removePackage(packageName: String): List<String> {
        val notificationIds = entriesByNotificationId.filterValues { it.packageName == packageName }.keys.toList()
        notificationIds.forEach(entriesByNotificationId::remove)
        return notificationIds
    }
}

/** Guarded by notificationStateLock. A rebind can reuse the same service and system keys. */
internal class SmsLookupTracker {
    private val generations = mutableMapOf<String, Long>()
    private val interrupted = mutableSetOf<String>()
    private var next = 0L
    var epoch = 0L
        private set

    fun begin(id: String): Long = (++next).also { generations[id] = it }
    operator fun get(id: String): Long? = generations[id]
    fun remove(id: String) {
        generations.remove(id)
        interrupted.remove(id)
    }
    fun disconnect() {
        epoch++
        interrupted.addAll(generations.keys)
        generations.clear()
    }
    fun takeReconciliationIds(): Set<String> = (interrupted + generations.keys).also { interrupted.clear() }
}

internal fun staleForwardedNotificationIds(
    trackedNotificationIds: Collection<String>,
    activeNotificationIds: Set<String>,
): List<String> = trackedNotificationIds.filterNot(activeNotificationIds::contains)

internal fun notificationToken(systemKey: String): String = MessageDigest.getInstance("SHA-256")
    .digest(systemKey.toByteArray(Charsets.UTF_8))
    .joinToString("") { "%02x".format(it.toInt() and 0xff) }

/** A conversation may reuse its notification key for many messages. Reposts retain their event ID;
 * a new message changes it without putting message text or sender names in a routing identifier. */
@Suppress("DEPRECATION")
internal fun notificationMessageEventId(
    notificationId: String, packageName: String, notification: Notification, title: String, text: String,
    sms: Boolean, email: Boolean,
): String? {
    if (notification.category == Notification.CATEGORY_CALL) return null
    val latest = runCatching { NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(notification)?.messages?.lastOrNull() }.getOrNull()
    if (latest == null && !sms && !email && notification.category !in setOf(Notification.CATEGORY_MESSAGE, Notification.CATEGORY_EMAIL)) return null
    val timestamp = (latest?.timestamp ?: 0).coerceAtLeast(0)
    // Generic post/when clocks can change on a repost. Without message metadata, use content;
    // identical messages from such an app cannot be distinguished safely from a repost.
    // A null metadata sender means the current user, not the rendered conversation title.
    // Presentation changes must not turn that same message into a new routing event.
    val sender = if (latest == null) title else latest.sender?.toString().orEmpty()
    val message = if (latest == null) text else latest.text?.toString().orEmpty()
    val identity = org.json.JSONArray(listOf(notificationId, packageName, timestamp,
        sender.take(1_024), message.take(8_192))).toString()
    return notificationToken(identity)
}

internal fun notificationActionToken(notificationId: String, index: Int): String = notificationToken("$notificationId\u0000$index")

internal fun isTelephonyCallSource(
    packageName: String,
    defaultDialerPackage: String?,
    systemDialerPackage: String?,
    isSystemInCallService: () -> Boolean,
): Boolean = packageName == defaultDialerPackage || packageName == systemDialerPackage || isSystemInCallService()

internal fun shouldIgnoreOngoingNotification(flags: Int, category: String?): Boolean =
    flags and Notification.FLAG_ONGOING_EVENT != 0 && category != Notification.CATEGORY_CALL

internal fun notificationCallType(value: Int): String = when (value) {
    1 -> "incoming"
    2 -> "ongoing"
    3 -> "screening"
    else -> "unknown"
}

internal fun telephonyCallType(value: Int): String? = when (value) {
    TelephonyManager.CALL_STATE_RINGING -> "incoming"
    TelephonyManager.CALL_STATE_OFFHOOK -> "ongoing"
    TelephonyManager.CALL_STATE_IDLE -> "idle"
    else -> null
}

object NotificationAccess {
    fun isEnabled(context: Context): Boolean {
        val component = ComponentName(context, ContinoidNotificationListenerService::class.java)
        val enabled = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
            ?: return false
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == component }
    }
}
