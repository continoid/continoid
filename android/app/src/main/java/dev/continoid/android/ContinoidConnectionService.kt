package dev.continoid.android

import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

class ContinoidConnectionService : Service() {
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var notificationManager: NotificationManager
    private var supportedProfile = true
    private var lastStatus = ""
    private var notificationDismissed = false
    private var wifiKeeper: WifiKeeper? = null
    private var localClipboardAction: ClipboardContextAction? = null
    private var pendingLocalClipboardAction: PendingIntent? = null
    private var firstInstallTime = 0L
    private var lastUpdateTime = 0L

    override fun onCreate() {
        super.onCreate()
        val continoid = application as ContinoidApplication
        notificationManager = getSystemService(NotificationManager::class.java)
        notificationManager.createNotificationChannel(
            NotificationChannel(CONNECTION_CHANNEL_ID, getString(R.string.channel_connection), NotificationManager.IMPORTANCE_LOW).apply {
                description = getString(R.string.channel_connection_detail)
                setSound(null, null)
                enableVibration(false)
            },
        )
        if (!continoid.isPrimaryUser || !continoid.isContinoidEnabled) {
            supportedProfile = false
            // Satisfy startForegroundService()'s contract before stopping immediately.
            val minimal = android.app.Notification.Builder(this, CONNECTION_CHANNEL_ID)
                .setSmallIcon(dev.continoid.android.R.drawable.ic_continoid_notification)
                .setContentTitle(getString(R.string.brand_name))
                .build()
            runCatching {
                AppNotifications.startForeground(this, NOTIFICATION_ID, minimal)
                AppNotifications.stopForeground(this, NOTIFICATION_ID)
            }
            stopSelf()
            return
        }
        notificationManager.createNotificationChannel(
            NotificationChannel(TRANSFER_CHANNEL_ID, getString(R.string.channel_transfers), NotificationManager.IMPORTANCE_LOW).apply {
                description = getString(R.string.channel_transfers_detail)
                setSound(null, null)
                enableVibration(false)
            },
        )
        notificationManager.createNotificationChannel(
            NotificationChannel(FIND_CHANNEL_ID, getString(R.string.channel_find), NotificationManager.IMPORTANCE_HIGH).apply {
                description = getString(R.string.channel_find_detail)
                setSound(null, null)
                enableVibration(false)
            },
        )
        lastStatus = getString(R.string.service_status_waiting)
        runCatching { packageManager.getPackageInfo(packageName, 0) }.onSuccess {
            firstInstallTime = it.firstInstallTime
            lastUpdateTime = it.lastUpdateTime
        }
        AppNotifications.startForeground(this, NOTIFICATION_ID, buildNotification(lastStatus))
        // Just after a fresh install the clipboard controls are standard actions (FRESH_INSTALL_STANDARD_MS); the
        // full-width buttons return when that time is up.
        if (!customNotificationLayoutsAllowed(System.currentTimeMillis(), firstInstallTime, lastUpdateTime)) {
            val wait = firstInstallTime + FRESH_INSTALL_STANDARD_MS - System.currentTimeMillis()
            serviceScope.launch {
                delay(wait.coerceIn(0, FRESH_INSTALL_STANDARD_MS) + 1_000)
                refreshNotification()
            }
        }
        serviceScope.launch {
            val pairing = (application as ContinoidApplication).pairing
            combine(pairing.connections, pairing.pairingFlow) { connections, flow ->
                connectionStatus(connections, flow) { id, args -> getString(id, *args.toTypedArray()) } to (flow is PairingState.Verification)
            }
                .distinctUntilChanged()
                .collect { (status, confirming) ->
                    lastStatus = status
                    // "Confirm the code" while pairing is a prompt: it does not wait behind status updates.
                    refreshNotification(if (confirming) NotificationUrgency.IMMEDIATE else NotificationUrgency.NORMAL)
                }
        }
        // Each of these re-posted the connection notification on every change, up to five posts for one event; they
        // now ask the throttle, which posts the latest state once.
        serviceScope.launch { continoid.pairing.fileTransferActive.collect { refreshNotification() } }
        serviceScope.launch {
            var clipboardEnabled = continoid.settings.state.value.clipboardNotificationEnabled
            continoid.settings.state.collect { settings ->
                // Explicitly enabling the clipboard notification shows its controls again after a dismissal.
                if (!clipboardEnabled && settings.clipboardNotificationEnabled) notificationDismissed = false
                clipboardEnabled = settings.clipboardNotificationEnabled
                refreshNotification()
            }
        }
        serviceScope.launch { continoid.pairing.connections.collect { refreshNotification() } }
        // Switching between two connected Macs does not change the connection list.
        serviceScope.launch {
            continoid.pairing.state.map { it as? PairingState.Connected }.distinctUntilChanged().collect {
                refreshNotification(NotificationUrgency.IMMEDIATE)
            }
        }
        serviceScope.launch { continoid.clipboardContext.action.collect { refreshNotification() } }
        serviceScope.launch { continoid.pairing.fileTransfers.collect(::updateTransferNotifications) }
        FolderNotifier.ensureChannels(this)
        serviceScope.launch { continoid.pairing.folderQuestions.collect(::updateFolderQuestionNotifications) }
        serviceScope.launch { continoid.pairing.clipboardInbox.progress.collect(::updatePasteNotifications) }
        serviceScope.launch { continoid.updater.runPeriodicChecks() }
        // Calls hold Update all devices automatically: looked at every few seconds while connected.
        serviceScope.launch { continoid.busyMonitor.watchCalls() }
        // Optional background clipboard: run the READ_LOGS source only while it is enabled, automatic
        // clipboard is on, and a device is connected. Stops on disconnect, when off, or when the
        // service stops.
        serviceScope.launch {
            combine(continoid.settings.state, continoid.pairing.state) { settings, pairingState ->
                settings.backgroundClipboardEnabled && settings.autoClipboardGlobal && pairingState is PairingState.Connected
            }.distinctUntilChanged().collect { active ->
                if (active) continoid.backgroundClipboardSource.start() else continoid.backgroundClipboardSource.stop()
            }
        }
        // Optional Wi-Fi lock (Android 13 and older): held while the service runs and the setting is on.
        val keeper = WifiKeeper(this).also { wifiKeeper = it }
        serviceScope.launch {
            continoid.settings.state.map { it.keepWifiAwake }.distinctUntilChanged().collect(keeper::set)
        }
        serviceScope.launch {
            continoid.pairing.phoneRinging.collect { ringing ->
                if (ringing) AppNotifications.post(this@ContinoidConnectionService, FIND_NOTIFICATION_ID, buildFindNotification(), urgency = NotificationUrgency.IMMEDIATE)
                else AppNotifications.cancel(this@ContinoidConnectionService, FIND_NOTIFICATION_ID)
            }
        }
    }

    private val notificationIdLock = Any()
    private val transferNotificationIds = linkedMapOf<String, Int>()
    private val usedTransferIds = mutableSetOf<Int>()
    private var nextTransferSlot = 0
    private val pasteNotificationIds = linkedMapOf<String, Int>()
    private val usedPasteIds = mutableSetOf<Int>()
    private var nextPasteSlot = 0
    private val shownTransferNotifications = mutableSetOf<Int>()

    private fun updateTransferNotifications(transfers: Map<String, FileTransferState>) {
        // Queued files get no notification until they start: 50 queued files must not post 50 "Cancel" notifications.
        val active = notifiableTransfers(transfers)
        val activeTransferKeys = active.mapTo(mutableSetOf()) { it.id }
        val activeIds = synchronized(notificationIdLock) {
            val removed = transferNotificationIds.entries.filter { it.key !in activeTransferKeys }
            removed.forEach { (key, id) ->
                transferNotificationIds.remove(key)
                usedTransferIds.remove(id)
            }
            active.map { allocateTransferIdLocked(it.id) }.toSet()
        }
        // A transfer that ended (done, failed or cancelled) loses its notification at once, with any update still
        // waiting for it.
        (shownTransferNotifications - activeIds).forEach { AppNotifications.cancel(this, it) }
        shownTransferNotifications.clear()
        shownTransferNotifications.addAll(activeIds)
        // One update a second per transfer; the throttle keeps the latest and builds only that one.
        active.forEach { transfer ->
            AppNotifications.post(this, transferNotificationId(transfer.id), minIntervalMs = AppNotifications.PROGRESS_INTERVAL_MS) {
                transferNotification(transfer)
            }
        }
    }

    private fun transferNotification(transfer: FileTransferState): android.app.Notification {
        val notificationId = transferNotificationId(transfer.id)
        val cancelTransfer = PendingIntent.getService(
            this,
            notificationId,
            Intent()
                .setComponent(ComponentName(this, ContinoidConnectionService::class.java))
                .setAction(ACTION_CANCEL_TRANSFER)
                .putExtra(EXTRA_TRANSFER_ID, transfer.id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val folder = transfer.folder
        // One notification per folder: "Photos · 37 of 124 files", Cancel cancels the whole folder.
        val builder = android.app.Notification.Builder(this, TRANSFER_CHANNEL_ID)
            .setSmallIcon(dev.continoid.android.R.drawable.ic_continoid_notification)
            .setContentTitle(if (folder != null) FolderNotifier.progressTitle(this, folder) else transfer.name)
            .setContentText(if (folder != null) FolderNotifier.progressText(this, folder) else compactTransferStatus(transfer))
            .setSubText(transfer.progressPercent?.let { "$it%" })
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(android.app.Notification.CATEGORY_PROGRESS)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                getString(if (folder != null) R.string.action_cancel else R.string.file_notification_cancel),
                cancelTransfer,
            )
        transfer.progressPercent?.let { builder.setProgress(100, it, false) }
            ?: builder.setProgress(0, 0, true)
        return builder.build()
    }

    private val shownFolderQuestions = mutableMapOf<String, dev.continoid.android.folders.FolderQuestion>()

    /** The phone's folder questions (6.4); a question that is answered, cancelled or timed out loses its notification. */
    private fun updateFolderQuestionNotifications(questions: List<dev.continoid.android.folders.FolderQuestion>) {
        val current = questions.associateBy { it.folderTransferId }
        (shownFolderQuestions.keys - current.keys).forEach { AppNotifications.cancel(this, FolderNotifier.questionNotificationId(it)) }
        shownFolderQuestions.keys.retainAll(current.keys)
        current.values.forEach { question ->
            if (shownFolderQuestions[question.folderTransferId] == question) return@forEach
            shownFolderQuestions[question.folderTransferId] = question
            val notification = FolderNotifier.question(this, question) { choice ->
                PendingIntent.getService(
                    this,
                    FolderNotifier.questionNotificationId(question.folderTransferId) * 8 + choice.ordinal,
                    Intent()
                        .setComponent(ComponentName(this, ContinoidConnectionService::class.java))
                        .setAction(ACTION_FOLDER_ANSWER)
                        .putExtra(EXTRA_TRANSFER_ID, question.folderTransferId)
                        .putExtra(EXTRA_FOLDER_CHOICE, choice.wire),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            }
            AppNotifications.post(this, FolderNotifier.questionNotificationId(question.folderTransferId), notification, urgency = NotificationUrgency.IMMEDIATE)
        }
    }

    private val shownPasteNotifications = mutableSetOf<Int>()

    /** A paste waiting on a big item from the Mac shows its progress, with Cancel. */
    private fun updatePasteNotifications(fetches: List<ClipFetchProgress>) {
        val big = fetches.filter { it.size >= PASTE_NOTIFICATION_MIN_BYTES }
        val activePasteKeys = big.mapTo(mutableSetOf()) { it.transferId }
        val ids = synchronized(notificationIdLock) {
            val removed = pasteNotificationIds.entries.filter { it.key !in activePasteKeys }
            removed.forEach { (key, id) ->
                pasteNotificationIds.remove(key)
                usedPasteIds.remove(id)
            }
            big.map { allocatePasteIdLocked(it.transferId) }.toSet()
        }
        (shownPasteNotifications - ids).forEach { AppNotifications.cancel(this, it) }
        shownPasteNotifications.clear()
        shownPasteNotifications.addAll(ids)
        big.forEach { fetch ->
            // The last step (all of it here) does not wait behind progress.
            val urgency = if (fetch.received < fetch.size) NotificationUrgency.NORMAL else NotificationUrgency.IMMEDIATE
            AppNotifications.post(this, pasteNotificationId(fetch.transferId), urgency = urgency, minIntervalMs = AppNotifications.PROGRESS_INTERVAL_MS) {
                pasteNotification(fetch)
            }
        }
    }

    private fun pasteNotification(fetch: ClipFetchProgress): android.app.Notification {
        val notificationId = pasteNotificationId(fetch.transferId)
        val cancel = PendingIntent.getService(
            this,
            notificationId,
            Intent()
                .setComponent(ComponentName(this, ContinoidConnectionService::class.java))
                .setAction(ACTION_CANCEL_PASTE)
                .putExtra(EXTRA_TRANSFER_ID, fetch.transferId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val percent = if (fetch.size <= 0) 100 else ((fetch.received * 100) / fetch.size).toInt().coerceIn(0, 100)
        val showName = (application as ContinoidApplication).uiPreferences.showPreviews.value
        return android.app.Notification.Builder(this, TRANSFER_CHANNEL_ID)
            .setSmallIcon(dev.continoid.android.R.drawable.ic_continoid_notification)
            .setContentTitle(getString(R.string.paste_progress_title, fetch.peerName))
            .setContentText(
                if (showName) getString(R.string.paste_progress_detail, fetch.name, percent)
                else getString(R.string.paste_progress_detail_unnamed, percent),
            )
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(android.app.Notification.CATEGORY_PROGRESS)
            .setProgress(100, percent, false)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, getString(R.string.action_cancel), cancel)
            .build()
    }

    private fun compactTransferStatus(transfer: FileTransferState): String {
        val detail = transfer.status.substringAfter(": ", transfer.status)
        return detail
            .replace(Regex("^(Sending|Receiving)\\s+${Regex.escape(transfer.name)}:?\\s*"), "")
            .ifBlank { getString(if (transfer.progressPercent == null) R.string.file_status_preparing else R.string.file_status_transferring) }
    }

    private fun transferNotificationId(transferId: String): Int = synchronized(notificationIdLock) {
        allocateTransferIdLocked(transferId)
    }

    private fun pasteNotificationId(transferId: String): Int = synchronized(notificationIdLock) {
        allocatePasteIdLocked(transferId)
    }

    private fun allocateTransferIdLocked(transferId: String): Int {
        transferNotificationIds[transferId]?.let { return it }
        repeat(NOTIFICATION_POOL_SIZE) {
            val candidate = TRANSFER_ID_BASE + nextTransferSlot
            nextTransferSlot = (nextTransferSlot + 1) % NOTIFICATION_POOL_SIZE
            if (usedTransferIds.add(candidate)) {
                transferNotificationIds[transferId] = candidate
                return candidate
            }
        }
        return TRANSFER_ID_BASE + (transferId.hashCode() and 0x7fffffff) % NOTIFICATION_POOL_SIZE
    }

    private fun allocatePasteIdLocked(transferId: String): Int {
        pasteNotificationIds[transferId]?.let { return it }
        repeat(NOTIFICATION_POOL_SIZE) {
            val candidate = PASTE_ID_BASE + nextPasteSlot
            nextPasteSlot = (nextPasteSlot + 1) % NOTIFICATION_POOL_SIZE
            if (usedPasteIds.add(candidate)) {
                pasteNotificationIds[transferId] = candidate
                return candidate
            }
        }
        return PASTE_ID_BASE + (transferId.hashCode() and 0x7fffffff) % NOTIFICATION_POOL_SIZE
    }

    /** Posts the connection notification's latest state through the throttle, built when it goes out. */
    private fun refreshNotification(urgency: NotificationUrgency = NotificationUrgency.NORMAL) {
        if (notificationDismissed) return
        AppNotifications.post(this, NOTIFICATION_ID, urgency = urgency) { buildNotification(lastStatus) }
    }

    private fun buildNotification(status: String): android.app.Notification {
        val openAppIntent = Intent()
            .setComponent(ComponentName(this, MainActivity::class.java)).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pendingOpenApp = PendingIntent.getActivity(
            this,
            0,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val captureIntent = Intent()
            .setComponent(ComponentName(this, ClipboardCaptureActivity::class.java)).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_NEW_DOCUMENT or
                Intent.FLAG_ACTIVITY_MULTIPLE_TASK or
                Intent.FLAG_ACTIVITY_NO_ANIMATION
        }
        val pendingCapture = PendingIntent.getActivity(
            this,
            1,
            captureIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val dismissNotification = PendingIntent.getService(
            this,
            3,
            Intent()
                .setComponent(ComponentName(this, ContinoidConnectionService::class.java))
                .setAction(ACTION_DISMISS_NOTIFICATION),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = android.app.Notification.Builder(this, CONNECTION_CHANNEL_ID)
            .setSmallIcon(dev.continoid.android.R.drawable.ic_continoid_notification)
            .setContentTitle(getString(R.string.brand_name))
            .setContentText(status)
            .setCategory(android.app.Notification.CATEGORY_SERVICE)
            .setVisibility(android.app.Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setContentIntent(pendingOpenApp)
            .setDeleteIntent(dismissNotification)
            .setAutoCancel(false)
            .setOngoing(false)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
            notification.setForegroundServiceBehavior(android.app.Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        val continoid = application as ContinoidApplication
        val pairing = continoid.pairing
        val connected = pairing.state.value as? PairingState.Connected
        val connectedDeviceId = connected?.deviceId
        if (continoid.settings.state.value.clipboardNotificationEnabled &&
            connectedDeviceId != null && pairing.isFeatureAvailable(ContinoidFeature.CLIPBOARD)) {
            val action = continoid.clipboardContext.action.value
            val pendingLocal = localClipboardPendingIntent(action, captureIntent)
            val capture = if (continoid.settings.state.value.screenshotSendEnabled &&
                pairing.isFeatureAvailable(ContinoidFeature.FILES, connectedDeviceId)) {
                PendingIntent.getActivity(
                    this, 8, Intent(captureIntent).setAction(ClipboardCaptureActivity.ACTION_SEND_SCREEN_CAPTURE)
                        .setData(android.net.Uri.Builder().scheme("continoid").authority("screen-capture").appendPath(connectedDeviceId).build())
                        .putExtra(ClipboardCaptureActivity.EXTRA_DEVICE_ID, connectedDeviceId),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            } else null
            notification.clipboardControls(
                this, status, pendingCapture, pendingLocal, action?.kind,
                customLayouts = customNotificationLayoutsAllowed(System.currentTimeMillis(), firstInstallTime, lastUpdateTime),
                screenCapture = capture?.let { ScreenCaptureAction(connected.peerName, it) },
            )
        } else localClipboardPendingIntent(null, captureIntent)
        return notification.build()
    }

    private fun localClipboardPendingIntent(action: ClipboardContextAction?, capture: Intent): PendingIntent? {
        if (action == localClipboardAction) return pendingLocalClipboardAction
        pendingLocalClipboardAction?.cancel()
        localClipboardAction = action
        pendingLocalClipboardAction = action?.let {
            val open = Intent(capture)
                .setAction(ClipboardCaptureActivity.ACTION_OPEN_CONTEXT)
                .putExtra(ClipboardCaptureActivity.EXTRA_CONTEXT_KIND, it.kind.name)
                .putExtra(ClipboardCaptureActivity.EXTRA_CONTEXT_FINGERPRINT, it.fingerprint)
            PendingIntent.getActivity(this, 6, open, PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        return pendingLocalClipboardAction
    }

    private fun buildFindNotification(): android.app.Notification {
        val stop = PendingIntent.getService(
            this,
            5,
            Intent()
                .setComponent(ComponentName(this, ContinoidConnectionService::class.java))
                .setAction(ACTION_STOP_FINDING),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return android.app.Notification.Builder(this, FIND_CHANNEL_ID)
            .setSmallIcon(dev.continoid.android.R.drawable.ic_continoid_notification)
            .setContentTitle(getString(R.string.find_notification_title))
            .setContentText(getString(R.string.find_notification_text))
            .setCategory(android.app.Notification.CATEGORY_ALARM)
            .setVisibility(android.app.Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, getString(R.string.action_stop), stop)
            .build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!supportedProfile) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_TURN_OFF) {
            notificationDismissed = true
            val done = java.util.concurrent.CountDownLatch(1)
            var handedOff = false
            try {
                (application as ContinoidApplication).disableContinoid(forShutdown = true) {
                    done.countDown()
                }
                handedOff = true
            } finally {
                if (!handedOff) done.countDown()
                // No waiting update may bring the notification back after the process ends.
                AppNotifications.stopForeground(this, NOTIFICATION_ID)
                stopSelf()
                Thread({
                    // Wait for teardown and preference commit to complete, with a bounded fallback if hung.
                    runCatching { done.await(SHUTDOWN_TIMEOUT_MILLIS, java.util.concurrent.TimeUnit.MILLISECONDS) }
                    android.os.Process.killProcess(android.os.Process.myPid())
                }, "continoid-exit").apply { isDaemon = true; start() }
            }
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_DISMISS_NOTIFICATION) {
            notificationDismissed = true
            AppNotifications.cancel(this, NOTIFICATION_ID)
            return START_STICKY
        }
        if (intent?.action == ACTION_RESTORE_NOTIFICATION) {
            notificationDismissed = false
            refreshNotification(NotificationUrgency.IMMEDIATE)
            return START_STICKY
        }
        if (intent?.action == ACTION_CANCEL_TRANSFER) {
            val transferId = intent.getStringExtra(EXTRA_TRANSFER_ID)
            if (transferId != null) (application as ContinoidApplication).pairing.cancelFileTransfer(transferId)
            else (application as ContinoidApplication).pairing.cancelFileTransfer()
            updateTransferNotifications((application as ContinoidApplication).pairing.fileTransfers.value)
            return START_STICKY
        }
        if (intent?.action == ACTION_FOLDER_ANSWER) {
            val id = intent.getStringExtra(EXTRA_TRANSFER_ID)
            val choice = dev.continoid.android.folders.ConflictChoice.fromWire(intent.getStringExtra(EXTRA_FOLDER_CHOICE))
            if (id != null && choice != null) (application as ContinoidApplication).pairing.answerFolderConflict(id, choice)
            return START_STICKY
        }
        if (intent?.action == ACTION_CANCEL_PASTE) {
            intent.getStringExtra(EXTRA_TRANSFER_ID)?.let((application as ContinoidApplication).pairing.clipboardInbox::cancel)
            return START_STICKY
        }
        if (intent?.action == ACTION_STOP_FINDING) {
            (application as ContinoidApplication).pairing.stopFinding()
            AppNotifications.cancel(this, FIND_NOTIFICATION_ID)
            return START_STICKY
        }
        // onCreate enters the foreground once. Opening the app must not restore a dismissed card.
        return START_STICKY
    }
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        serviceScope.cancel()
        if (supportedProfile) {
            // The service's own notifications go with it, with any update still waiting: a progress notification
            // whose Cancel reaches a stopped service would otherwise stay up.
            (shownTransferNotifications + shownPasteNotifications + NOTIFICATION_ID).forEach { AppNotifications.cancel(this, it) }
        }
        synchronized(notificationIdLock) {
            transferNotificationIds.clear()
            usedTransferIds.clear()
            pasteNotificationIds.clear()
            usedPasteIds.clear()
        }
        wifiKeeper?.set(false)
        pendingLocalClipboardAction?.cancel()
        pendingLocalClipboardAction = null
        if (supportedProfile) (application as ContinoidApplication).clipboardContext.clear()
        if (supportedProfile) runCatching { (application as ContinoidApplication).backgroundClipboardSource.stop() }
        super.onDestroy()
    }

    companion object {
        internal const val CONNECTION_CHANNEL_ID = "continoid_clipboard_v2"
        private const val NOTIFICATION_ID = 42_458
        private const val TRANSFER_CHANNEL_ID = "continoid_file_transfers_v1"
        private const val FIND_CHANNEL_ID = "continoid_find_device_v1"
        private const val FIND_NOTIFICATION_ID = 42_459
        private const val ACTION_RESTORE_NOTIFICATION = "dev.continoid.android.RESTORE_NOTIFICATION"
        private const val ACTION_DISMISS_NOTIFICATION = "dev.continoid.android.DISMISS_NOTIFICATION"
        const val ACTION_TURN_OFF = "dev.continoid.android.TURN_OFF"
        private const val ACTION_CANCEL_TRANSFER = "dev.continoid.android.CANCEL_TRANSFER"
        private const val ACTION_STOP_FINDING = "dev.continoid.android.STOP_FINDING"
        private const val ACTION_CANCEL_PASTE = "dev.continoid.android.CANCEL_PASTE"
        private const val PASTE_NOTIFICATION_MIN_BYTES = 1_000_000L
        private const val TRANSFER_ID_BASE = 50_000
        private const val PASTE_ID_BASE = 56_000
        private const val NOTIFICATION_POOL_SIZE = 5_000
        private const val SHUTDOWN_TIMEOUT_MILLIS = 5_000L
        private const val EXTRA_TRANSFER_ID = "dev.continoid.android.extra.TRANSFER_ID"
        private const val ACTION_FOLDER_ANSWER = "dev.continoid.android.FOLDER_ANSWER"
        private const val EXTRA_FOLDER_CHOICE = "dev.continoid.android.extra.FOLDER_CHOICE"
    }
}

class ClipboardCaptureActivity : Activity() {
    private var started = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setDimAmount(0f)
        started = savedInstanceState?.getBoolean(KEY_WAITING_FOR_PHOTOS) == true
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (started && intent?.action == ACTION_SEND_SCREEN_CAPTURE) {
            outState.putBoolean(KEY_WAITING_FOR_PHOTOS, true)
        }
    }

    companion object {
        /** Set by the optional background clipboard source to auto-send silently (no toasts). */
        const val EXTRA_AUTOMATIC = "dev.continoid.android.extra.AUTOMATIC"

        /** Device Controls and widgets: send to this Mac instead of the selected one. */
        const val EXTRA_DEVICE_ID = "dev.continoid.android.extra.DEVICE_ID"
        internal const val ACTION_OPEN_CONTEXT = "dev.continoid.android.OPEN_CLIPBOARD_CONTEXT"
        internal const val EXTRA_CONTEXT_KIND = "dev.continoid.android.extra.CONTEXT_KIND"
        internal const val EXTRA_CONTEXT_FINGERPRINT = "dev.continoid.android.extra.CONTEXT_FINGERPRINT"
        private const val REQUEST_PHOTOS = 7_301
        private const val KEY_WAITING_FOR_PHOTOS = "waiting_for_photos"
        internal const val ACTION_SEND_SCREEN_CAPTURE = "dev.continoid.android.SEND_SCREEN_CAPTURE"
    }

    private var gate: FocusGatedRun? = null

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        gate?.onWindowFocusChanged(hasFocus)
    }

    override fun onDestroy() {
        gate?.cancel()
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        if (started) return
        started = true
        if (intent?.action == ACTION_SEND_SCREEN_CAPTURE) {
            val app = application as ContinoidApplication
            val recipient = intent?.getStringExtra(EXTRA_DEVICE_ID)
            if (!app.isContinoidEnabled || recipient == null || app.pairing.captureRecipient() != recipient) {
                Toast.makeText(this, R.string.destination_unavailable, Toast.LENGTH_LONG).show()
                close()
                return
            }
            val permissions = PhotoPermissions.request.filter { checkSelfPermission(it) != android.content.pm.PackageManager.PERMISSION_GRANTED }
                .filterNot { android.os.Build.VERSION.SDK_INT >= 34 && it == android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED }.toMutableList()
            if (android.os.Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(android.Manifest.permission.READ_MEDIA_VIDEO) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                permissions += android.Manifest.permission.READ_MEDIA_VIDEO
            }
            if (permissions.isEmpty() || PhotoPermissions.access(this) == PhotoAccess.PARTIAL) {
                sendScreenCapture()
            } else {
                if (android.os.Build.VERSION.SDK_INT >= 34) permissions += android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
                requestPermissions(permissions.toTypedArray(), REQUEST_PHOTOS)
            }
            return
        }
        // Clipboard access is allowed only to the app with input focus. From the Quick Settings tile
        // the shade is still collapsing after onResume, so wait for window focus (1.5 s fallback).
        gate = FocusGatedRun(Handler(Looper.getMainLooper())) {
            val app = application as ContinoidApplication
            val pairing = app.pairing
            if (intent?.action == ACTION_OPEN_CONTEXT) {
                openClipboardContext(app)
                close()
                return@FocusGatedRun
            }
            // Background trigger (optional READ_LOGS source): auto-send silently through the same
            // path as a copy made while Continoid is open, with the same skip rules.
            if (intent?.getBooleanExtra(EXTRA_AUTOMATIC, false) == true) {
                pairing.autoSendClip(pairing.readClipForAutomaticSend())
                close()
                return@FocusGatedRun
            }
            val deviceId = intent?.getStringExtra(EXTRA_DEVICE_ID)?.takeIf { it.isNotBlank() }
            sendClipboard(applicationContext, pairing, pairing.readClipForManualSend(deviceId), deviceId)
            close()
        }.also { it.arm() }
        // Focus may already be here by the time onResume runs.
        if (hasWindowFocus()) gate?.onWindowFocusChanged(true)
    }

    private fun openClipboardContext(app: ContinoidApplication) {
        val kind = intent?.getStringExtra(EXTRA_CONTEXT_KIND)?.let { value ->
            ClipboardContextKind.entries.firstOrNull { it.name == value }
        }
        val fingerprint = intent?.getStringExtra(EXTRA_CONTEXT_FINGERPRINT)
        // The fallback focus timer must not turn a background clipboard denial into an action.
        val expected = if (kind != null && fingerprint != null) ClipboardContextAction(kind, fingerprint) else null
        // User initiated local intent only. Call uses the dialler; this path never sends to a peer,
        // asks for screenshot access, places a call, or sends an email automatically.
        when (executeClipboardContext(app.clipboardContext, expected, hasWindowFocus(), app.isContinoidEnabled,
            read = { readClipboardContext(this) }, open = ::startActivity)) {
            ClipboardContextOpenResult.OPENED -> Unit
            ClipboardContextOpenResult.CHANGED -> Toast.makeText(this, R.string.clipboard_action_changed, Toast.LENGTH_LONG).show()
            ClipboardContextOpenResult.NO_HANDLER -> Toast.makeText(this, R.string.clipboard_action_no_app, Toast.LENGTH_LONG).show()
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_PHOTOS || intent?.action != ACTION_SEND_SCREEN_CAPTURE || isFinishing) return
        // A dismissed or denied prompt must not fall back to sending a different, older capture.
        if (grantResults.any { it == android.content.pm.PackageManager.PERMISSION_GRANTED }) {
            sendScreenCapture()
        } else {
            Toast.makeText(this, R.string.screen_capture_permission_denied, Toast.LENGTH_LONG).show()
            close()
        }
    }

    private fun sendScreenCapture() {
        val app = application as ContinoidApplication
        val deviceId = intent?.getStringExtra(EXTRA_DEVICE_ID)
        if (deviceId != null && app.isContinoidEnabled && app.pairing.captureRecipient() == deviceId) {
            val context = applicationContext
            app.pairing.sendLatestScreenCapture(deviceId) { Toast.makeText(context, it, Toast.LENGTH_LONG).show() }
        } else {
            Toast.makeText(this, R.string.destination_unavailable, Toast.LENGTH_LONG).show()
        }
        close()
    }

    private fun sendClipboard(appContext: android.content.Context, pairing: PairingCoordinator, clip: LocalClip?, deviceId: String?) {
        if (clip == null || clip == LocalClip.Own) {
            Toast.makeText(
                appContext,
                appContext.getString(if (clip == null) R.string.clip_status_empty else R.string.clip_status_own),
                Toast.LENGTH_SHORT,
            ).show()
            return
        }
        pairing.sendClip(clip, deviceId) { result ->
            Handler(Looper.getMainLooper()).post {
                Toast.makeText(appContext, sendResultMessage(appContext, result), Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun sendResultMessage(context: android.content.Context, result: ClipboardSendResult): String = context.getString(
        when (result) {
            ClipboardSendResult.DELIVERED -> R.string.clip_status_sent_to_mac
            ClipboardSendResult.EMPTY -> R.string.clip_status_empty
            ClipboardSendResult.DISABLED -> R.string.clip_status_off_somewhere
            ClipboardSendResult.NOT_CONNECTED -> R.string.clip_status_clipboard_not_sent
            ClipboardSendResult.CONNECTION_LOST -> R.string.clip_status_connection_lost
            ClipboardSendResult.NO_ACKNOWLEDGEMENT -> R.string.clip_status_mac_no_ack
            ClipboardSendResult.TOO_LARGE -> R.string.clip_status_too_large_short
        },
    )

    private fun close() {
        if (isFinishing) return
        finishAndRemoveTask()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
