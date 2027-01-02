package dev.continoid.android

import android.Manifest
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Base64
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.ui.draw.rotate
import dev.continoid.android.ui.ContinoidIcons
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import dev.continoid.android.activity.ActivityItem
import dev.continoid.android.activity.ActivityLog
import dev.continoid.android.ui.DeviceActions
import dev.continoid.android.ui.DeviceGlyph
import dev.continoid.android.ui.DeviceRing
import dev.continoid.android.ui.DeviceScreen
import dev.continoid.android.ui.DeviceTab
import dev.continoid.android.ui.DeviceState
import dev.continoid.android.ui.HomeActions
import dev.continoid.android.ui.HomeScreen
import dev.continoid.android.ui.HomeState
import dev.continoid.android.ui.LiveActions
import dev.continoid.android.ui.PairingReadyCard
import dev.continoid.android.ui.PairingSheet
import dev.continoid.android.ui.PairingSheetActions
import dev.continoid.android.ui.LiveCard
import dev.continoid.android.ui.lastSeenText
import dev.continoid.android.ui.LocalShowPreviews
import dev.continoid.android.ui.MotionNavHost
import dev.continoid.android.ui.NotificationAppsScreen
import dev.continoid.android.ui.NotificationAppsState
import dev.continoid.android.ui.PermissionRow
import dev.continoid.android.ui.RemoteRoute
import dev.continoid.android.remote.RemoteInputController
import dev.continoid.android.remote.RemoteInputPreferences
import dev.continoid.android.remote.RemoteShortcuts
import dev.continoid.android.remote.VolumeKeyRouter
import dev.continoid.android.ui.RingState
import dev.continoid.android.ui.Route
import dev.continoid.android.ui.SettingsActions
import dev.continoid.android.ui.CodeTestActions
import dev.continoid.android.ui.CodeTestScreen
import dev.continoid.android.ui.CodesSettingsActions
import dev.continoid.android.ui.CodesSettingsState
import dev.continoid.android.ui.FocusSettingsActions
import dev.continoid.android.ui.FocusSettingsState
import dev.continoid.android.ui.PerfTestActions
import dev.continoid.android.ui.PerfTestScreen
import dev.continoid.android.bench.AndroidBenchProbe
import dev.continoid.android.bench.BenchService
import dev.continoid.android.bench.BenchState
import dev.continoid.android.ui.SettingsScreen
import dev.continoid.android.ui.SettingsSection
import dev.continoid.android.ui.SettingsState
import dev.continoid.android.ui.applySingleDeviceChoice
import dev.continoid.android.ui.SettingsDeepLink
import dev.continoid.android.ui.settingsRoute
import dev.continoid.android.ui.UiPreferences
import dev.continoid.android.ui.deviceIcon
import dev.continoid.android.ui.deviceRings
import dev.continoid.android.ui.liveTransfers
import dev.continoid.android.ui.showsCancelAll
import dev.continoid.android.ui.motion.LocalMotion
import dev.continoid.android.ui.motion.rememberAnimatorScale
import dev.continoid.android.ui.motion.resolveMotion
import dev.continoid.android.ui.notificationAppCounts
import dev.continoid.android.ui.rememberBackStack
import dev.continoid.android.ui.sendTarget
import dev.continoid.android.ui.style
import dev.continoid.android.ui.theme.ContinoidTheme
import dev.continoid.android.ui.theme.ContinoidType
import dev.continoid.android.ui.theme.ScreenBackdrop
import dev.continoid.core.discovery.DiscoveredPeer
import dev.continoid.core.discovery.NsdDiscoveryService
import java.io.File
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.withContext

private enum class PermissionPrompt {
    ContinoidNotifications,
    NotificationForwarding,
    DirectCalls,
}



/** Codes from messages: what the activity hands the UI (the link, code access, the Code reader test). */
/** Agent devices: a continoid://pair link that opened the app, and an agent notification that was tapped. */
private class AgentHooks(
    val inviteLink: String?,
    val onInviteHandled: () -> Unit,
    /** An agent's page to open, and the question to answer there. */
    val open: Pair<String, String?>?,
    val onOpenHandled: () -> Unit,
    /** This phone's control service, which an invite must name. */
    val controlUrl: String,
)

private class CodesHooks(
    val linker: dev.continoid.android.codes.CompanionLinker,
    val access: dev.continoid.android.codes.CodeAccessMonitor,
    /** A Mac asked for the link (its notification was tapped); empty means any Mac. */
    val linkRequest: String?,
    val onLinkRequestHandled: () -> Unit,
    val smsDenied: Boolean,
    val smsGranted: Boolean,
    val startTest: (Int) -> Unit,
    val stopTest: () -> Unit,
    val restart: () -> Unit,
    val openAppSettings: () -> Unit,
    /** The link picker's choice (empty: none). */
    val pickedTarget: String?,
    val pickTarget: (String) -> Unit,
    val linkRecord: dev.continoid.android.codes.CodeLinkRecord,
)

class MainActivity : ComponentActivity() {
    private lateinit var discovery: NsdDiscoveryService
    private lateinit var pairing: PairingCoordinator
    private lateinit var continoidSettings: ContinoidSettings
    private var notificationAccessEnabled by mutableStateOf(false)
    private var appNotificationsEnabled by mutableStateOf(false)
    private var readLogsGranted by mutableStateOf(false)
    /** A folder question notification was tapped: show that question's sheet. */
    private var folderQuestion by mutableStateOf<String?>(null)
    private var batteryExempt by mutableStateOf(true)
    /** Focus sync: Android lets Continoid change Do Not Disturb. */
    private var dndAccess by mutableStateOf(false)
    /** The launcher's Remote control quick action asked for this Mac. */
    private var remoteTarget by mutableStateOf<String?>(null)
    /** A notification asked for a Settings page (a [SettingsSection] name), e.g. Updates. */
    private var settingsTarget by mutableStateOf<String?>(null)
    private var showOnboarding by mutableStateOf(false)
    /** v0.10 setup, Permissions, Reset and What's new. */
    private lateinit var setupHooks: SetupHooks
    /** Codes from messages: the Mac chosen in the link picker. */
    private var pickedLinkTarget by mutableStateOf<String?>(null)
    private val notificationPermissionLauncher = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        refreshPermissionState()
    }
    /** Photo access for Settings > Clipboard > Show Send last screen capture. */
    private val screenshotAccess = ScreenshotAccessController(this) { continoidSettings }
    private val callPermissionLauncher = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        continoidSettings.setDirectCallsEnabled(hasCallIntegrationPermissions())
        ContinoidNotificationListenerService.callPermissionsChanged()
    }

    /** Codes from messages: "Link this phone to the Mac" (a companion link), from Settings or the Mac's request. */
    private val companionLinker = dev.continoid.android.codes.CompanionLinker(
        this,
        transport = { codeLinkTransport() },
        onLinked = ::companionLinked,
    )
    /** The Mac's link request notification was tapped: link with that Mac. */
    private var linkRequest by mutableStateOf<String?>(null)

    /** A continoid://pair link opened Continoid (remote pairing by invite). Never logged. */
    private var inviteLink by mutableStateOf<String?>(null)

    /** An agent notification was tapped: its page (and the question in it). */
    private var agentOpen by mutableStateOf<Pair<String, String?>?>(null)
    /** Code reader test (lab builds): READ_SMS is asked for only when Start is pressed. */
    private var pendingCodeTest: Int? = null
    private var smsDenied by mutableStateOf(false)
    private var smsGranted by mutableStateOf(false)
    private val smsPermissionLauncher = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        smsGranted = granted
        smsDenied = !granted
        val pending = pendingCodeTest
        pendingCodeTest = null
        if (granted && pending != null) startCodeTest(pending)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val continoid = application as ContinoidApplication
        if (!continoid.isPrimaryUser) {
            setContent { ContinoidTheme { UnsupportedProfile() } }
            return
        }
        // Old explicit share intents use the same sheet without turning Continoid back on.
        if (intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE) {
            startActivity(Intent(intent).setClass(this, SendToMacActivity::class.java))
            finish()
            return
        }
        continoid.enableContinoid()
        // Pre-v0.10 onboarding flag: people who finished it skip setup and get the What's new banner.
        val oldOnboardingCompleted = getSharedPreferences("continoid_onboarding", MODE_PRIVATE)
            .getBoolean("completed", false)
        setupHooks = SetupHooks.create(this, oldOnboardingCompleted, restart = ::restartContinoid, resetHook = continoid::runResetHook)
        showOnboarding = setupHooks.launch.showSetup
        pairing = continoid.pairing
        discovery = continoid.discovery
        continoidSettings = continoid.settings
        remoteTarget = intent.toRemoteTarget()
        if (savedInstanceState == null) settingsTarget = intent.getStringExtra(SettingsDeepLink.EXTRA_SECTION)
        folderQuestion = intent.getStringExtra(FolderNotifier.EXTRA_FOLDER_QUESTION)
        linkRequest = intent.toLinkRequest()
        inviteLink = intent.toInviteLink()
        agentOpen = intent.toAgentOpen()
        intent.removeExtra(SettingsDeepLink.EXTRA_SECTION)
        intent.removeExtra(FolderNotifier.EXTRA_FOLDER_QUESTION)
        if (linkRequest != null) intent.removeExtra(dev.continoid.android.codes.CodeLinkNotifier.EXTRA_DEVICE_ID)
        startForegroundService(Intent(this, ContinoidConnectionService::class.java))
        setContent {
            ContinoidTheme {
                ContinoidApp(
                    discovery = discovery,
                    pairing = pairing,
                    settings = continoid.settings,
                    updater = continoid.updater,
                    updateAll = continoid.updateAll,
                    activityLog = continoid.activityLog,
                    uiPreferences = continoid.uiPreferences,
                    remoteInput = continoid.remoteInput,
                    remotePreferences = continoid.remotePreferences,
                    remoteTarget = remoteTarget,
                    onRemoteTargetHandled = ::clearRemoteTarget,
                    settingsTarget = settingsTarget,
                    onSettingsTargetHandled = { settingsTarget = null },
                    folderQuestion = folderQuestion,
                    onFolderQuestionHandled = { folderQuestion = null },
                    onDeviceNameChanged = continoid::updateDeviceName,
                    appNotificationsEnabled = appNotificationsEnabled,
                    notificationAccessEnabled = notificationAccessEnabled,
                    readLogsGranted = readLogsGranted,
                    batteryExempt = batteryExempt,
                    dndAccess = dndAccess,
                    onOpenDndAccess = ::openDndAccessSettings,
                    onRequestBatteryExemption = ::requestBatteryExemption,
                    onOpenBatterySettings = ::openBatterySettings,
                    onTurnOff = {
                        startService(Intent(this, ContinoidConnectionService::class.java).setAction(ContinoidConnectionService.ACTION_TURN_OFF))
                        finishAndRemoveTask()
                    },
                    onRequestAppNotifications = ::requestAppNotifications,
                    onOpenAppNotificationSettings = ::openAppNotificationSettings,
                    onOpenConnectionNotificationSettings = ::openConnectionNotificationSettings,
                    onOpenNotificationAccessSettings = {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    },
                    onRequestDirectCalls = ::requestDirectCalls,
                    onExportDiagnostics = ::exportDiagnostics,
                    onAddTile = ::requestAddClipboardTile,
                    screenshotAccess = screenshotAccess,
                    codes = CodesHooks(
                        linker = companionLinker,
                        access = continoid.codeAccess,
                        linkRequest = linkRequest,
                        onLinkRequestHandled = { linkRequest = null },
                        smsDenied = smsDenied,
                        smsGranted = smsGranted,
                        startTest = ::requestCodeTest,
                        stopTest = ::finishCodeTest,
                        restart = ::restartForPermissionRemoval,
                        openAppSettings = ::openAppDetails,
                        pickedTarget = pickedLinkTarget,
                        pickTarget = { pickedLinkTarget = it },
                        linkRecord = dev.continoid.android.codes.CodeLinkRecord(this),
                    ),
                    setup = setupHooks,
                    agentHooks = AgentHooks(
                        inviteLink = inviteLink,
                        onInviteHandled = { inviteLink = null; setIntent(Intent(this, MainActivity::class.java)) },
                        open = agentOpen,
                        onOpenHandled = { agentOpen = null },
                        controlUrl = continoid.controlUrl(),
                    ),
                    showOnboarding = showOnboarding,
                    onOnboardingComplete = {
                        setupHooks.store.complete()
                        showOnboarding = false
                    },
                )
            }
        }
    }

    override fun onResume() {
        super.onResume()
        refreshPermissionState()
        if (::pairing.isInitialized) (application as ContinoidApplication).updater.checkOnAppOpen()
        if (::pairing.isInitialized) (application as ContinoidApplication).codeAccess.refresh()
        // Connect anywhere: the foreground is a moment to try a better route (spec 4.6).
        dev.continoid.android.connect.ConnectTiming.mark("app.foreground")
        if (::pairing.isInitialized) {
            val connect = (application as ContinoidApplication).connect
            if (connect.running) {
                Thread({ runCatching { connect.foreground() } }, "continoid-connect-fg").apply { isDaemon = true; start() }
            }
        }
        screenshotAccess.onResume()
        autoSendClipboardOnResume()
    }

    /**
     * Automatic clipboard, phone to Mac: on every resume, read the clipboard (allowed while
     * foreground) and offer a fresh clip (copied within the last 10 minutes) to be sent. The
     * coordinator applies the skip rules, de-duplication and loop prevention.
     */
    private fun autoSendClipboardOnResume() {
        if (!::pairing.isInitialized || !::continoidSettings.isInitialized) return
        if (pairing.state.value !is PairingState.Connected) return
        if (!continoidSettings.state.value.autoClipboardGlobal) return
        val clipboard = getSystemService(ClipboardManager::class.java)
        if (clipboard.primaryClip?.takeIf { it.itemCount > 0 } == null) return
        val timestamp = clipboard.primaryClipDescription?.timestamp ?: 0L
        pairing.autoSendClipOnResume(pairing.readClipForAutomaticSend(), timestamp)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE) {
            startActivity(Intent(intent).setClass(this, SendToMacActivity::class.java))
            setIntent(Intent(this, MainActivity::class.java))
        }
        remoteTarget = intent.toRemoteTarget()
        intent.getStringExtra(SettingsDeepLink.EXTRA_SECTION)?.let {
            settingsTarget = it
            intent.removeExtra(SettingsDeepLink.EXTRA_SECTION)
        }
        intent.getStringExtra(FolderNotifier.EXTRA_FOLDER_QUESTION)?.let {
            folderQuestion = it
            intent.removeExtra(FolderNotifier.EXTRA_FOLDER_QUESTION)
        }
        intent.toLinkRequest()?.let {
            linkRequest = it
            intent.removeExtra(dev.continoid.android.codes.CodeLinkNotifier.EXTRA_DEVICE_ID)
        }
        intent.toInviteLink()?.let { inviteLink = it }
        intent.toAgentOpen()?.let { agentOpen = it }
    }

    /** continoid://pair#<invite> (the deep link); the fragment carries the invite. */
    private fun Intent.toInviteLink(): String? =
        if (action == Intent.ACTION_VIEW && data?.scheme == "continoid" && data?.host == "pair") data?.toString() else null

    private fun Intent.toAgentOpen(): Pair<String, String?>? =
        if (action == dev.continoid.android.agents.AgentNotifier.ACTION_OPEN_AGENT) {
            getStringExtra(dev.continoid.android.agents.AgentNotifier.EXTRA_DEVICE_ID)?.let { it to getStringExtra(dev.continoid.android.agents.AgentNotifier.EXTRA_ASK_ID) }
        } else {
            null
        }

    private fun Intent.toLinkRequest(): String? =
        if (action == dev.continoid.android.codes.CodeLinkNotifier.ACTION_LINK) {
            getStringExtra(dev.continoid.android.codes.CodeLinkNotifier.EXTRA_DEVICE_ID).orEmpty()
        } else {
            null
        }

    private fun codeLinkTransport(): dev.continoid.android.codes.CompanionLinkTransport = object : dev.continoid.android.codes.CompanionLinkTransport {
        override fun linkTarget(): String? {
            val requested = linkRequest?.takeIf { it.isNotEmpty() }
            val supported = pairing.connections.value.filter { it.state.remoteSmsCodes }.map { it.deviceId }
            return requested?.takeIf { it in supported } ?: pickedLinkTarget?.takeIf { it in supported } ?: pairing.companionLinkTarget()
        }

        override fun macTooOld(): Boolean = pairing.companionLinkMacTooOld()

        override fun requestAdvertising(deviceId: String, serviceUuid: java.util.UUID, onResult: (Boolean, String?) -> Unit) =
            pairing.requestCompanionAdvertising(deviceId, serviceUuid, onResult)

        override fun stopAdvertising(deviceId: String, serviceUuid: java.util.UUID, linked: Boolean) {
            // Android's association does not say which Mac it was: remember it for "Linked to ...".
            if (linked) {
                val name = pairing.connections.value.firstOrNull { it.deviceId == deviceId }?.peerName.orEmpty()
                dev.continoid.android.codes.CodeLinkRecord(this@MainActivity).save(dev.continoid.android.codes.CodeLinkMac(deviceId, name))
            }
            pairing.stopCompanionAdvertising(deviceId, serviceUuid, linked)
        }
    }

    /** Android trusts a listener when it connects: reconnect it, then tell the Macs. */
    private fun companionLinked() {
        val continoid = application as ContinoidApplication
        continoid.codeAccess.linkChanged()
        dev.continoid.android.codes.CodeLinkNotifier.dismiss(this)
        ContinoidNotificationListenerService.rebindForTrust(this)
        pairing.sendCodeStatus()
    }

    private fun requestCodeTest(limit: Int) {
        if (checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED) {
            smsGranted = true
            startCodeTest(limit)
        } else {
            pendingCodeTest = limit
            smsPermissionLauncher.launch(Manifest.permission.READ_SMS)
        }
    }

    private fun startCodeTest(limit: Int) {
        val continoid = application as ContinoidApplication
        dev.continoid.android.codes.CodeTestSession.start(
            this, limit, continoid.updater.installedVersionName, continoid.codeAccess,
        )
    }

    /** The test stopped or its run was deleted: ask Android to drop SMS access when Continoid next restarts. */
    private fun finishCodeTest() {
        dev.continoid.android.codes.CodeTestSession.cancel()
        releaseSmsAccess()
    }

    private fun releaseSmsAccess() {
        // Text messages keeps SMS access while it is on.
        if (::continoidSettings.isInitialized && continoidSettings.smsOn()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED
        ) {
            revokeSelfPermissionOnKill(Manifest.permission.READ_SMS)
        }
    }

    /** "Restart Continoid": the revoke takes effect when the process ends; the launcher opens a fresh one. */
    private fun restartForPermissionRemoval() {
        releaseSmsAccess()
        dev.continoid.android.codes.CodeTestSession.delete()
        val launch = packageManager.getLaunchIntentForPackage(packageName)?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        if (launch != null) startActivity(launch)
        finishAffinity()
        Runtime.getRuntime().exit(0)
    }

    /** Focus sync > Follow: Android's Do Not Disturb access page, where Continoid CONTINOID is switched on. */
    private fun openDndAccessSettings() {
        runCatching { startActivity(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)) }
            .onFailure { openAppDetails() }
    }

    private fun openAppDetails() {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
    }

    /** While the presentation remote shows (and Settings allows it), the volume keys change slides. */
    override fun onKeyDown(keyCode: Int, event: android.view.KeyEvent): Boolean {
        val handler = VolumeKeyRouter.handler
        if (handler == null || !isVolumeKey(keyCode)) return super.onKeyDown(keyCode, event)
        if (event.repeatCount == 0) handler(keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP)
        return true
    }

    override fun onKeyUp(keyCode: Int, event: android.view.KeyEvent): Boolean =
        if (VolumeKeyRouter.handler != null && isVolumeKey(keyCode)) true else super.onKeyUp(keyCode, event)

    private fun isVolumeKey(keyCode: Int) =
        keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP || keyCode == android.view.KeyEvent.KEYCODE_VOLUME_DOWN

    private fun Intent.toRemoteTarget(): String? =
        if (action == RemoteShortcuts.ACTION_REMOTE_CONTROL) getStringExtra(RemoteShortcuts.EXTRA_DEVICE_ID)?.takeIf { it.isNotBlank() } else null

    private fun clearRemoteTarget() {
        remoteTarget = null
        setIntent(Intent(this, MainActivity::class.java))
    }

    private fun refreshPermissionState() {
        smsGranted = checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED
        appNotificationsEnabled = getSystemService(NotificationManager::class.java).areNotificationsEnabled()
        notificationAccessEnabled = NotificationAccess.isEnabled(this)
        readLogsGranted = checkSelfPermission(Manifest.permission.READ_LOGS) == PackageManager.PERMISSION_GRANTED
        batteryExempt = PowerFacts.ignoringBatteryOptimizations(this)
        dndAccess = getSystemService(NotificationManager::class.java).isNotificationPolicyAccessGranted
        // Text messages: a permission changed in App info reaches the Macs' status.
        if (::pairing.isInitialized) pairing.smsPermissionsChanged()
        // Calls window: the same for contacts, call history, Phone and the SIM list.
        if (::pairing.isInitialized) pairing.dialerPermissionsChanged()
        if (::pairing.isInitialized) pairing.phoneQuietPermissionsChanged()
        // Settings sync: a permission given just now ends "waiting for permission" on the Macs too.
        (application as? ContinoidApplication)?.syncPermissionsChanged()
        if (
            ::continoidSettings.isInitialized && continoidSettings.state.value.directCallsEnabled &&
            !hasCallIntegrationPermissions()
        ) {
            continoidSettings.setDirectCallsEnabled(false)
            ContinoidNotificationListenerService.callPermissionsChanged()
        }
    }


    private fun requestAppNotifications() {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            openAppNotificationSettings()
        }
    }

    private fun requestDirectCalls() {
        if (hasCallIntegrationPermissions()) {
            continoidSettings.setDirectCallsEnabled(true)
            ContinoidNotificationListenerService.callPermissionsChanged()
        } else {
            callPermissionLauncher.launch(CALL_INTEGRATION_PERMISSIONS)
        }
    }

    private fun hasCallIntegrationPermissions(): Boolean =
        CALL_INTEGRATION_PERMISSIONS.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    private fun openAppNotificationSettings() {
        startActivity(
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName),
        )
    }

    private fun openConnectionNotificationSettings() {
        runCatching {
            startActivity(
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, ContinoidConnectionService.CONNECTION_CHANNEL_ID),
            )
        }.onFailure { openAppNotificationSettings() }
    }

    /** The system's "Let Continoid always run in the background?" dialog. */
    @android.annotation.SuppressLint("BatteryLife")
    private fun requestBatteryExemption() {
        val request = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
        runCatching { startActivity(request) }.onFailure { openBatterySettings() }
    }

    /** App info, where phones such as OnePlus keep their own battery limits too. */
    private fun openBatterySettings() {
        runCatching {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        }
    }

    private fun requestAddClipboardTile() {
        if (Build.VERSION.SDK_INT < 33) return
        val statusBar = getSystemService(android.app.StatusBarManager::class.java) ?: return
        statusBar.requestAddTileService(
            android.content.ComponentName(this, ClipboardTileService::class.java),
            getString(R.string.tile_label),
            android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_continoid_notification),
            mainExecutor,
        ) { result ->
            if (
                result == android.app.StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED ||
                result == android.app.StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED
            ) {
                (application as ContinoidApplication).uiPreferences.setTileAdded(true)
            }
        }
    }

    private fun exportDiagnostics() {
        val report = pairing.diagnosticsReport()
        val diagnosticsDirectory = File(cacheDir, "diagnostics")
        val reportFile = runCatching {
            check(diagnosticsDirectory.exists() || diagnosticsDirectory.mkdirs())
            File(diagnosticsDirectory, "Continoid-Diagnostics.json").apply {
                writeText(report, Charsets.UTF_8)
            }
        }.getOrElse {
            android.widget.Toast.makeText(this, R.string.diagnostics_export_failed, android.widget.Toast.LENGTH_LONG).show()
            return
        }
        val reportUri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            reportFile,
        )
        startActivity(Intent.createChooser(
            Intent(Intent.ACTION_SEND).apply {
                type = "application/json"
                putExtra(Intent.EXTRA_SUBJECT, getString(R.string.diagnostics_export_subject))
                putExtra(Intent.EXTRA_STREAM, reportUri)
                clipData = ClipData.newUri(contentResolver, getString(R.string.diagnostics_export_subject), reportUri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            },
            getString(R.string.diagnostics_export_title),
        ))
    }
}

@Composable
private fun UnsupportedProfile() = ScreenBackdrop {
    Column(Modifier.fillMaxSize().statusBarsPadding().padding(28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(R.string.brand_name), style = MaterialTheme.typography.headlineLarge)
        Text(stringResource(R.string.profile_duplicate_title), style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
        Text(stringResource(R.string.profile_duplicate_body), color = ContinoidTheme.colors.onSurfaceVariant)
    }
}

/** Status texts from the coordinator that report progress or success: the stream already shows those. */
private val QuietStatuses = listOf(
    R.string.status_delivered, R.string.status_sending, R.string.ping_status_delivered, R.string.quick_media_done, R.string.quick_link_delivered,
)

internal val PermissionOrder = listOf(
    listOf(ContinoidFeature.CLIPBOARD),
    listOf(ContinoidFeature.FILES),
    listOf(ContinoidFeature.NOTIFICATIONS),
    listOf(ContinoidFeature.SMS),
    listOf(ContinoidFeature.CALLS),
    listOf(ContinoidFeature.CALL_QUIET),
    listOf(ContinoidFeature.DIALER),
    listOf(ContinoidFeature.CAMERA),
    listOf(ContinoidFeature.SCREEN),
    listOf(ContinoidFeature.FIND_DEVICE),
    listOf(ContinoidFeature.PING),
    listOf(ContinoidFeature.LINKS),
    listOf(ContinoidFeature.BATTERY),
    listOf(ContinoidFeature.PHONE_QUIET),
)

@Composable
private fun ContinoidApp(
    discovery: NsdDiscoveryService,
    pairing: PairingCoordinator,
    settings: ContinoidSettings,
    updater: AppUpdater,
    updateAll: dev.continoid.android.updates.UpdateAllCoordinator,
    activityLog: ActivityLog,
    uiPreferences: UiPreferences,
    remoteInput: RemoteInputController,
    remotePreferences: RemoteInputPreferences,
    remoteTarget: String?,
    onRemoteTargetHandled: () -> Unit,
    settingsTarget: String?,
    onSettingsTargetHandled: () -> Unit,
    folderQuestion: String?,
    onFolderQuestionHandled: () -> Unit,
    onDeviceNameChanged: (String) -> Unit,
    appNotificationsEnabled: Boolean,
    notificationAccessEnabled: Boolean,
    readLogsGranted: Boolean,
    batteryExempt: Boolean,
    dndAccess: Boolean,
    onOpenDndAccess: () -> Unit,
    onRequestBatteryExemption: () -> Unit,
    onOpenBatterySettings: () -> Unit,
    onTurnOff: () -> Unit,
    onRequestAppNotifications: () -> Unit,
    onOpenAppNotificationSettings: () -> Unit,
    onOpenConnectionNotificationSettings: () -> Unit,
    onOpenNotificationAccessSettings: () -> Unit,
    onRequestDirectCalls: () -> Unit,
    onExportDiagnostics: () -> Unit,
    onAddTile: () -> Unit,
    screenshotAccess: ScreenshotAccessController,
    codes: CodesHooks,
    setup: SetupHooks,
    agentHooks: AgentHooks,
    showOnboarding: Boolean,
    onOnboardingComplete: () -> Unit,
) {
    val peers by discovery.peers.collectAsStateWithLifecycle()
    val pairingState by pairing.state.collectAsStateWithLifecycle()
    val pairingFlow by pairing.pairingFlow.collectAsStateWithLifecycle()
    val usbPeer by pairing.usbPeer.collectAsStateWithLifecycle()
    val pairingRequest by pairing.pairingRequest.collectAsStateWithLifecycle()
    val armedSeconds by pairing.armedRemainingSeconds.collectAsStateWithLifecycle()
    val connections by pairing.connections.collectAsStateWithLifecycle()
    val fileTransfers by pairing.fileTransfers.collectAsStateWithLifecycle()
    val phoneRinging by pairing.phoneRinging.collectAsStateWithLifecycle()
    val trustedDevices by pairing.trustedDevices.collectAsStateWithLifecycle()
    val receivedLink by pairing.quickActions.receivedLink.collectAsStateWithLifecycle()
    val media by pairing.quickActions.media.collectAsStateWithLifecycle()
    val macCatalogs by pairing.macActions.catalogs.collectAsStateWithLifecycle()
    val macLive by pairing.macActions.live.collectAsStateWithLifecycle()
    // Share screen with Macs: the hub lives in the application (absent in previews and tests).
    val screenHub = (LocalContext.current.applicationContext as? ContinoidApplication)?.takeIf { it.isPrimaryUser }?.screenShare
    val screenState by (screenHub?.state ?: remember { kotlinx.coroutines.flow.MutableStateFlow(dev.continoid.android.screen.ScreenShareState()) })
        .collectAsStateWithLifecycle()
    val macRunning by pairing.macActions.running.collectAsStateWithLifecycle()
    val healthTick by pairing.health.changes.collectAsStateWithLifecycle()
    val settingsState by settings.state.collectAsStateWithLifecycle()
    val phoneQuietStatus by pairing.phoneQuiet.status.collectAsStateWithLifecycle()
    val presenceRevision by pairing.presenceRevision.collectAsStateWithLifecycle()
    val updateState by updater.state.collectAsStateWithLifecycle()
    val updateRun by updateAll.state.collectAsStateWithLifecycle()
    val updateOverview by updateAll.overview.collectAsStateWithLifecycle()
    val autoUpdate by updateAll.auto.collectAsStateWithLifecycle()
    var updateAllSheet by rememberSaveable { mutableStateOf(false) }
    val activity by activityLog.items.collectAsStateWithLifecycle()
    val reduceMotion by uiPreferences.reduceMotion.collectAsStateWithLifecycle()
    val showPreviews by uiPreferences.showPreviews.collectAsStateWithLifecycle()
    val tileAdded by uiPreferences.tileAdded.collectAsStateWithLifecycle()
    val remotePrefs by remotePreferences.state.collectAsStateWithLifecycle()
    val reconnectStates by pairing.reconnectStates.collectAsStateWithLifecycle()
    val rediscover by pairing.rediscover.collectAsStateWithLifecycle()
    val batteryPromptShown by uiPreferences.batteryPromptShown.collectAsStateWithLifecycle()
    val codeAccessStatus by codes.access.status.collectAsStateWithLifecycle()
    val companionLink by codes.linker.state.collectAsStateWithLifecycle()
    val codeTestState by dev.continoid.android.codes.CodeTestSession.state.collectAsStateWithLifecycle()
    val syncUi by pairing.settingsSync.ui.collectAsStateWithLifecycle()
    var permissionPrompt by remember { mutableStateOf<PermissionPrompt?>(null) }
    var pairDialog by rememberSaveable { mutableStateOf(false) }
    // Remote pairing by invite: null hidden, "" the paste field, else the link that opened Continoid.
    var inviteDialog by rememberSaveable { mutableStateOf<String?>(null) }
    var presetsFor by rememberSaveable { mutableStateOf<String?>(null) }
    var askOpen by remember { mutableStateOf<Pair<String, String>?>(null) }
    val agentChanges by pairing.agents.changes.collectAsStateWithLifecycle()
    val agentPaired by pairing.agentPaired.collectAsStateWithLifecycle()
    var forgetting by remember { mutableStateOf<DeviceRing?>(null) }
    var pickedTarget by rememberSaveable { mutableStateOf<String?>(null) }
    val snackbar = remember { SnackbarHostState() }
    val stack = rememberBackStack(if (showOnboarding) listOf(Route.Home, Route.Setup) else listOf(Route.Home))
    val uriHandler = LocalUriHandler.current
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val installedNotificationApps by produceState(emptyMap<String, String>(), context, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            value = withContext(Dispatchers.IO) { installedNotificationApplications(context) }
        }
    }
    val notificationApplications = remember(installedNotificationApps, settingsState.notificationApplications) {
        settingsState.notificationApplications + installedNotificationApps
    }
    val (tailscaleState, tailscaleActions) = dev.continoid.android.ui.rememberTailscaleSetup()
    // Setup on screen: Update all devices automatically waits (busy "setup") while Continoid is in front with it.
    val setupOpen = Route.Setup in stack.entries
    androidx.lifecycle.compose.LifecycleStartEffect(setupOpen) {
        val app = context.applicationContext as ContinoidApplication
        app.setupShowing.value = setupOpen
        onStopOrDispose { app.setupShowing.value = false }
    }

    // Time moves on: "Now" becomes a time, Today becomes Yesterday.
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        activityLog.prune()
        while (true) {
            delay(30_000)
            now = System.currentTimeMillis()
        }
    }
    LaunchedEffect(activity) { now = System.currentTimeMillis() }

    // Problems reported by the coordinator (clipboard empty, not connected, ...) show once as a snackbar.
    LaunchedEffect(pairing) {
        merge(pairing.clipboardStatus.drop(1), pairing.pingStatus.drop(1), pairing.quickActions.status.drop(1), screenshotAccess.messages)
            .filterNotNull()
            .collect { status ->
                if (QuietStatuses.none { context.getString(it) == status }) {
                    snackbar.currentSnackbarData?.dismiss()
                    snackbar.showSnackbar(status)
                }
            }
    }

    // Mac actions: refusals, timeouts and finished apps or Shortcuts show once as a snackbar.
    LaunchedEffect(pairing) {
        pairing.macActions.status.drop(1).filterNotNull().collect { status ->
            val catalog = pairing.macActions.catalogs.value[status.deviceId]
            val name = pairing.trustedDevices.value.firstOrNull { it.id == status.deviceId }?.name ?: "Mac"
            macActionMessage(context, status, catalog?.entry(status.actionId)?.title, name)?.let { message ->
                snackbar.currentSnackbarData?.dismiss()
                snackbar.showSnackbar(message)
            }
        }
    }

    val connected = pairingState as? PairingState.Connected
    val rings = remember(trustedDevices, peers, connections, pairingFlow, reconnectStates) {
        deviceRings(trustedDevices, peers, connections, pairingFlow, reconnectStates)
    }
    // "Look for devices again": "Looking for devices…", then who answered and who did not.
    LaunchedEffect(rediscover) {
        when (val result = rediscover) {
            RediscoverState.Running -> {
                snackbar.currentSnackbarData?.dismiss()
                snackbar.showSnackbar(context.getString(R.string.rediscover_looking))
            }
            is RediscoverState.Done -> {
                snackbar.currentSnackbarData?.dismiss()
                pairing.clearRediscover()
                snackbar.showSnackbar(rediscoverMessage(context, result))
            }
            null -> Unit
        }
    }
    fun reconnectCard(ring: DeviceRing?): LiveCard.Reconnecting? {
        if (ring?.canRetry != true) return null
        val retry = ring.reconnect ?: return null
        if (retry.disconnectedByUser) return null
        val seen = retry.lastSeenMillis?.let {
            lastSeenText(it, now, java.time.ZoneId.systemDefault(), java.util.Locale.getDefault(), android.text.format.DateFormat.is24HourFormat(context))
        }
        return LiveCard.Reconnecting(ring.deviceId!!, ring.name, seen, retry.struggling)
    }
    val homeSuggestion = remember(connections, trustedDevices, settingsState, presenceRevision) {
        pairing.suggestedDevice(ContinoidFeature.CLIPBOARD)
    }
    val target = sendTarget(rings, pickedTarget ?: homeSuggestion.deviceId)
    // The send bar's pick is the coordinator's target for actions without an explicit device.
    LaunchedEffect(target?.deviceId) { pairing.selectDevice(target?.deviceId) }
    fun connectionOf(deviceId: String?): DeviceConnection? = connections.firstOrNull { it.deviceId == deviceId }
    fun availableWith(deviceId: String?): Set<ContinoidFeature> {
        val connection = connectionOf(deviceId) ?: return emptySet()
        // This phone starts nothing towards an agent.
        if (trustedDevices.any { it.id == connection.deviceId && it.isAgent }) return emptySet()
        return ContinoidFeature.entries.filter { it.canSend(settings.isEnabled(it, connection.deviceId), connection.state.remoteFeatures[it] != false) }.toSet()
    }

    val nameFor: (ActivityItem) -> String = { item ->
        rings.firstOrNull { it.deviceId != null && it.deviceId == item.deviceId }?.name
            ?: item.deviceName.ifBlank { context.getString(R.string.stream_file_unnamed) }
    }
    val linksAvailable = ContinoidFeature.LINKS in availableWith(connected?.deviceId)
    val updateAllState = dev.continoid.android.ui.UpdateAllUiState(
        plan = updateOverview.plan,
        run = updateRun.run,
        now = updateRun.now,
        devices = updateOverview.devices,
        remoteStart = settingsState.updatesRemoteStart,
        auto = autoUpdate,
    )
    val updateAllActions = dev.continoid.android.ui.UpdateAllActions(
        open = { updateAllSheet = true },
        start = updateAll::runUpdateAll,
        retry = updateAll::retry,
        later = updateAll::later,
        dismiss = updateAll::dismiss,
        close = { updateAllSheet = false },
        setRemoteStart = settings::setUpdatesRemoteStart,
        setAuto = settings::setUpdatesAutoAll,
    )
    val homeLive = buildList {
        // A Mac asked to pair while this phone was not taking pairings, or Allow pairing is counting down.
        pairingRequest?.let { add(LiveCard.PairingRequest(it)) } ?: armedSeconds.takeIf { it > 0 }?.let { add(LiveCard.PairingReady(it)) }
        if (updateAllState.offered) add(LiveCard.UpdateAll(updateAllState))
        reconnectCard(target)?.let(::add)
        if (phoneRinging && connected != null) add(LiveCard.Ringing(connected.peerName))
        receivedLink?.takeIf { linksAvailable && connected != null }?.let { add(LiveCard.Link(it, connected!!.peerName)) }
        val cancelAll = showsCancelAll(fileTransfers.values)
        liveTransfers(fileTransfers).forEachIndexed { index, transfer -> add(LiveCard.Transfer(transfer, cancelAll = cancelAll && index == 0)) }
    }
    val folderUi = rememberFolderUi(pairing, settings, snackbar, { stack.push(Route.Places) }, folderQuestion, onFolderQuestionHandled)
    val liveActions = LiveActions(
        cancelTransfer = pairing::cancelFileTransfer,
        cancelAllTransfers = { pairing.cancelFileTransfer() },
        retryTransfer = pairing::retryFileTransfer,
        dismissTransfers = pairing::clearTransferHistory,
        openLink = pairing.quickActions::openLink,
        dismissLink = pairing.quickActions::dismissLink,
        stopRinging = pairing::stopFinding,
        media = { action, value -> pairing.quickActions.request(ContinoidFeature.MEDIA, action, value) },
        retryDevice = pairing::retryNow,
        answerFolder = folderUi.showQuestion,
        allowPairing = pairing::armPairing,
        dismissPairingRequest = pairing::dismissPairingRequest,
        stopPairing = pairing::disarmPairing,
        updateAll = updateAllActions,
    )
    // Files 2.0: the in-app attach sheet is the main way to send; the system pickers are its Browse… fallback.
    val attach = rememberAttachUi(pairing, snackbar, settingsState)
    val readClipboard = {
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
    }

    // A continoid://pair link: "Pair with <name>?".
    LaunchedEffect(agentHooks.inviteLink) {
        val link = agentHooks.inviteLink ?: return@LaunchedEffect
        inviteDialog = link
        agentHooks.onInviteHandled()
    }
    // Paired by invite: straight to the agent's permissions, with the presets.
    LaunchedEffect(agentPaired) {
        val deviceId = agentPaired ?: return@LaunchedEffect
        presetsFor = deviceId
        stack.push(Route.Device(deviceId))
        pairing.agentPairedHandled()
    }
    // An agent notification: its page, and the question in a dialog when it is still open.
    LaunchedEffect(agentHooks.open, rings) {
        val open = agentHooks.open ?: return@LaunchedEffect
        val deviceId = open.first
        val askId = open.second
        if (rings.none { it.deviceId == deviceId }) return@LaunchedEffect
        stack.push(Route.Device(deviceId))
        askId?.let { askOpen = deviceId to it }
        agentHooks.onOpenHandled()
    }

    // A device page whose device was forgotten closes.
    LaunchedEffect(rings) {
        stack.removeWhere { route ->
            (route is Route.Device && rings.none { it.deviceId == route.deviceId }) ||
                (route is Route.Remote && rings.none { it.deviceId == route.deviceId })
        }
    }

    val searchHost = remember { dev.continoid.android.ui.search.SettingsSearchHost() }

    /**
     * Opens a Settings section where it lives now: its group's page, scrolled to its card (setup's links, permission
     * prompts, notifications). [push] keeps the page below; otherwise the Settings home sits below it.
     */
    fun showSection(section: SettingsSection, push: Boolean = true) {
        val route = settingsRoute(section)
        section.anchorRes?.let { anchor ->
            if (section == SettingsSection.CODES) {
                searchHost.open(
                    route.key, context.getString(anchor), scope = section.card.key,
                    fallback = context.getString(R.string.settings_forwarding_title),
                    fallbackScope = SettingsSection.NOTIFICATIONS.card.key,
                )
            } else searchHost.open(route.key, context.getString(anchor), scope = section.card.key)
        }
        if (push) stack.push(route) else stack.openSettings(route)
    }

    /** Opens the card that holds a device's choice, at that device's chip (from the device page). */
    fun showDeviceChoice(choice: dev.continoid.android.ui.DeviceChoice, deviceId: String) {
        val route = settingsRoute(choice.card.group)
        val showsChoice = choice.showsFor(trustedDevices.count { !it.isAgent })
        val anchor = if (showsChoice) choice.titleRes else choice.sharedAnchorRes
        searchHost.open(route.key, context.getString(anchor), scope = if (showsChoice) deviceId else choice.card.key, expand = choice.card.key)
        stack.push(route)
    }

    // The Mac's "Link this phone to the Mac" notification: Notifications and calls, at Codes from messages, and the
    // link starts. Back goes to the Settings home.
    LaunchedEffect(codes.linkRequest) {
        if (codes.linkRequest == null) return@LaunchedEffect
        val route = settingsRoute(SettingsSection.NOTIFICATIONS)
        searchHost.open(route.key, context.getString(R.string.codes_title), scope = dev.continoid.android.ui.SettingsCard.CODES.key)
        stack.openSettings(route)
        codes.linker.start()
        codes.onLinkRequestHandled()
    }

    // The Code reader test reached its report: ask Android to drop SMS access at the next restart.
    LaunchedEffect(codeTestState is dev.continoid.android.codes.CodeTestState.Report) {
        // Text messages keeps SMS access while it is on.
        if (codeTestState is dev.continoid.android.codes.CodeTestState.Report && android.os.Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED && !settings.smsOn()
        ) {
            context.revokeSelfPermissionOnKill(Manifest.permission.READ_SMS)
        }
    }

    // The launcher's Remote control quick action opens that Mac's remote.
    LaunchedEffect(remoteTarget) {
        val deviceId = remoteTarget ?: return@LaunchedEffect
        if (rings.any { it.deviceId == deviceId }) stack.push(Route.Remote(deviceId))
        onRemoteTargetHandled()
    }

    // Settings sync, first connect with a Mac: asked once, in the app.
    syncUi.questions.firstOrNull()?.let { question ->
        dev.continoid.android.ui.FirstConnectQuestion(
            question.deviceName,
            onUse = { pairing.settingsSync.answer(question.deviceId, use = true) },
            onKeep = { pairing.settingsSync.answer(question.deviceId, use = false) },
        )
    }

    // A notification opens its Settings page, e.g. the update notification opens Updates.
    LaunchedEffect(settingsTarget) {
        val target = settingsTarget ?: return@LaunchedEffect
        val section = SettingsDeepLink.section(target)
        if (target == SettingsDeepLink.PERMISSIONS) stack.openSettings(Route.Permissions)
        else if (section != null) showSection(section, push = false)
        onSettingsTargetHandled()
    }

    var quietPhoneAccess by remember { mutableStateOf(context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED) }
    val quietPhonePermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        quietPhoneAccess = granted
        dev.continoid.android.media.CallQuietSources.permissionsChanged()
    }
    val quietLifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(quietLifecycle) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) {
                quietPhoneAccess = context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED
                dev.continoid.android.media.CallQuietSources.permissionsChanged()
            }
        }
        quietLifecycle.lifecycle.addObserver(observer)
        onDispose { quietLifecycle.lifecycle.removeObserver(observer) }
    }

    val onSetGlobalFeature: (ContinoidFeature, Boolean) -> Unit = { feature, enabled ->
        settings.setGlobal(feature, enabled)
        if (feature == ContinoidFeature.CALL_QUIET && enabled && !quietPhoneAccess) quietPhonePermission.launch(Manifest.permission.READ_PHONE_STATE)
        if (feature == ContinoidFeature.CALLS && !enabled) {
            settings.setDirectCallsEnabled(false)
            ContinoidNotificationListenerService.callPermissionsChanged()
        }
    }
    val onSetDirectCalls: (Boolean) -> Unit = { enabled ->
        if (enabled) {
            permissionPrompt = PermissionPrompt.DirectCalls
        } else {
            settings.setDirectCallsEnabled(false)
            ContinoidNotificationListenerService.callPermissionsChanged()
        }
    }

    val animatorScale = rememberAnimatorScale()
    val motion = remember(animatorScale, reduceMotion) { resolveMotion(animatorScale, reduceMotion) }
    CompositionLocalProvider(LocalMotion provides motion, LocalShowPreviews provides showPreviews, dev.continoid.android.ui.search.LocalSettingsSearch provides searchHost) {
        MotionNavHost(stack) { route ->
            when (route) {
                Route.Home, Route.Activity -> HomeScreen(
                    activityPage = route == Route.Activity,
                    state = HomeState(
                        rings = rings,
                        target = target,
                        targetDetail = target?.deviceId?.let(pairing::deviceActivityLabel),
                        activity = activity,
                        live = homeLive,
                        canSendClipboard = target != null && ContinoidFeature.CLIPBOARD in availableWith(target.deviceId),
                        canAttach = dev.continoid.android.ui.canOpenAttachments(
                            target, ContinoidFeature.FILES in availableWith(target?.deviceId), pairing::canQueueOfflineFiles,
                        ),
                        now = now,
                        rediscovering = rediscover == RediscoverState.Running,
                    ),
                    actions = HomeActions(
                        selectTab = stack::selectTab,
                        openDevice = { ring -> ring.deviceId?.let { stack.push(Route.Device(it)) } },
                        pairRing = { ring -> ring.peer?.host?.let { pairing.pair(it, ring.peer.port ?: 42_458, ring.peer.deviceNameHint, ring.peer.deviceIdHint, ring.peer.addresses) } ?: run { pairDialog = true } },
                        addDevice = { pairDialog = true },
                        pickTarget = { pickedTarget = it; pairing.selectDevice(it) },
                        sendClipboard = {
                            val deviceId = target?.deviceId
                            pairing.sendClipboard(deviceId)
                        },
                        attach = { attach.open(target?.deviceId) },
                        lookForDevices = pairing::lookForDevices,
                        turnOff = onTurnOff,
                        live = liveActions,
                    ),
                    snackbar = snackbar,
                    deviceName = nameFor,
                )
                is Route.Device -> {
                    val ring = rings.firstOrNull { it.deviceId == route.deviceId }
                    if (ring?.isAgent == true) {
                        AgentRoute(ring, pairing, connectionOf(ring.deviceId) != null, presetsFor == ring.deviceId, now, agentChanges,
                            back = { if (presetsFor == ring.deviceId) presetsFor = null; stack.pop() },
                            forget = { forgetting = ring })
                        return@MotionNavHost
                    }
                    // A device page aims links and media at its own device.
                    LaunchedEffect(route.deviceId) {
                        pickedTarget = route.deviceId
                        pairing.selectDevice(route.deviceId)
                    }
                    if (ring != null) {
                        val connection = connectionOf(ring.deviceId)
                        val isConnected = connection != null
                        val available = availableWith(ring.deviceId)
                        val artwork = remember(media.artwork) { decodeArtwork(media.artwork) }
                        val deviceLive = if (!isConnected) listOfNotNull<LiveCard>(reconnectCard(ring)) else buildList {
                            if (ContinoidFeature.MEDIA in available) add(LiveCard.Media(media, artwork))
                            addAll(homeLive)
                        }
                        val (enabledApps, _) = notificationAppCounts(notificationApplications, settingsState.disabledNotificationPackages)
                        DeviceScreen(
                            state = DeviceState(
                                ring = ring,
                                battery = connection?.state?.battery,
                                connected = isConnected,
                                available = available,
                                canAttach = dev.continoid.android.ui.canOpenAttachments(
                                    ring, ContinoidFeature.FILES in available, pairing::canQueueOfflineFiles,
                                ),
                                ringing = isConnected && (connection?.state?.ringing == true || phoneRinging),
                                permissions = PermissionOrder.filter { features -> features.all(BuildGates::featureBuilt) }.map { features ->
                                    val deviceId = ring.deviceId!!
                                    PermissionRow(
                                        features = features,
                                        checked = features.any { settings.isEnabled(it, deviceId) },
                                        globallyOff = features.all { settingsState.globalFeatures[it] == false },
                                        remotelyOff = isConnected && features.all { !it.incomingAlert && connection?.state?.remoteFeatures?.get(it) == false },
                                    )
                                },
                                notificationAccess = notificationAccessEnabled,
                                notificationAppsEnabled = enabledApps,
                                autoClipboard = settings.isAutoClipboardEnabled(ring.deviceId),
                                autoClipboardGlobalOn = settingsState.autoClipboardGlobal,
                                activity = activity,
                                live = deviceLive,
                                now = now,
                                macActions = ring.deviceId?.takeIf { it in macLive && ContinoidFeature.MAC_ACTIONS in available }?.let { macCatalogs[it] },
                                runningActions = macRunning.filter { it.first == ring.deviceId }.map { it.second }.toSet(),
                                health = remember(healthTick, now, ring.deviceId, isConnected) { ring.deviceId?.let(pairing::healthOf) },
                                screen = screenState.takeIf { it.deviceId == ring.deviceId },
                                extendedDisplayAvailable = isConnected && connection?.state?.remoteExtendedDisplay == true,
                                sync = ring.deviceId?.let { id ->
                                    dev.continoid.android.ui.DeviceSyncState(
                                        on = syncUi.switches.devices[id] != false,
                                        globalOn = syncUi.switches.enabled,
                                        offRemote = isConnected && id in syncUi.offOn,
                                    )
                                },
                            ),
                            actions = DeviceActions(
                                back = { stack.pop() },
                                forget = { forgetting = ring },
                                disconnect = { ring.deviceId?.let(pairing::disconnectByUser) },
                                connect = { ring.deviceId?.let(pairing::retryNow) },
                                sendFile = { attach.open(ring.deviceId) },
                                sendLink = {
                                    pairing.selectDevice(ring.deviceId)
                                    pairing.quickActions.sendLink(readClipboard())
                                },
                                ping = { pairing.sendPing(ring.deviceId) },
                                find = { pairing.findMac(ring.deviceId) },
                                stopFind = { ring.deviceId?.let(pairing::stopFinding) ?: pairing.stopFinding() },
                                setPermission = { features, enabled ->
                                    val deviceId = ring.deviceId!!
                                    features.forEach { settings.setForDevice(deviceId, it, enabled) }
                                },
                                setAutoClipboard = { enabled -> ring.deviceId?.let { settings.setAutoClipboardForDevice(it, enabled) } },
                                notificationAccess = {
                                    if (notificationAccessEnabled) onOpenNotificationAccessSettings()
                                    else permissionPrompt = PermissionPrompt.NotificationForwarding
                                },
                                sendClipboard = {
                                    pairing.sendClipboard(ring.deviceId)
                                },
                                sendText = { pairing.sendText(it, deviceId = ring.deviceId) },
                                remoteControl = { ring.deviceId?.let { stack.push(Route.Remote(it)) } },
                                seeScreen = { ring.deviceId?.let { id -> dev.continoid.android.display.MacScreenActivity.open(context, id, ring.name) } },
                                extendScreen = { ring.deviceId?.let { id -> dev.continoid.android.display.MacScreenActivity.open(context, id, ring.name, extended = true) } },
                                shareScreen = { ring.deviceId?.let { id -> screenHub?.ask(context, id, ring.name, null) } },
                                stopScreen = { screenHub?.stop(dev.continoid.android.screen.ScreenStopReason.USER) },
                                runMacAction = { id, value -> ring.deviceId?.let { pairing.macActions.run(it, id, value) } },
                                setSync = { on -> ring.deviceId?.let { pairing.settingsSync.setDeviceEnabled(it, on) } },
                                openChoice = { choice -> ring.deviceId?.let { showDeviceChoice(choice, it) } },
                                live = liveActions,
                            ),
                            snackbar = snackbar,
                            deviceName = nameFor,
                            // A search result for this device opens its Permissions.
                            initialTab = if (searchHost.pending?.routeKey == route.key) DeviceTab.PERMISSIONS else DeviceTab.ACTIVITY,
                        )
                    }
                }
                is Route.Remote -> RemoteRoute(
                    deviceId = route.deviceId,
                    deviceName = rings.firstOrNull { it.deviceId == route.deviceId }?.name ?: stringResource(R.string.remote_default_name),
                    controller = remoteInput,
                    preferences = remotePrefs,
                    onBack = { stack.pop() },
                )
                Route.Settings, is Route.SettingsGroupPage, Route.Setup, Route.Permissions, Route.Reset, Route.SettingsSearch -> {
                    val (enabledApps, totalApps) = notificationAppCounts(notificationApplications, settingsState.disabledNotificationPackages)
                    val continoidApp = context.applicationContext as ContinoidApplication
                    val bgSourceStatus by continoidApp.backgroundClipboardSource.status.collectAsStateWithLifecycle()
                    val callMediaResult by pairing.callMediaResult.collectAsStateWithLifecycle()
                    val callQuietPeerResults by pairing.callQuietPeerResults.collectAsStateWithLifecycle()
                    val backgroundStatus = when {
                        !settingsState.backgroundClipboardEnabled -> BackgroundClipboardStatus.OFF
                        !readLogsGranted -> BackgroundClipboardStatus.WAITING_FOR_SETUP
                        bgSourceStatus == BackgroundClipboardStatus.DENIED -> BackgroundClipboardStatus.DENIED
                        else -> BackgroundClipboardStatus.READY
                    }
                    val pkg = BuildConfig.APPLICATION_ID
                    val backgroundCommand = "adb shell pm grant $pkg android.permission.READ_LOGS && " +
                        "adb shell appops set $pkg SYSTEM_ALERT_WINDOW allow && " +
                        "adb shell am force-stop $pkg"
                    val connectionStatus = when {
                        connections.size > 1 -> stringResource(R.string.settings_status_connected_many, connections.size)
                        connections.size == 1 -> stringResource(R.string.settings_status_connected, connections.single().peerName)
                        else -> when (val s = pairingFlow) {
                            is PairingState.Connecting -> stringResource(R.string.settings_status_connecting, s.peerName)
                            is PairingState.WaitingForAllow -> stringResource(R.string.settings_status_connecting, s.peerName)
                            is PairingState.Verification -> stringResource(R.string.settings_status_connecting, s.peerName)
                            else -> stringResource(R.string.settings_status_not_connected)
                        }
                    }
                    val codeTargets = connections.filter { it.state.remoteSmsCodes }.map { dev.continoid.android.codes.CodeLinkMac(it.deviceId, it.peerName) }
                    val messagesPermissions = dev.continoid.android.ui.rememberMessagesPermissions(
                        replyAsSms = settingsState.smsReplyAsSms,
                        dualSim = remember { dev.continoid.android.sms.isDualSim(context) },
                        onChanged = pairing::smsPermissionsChanged,
                    )
                    val dialerPermissions = dev.continoid.android.ui.rememberDialerPermissions(onChanged = pairing::dialerPermissionsChanged)
                    val developerMenu = remember { DeveloperMenu(context) }
                    val developerOn by developerMenu.enabled.collectAsStateWithLifecycle()
                    val transferPaths = remember(connections, developerOn) { if (developerOn) pairing.transferPaths() else emptyList() }
                    val phoneControlUi = dev.continoid.android.ui.rememberPhoneControlSettings(
                        trustedDevices.filterNot { it.isAgent }.map { it.id to it.name },
                        sharingWith = { id -> settings.isEnabled(ContinoidFeature.SCREEN, id) },
                    )
                    val settingsUi =
                        SettingsState(
                            deviceName = settingsState.deviceName,
                            connectionStatus = connectionStatus,
                            connected = connected != null,
                            pairedCount = trustedDevices.size,
                            globalFeatures = settingsState.globalFeatures,
                            directCallsEnabled = settingsState.directCallsEnabled,
                            callQuiet = dev.continoid.android.ui.CallQuietSettingsState(settingsState.callMediaPolicy, callMediaResult,
                                quietPhoneAccess, notificationAccessEnabled, callQuietPeerResults),
                            autoClipboardEnabled = settingsState.autoClipboardGlobal,
                            backgroundClipboardEnabled = settingsState.backgroundClipboardEnabled,
                            backgroundClipboardStatus = backgroundStatus,
                            backgroundClipboardCommand = backgroundCommand,
                            clipboardNotificationEnabled = settingsState.clipboardNotificationEnabled,
                            clipboardFilesEnabled = settingsState.clipboardFilesEnabled,
                            clipboardEagerLimit = settingsState.clipboardEagerLimit,
                            screenshotSendEnabled = settingsState.screenshotSendEnabled,
                            screenshotAutoSyncEnabled = settingsState.screenshotAutoSyncEnabled,
                            shareAlwaysAsk = settingsState.shareAlwaysAsk,
                            tileAddSupported = Build.VERSION.SDK_INT >= 33,
                            tileAdded = tileAdded,
                            notificationAppsEnabled = enabledApps,
                            notificationAppsTotal = totalApps,
                            appNotificationsEnabled = appNotificationsEnabled,
                            notificationAccessEnabled = notificationAccessEnabled,
                            smartRouting = dev.continoid.android.ui.SmartRoutingSettingsState(
                                enabled = settingsState.smartNotificationRouting,
                                preferredId = settingsState.preferredNotificationDeviceId,
                                devices = trustedDevices.filterNot { it.isAgent }.map { dev.continoid.android.ui.PreferredRoutingDevice(it.id, it.name) },
                                destinationId = pairing.suggestedDevice(ContinoidFeature.NOTIFICATIONS).deviceId,
                                reason = pairing.suggestedDevice(ContinoidFeature.NOTIFICATIONS).reason,
                            ),
                            reduceMotion = reduceMotion,
                            showPreviews = showPreviews,
                            activityCount = activity.size,
                            update = updateState,
                            installedVersion = updater.installedVersionName,
                            installedBuild = updater.installedVersionCode,
                            now = now,
                            remotePointerSpeed = remotePrefs.pointerSpeed,
                            remoteVolumeKeys = remotePrefs.volumeKeysChangeSlides,
                            batteryExempt = batteryExempt,
                            keepWifiAwakeSupported = WifiKeeper.SUPPORTED,
                            keepWifiAwake = settingsState.keepWifiAwake,
                            folders = folderUi.settingsState,
                            logging = settingsState.logging,
                            codes = CodesSettingsState(
                                access = codeAccessStatus,
                                link = companionLink,
                                linkApplies = Build.VERSION.SDK_INT >= dev.continoid.android.codes.SENSITIVE_REDACTION_SDK,
                                linked = remember(codeAccessStatus, companionLink) { codes.access.isLinked() },
                                adbCommand = dev.continoid.android.codes.codeAccessAdbCommand(BuildConfig.APPLICATION_ID),
                                linkTargets = codeTargets,
                                linkTarget = dev.continoid.android.codes.CodeLinkTargets.current(codeTargets, codes.pickedTarget, pairing.companionLinkTarget()),
                                linkedMac = remember(companionLink) { codes.linkRecord.linked() },
                                emailCodes = settingsState.emailCodes,
                            ),
                            setup = dev.continoid.android.ui.SetupSettingsState(oem = setup.oem),
                            focus = FocusSettingsState(settingsState.focusShare, settingsState.focusFollow, dndAccess, phoneQuietStatus),
                            sync = syncUi,
                            updateAll = updateAllState,
                            messages = messagesPermissions.state,
                            dialer = dev.continoid.android.ui.DialerSettingsState(
                                placeAllowed = dialerPermissions.placeAllowed,
                                contactsAllowed = dialerPermissions.contactsAllowed,
                                callLogAllowed = dialerPermissions.callLogAllowed,
                                contactsBuilt = BuildGates.contacts,
                                callLogBuilt = BuildGates.callLog,
                                askFirst = settingsState.dialerAskFirst,
                                notificationsAllowed = appNotificationsEnabled,
                                macs = trustedDevices.filterNot { it.isAgent }.map {
                                    dev.continoid.android.ui.DialerMac(it.id, it.name, settingsState.deviceFeatures[it.id]?.get(ContinoidFeature.DIALER) == true)
                                },
                            ),
                            tailscale = tailscaleState,
                            developerMenu = developerOn,
                            transferPaths = transferPaths,
                            phoneControl = phoneControlUi.state,
                            rings = rings,
                            rediscovering = rediscover == RediscoverState.Running,
                            devices = trustedDevices.filterNot { it.isAgent }.map { device ->
                                val connection = connectionOf(device.id)
                                dev.continoid.android.ui.settingsDevice(
                                    settings, device.id, device.name, connection?.state?.remoteFeatures,
                                    sync = syncUi.switches.devices[device.id] != false,
                                    syncOffRemote = connection != null && device.id in syncUi.offOn,
                                )
                            },
                        )
                    val settingsUiActions =
                        SettingsActions(
                            back = { stack.pop() },
                            selectTab = stack::selectTab,
                            openSearch = { stack.push(Route.SettingsSearch) },
                            openGroup = { stack.push(settingsRoute(it)) },
                            openSection = { showSection(it) },
                            openDevice = { ring -> ring.deviceId?.let { stack.push(Route.Device(it)) } },
                            addDevice = { pairDialog = true },
                            lookForDevices = pairing::lookForDevices,
                            // The same writes as the device page's switches did.
                            setDeviceFeature = { deviceId, features, enabled ->
                                dev.continoid.android.ui.setDeviceChoice(settings, deviceId, features, enabled)
                            },
                            setDeviceAutoClipboard = { deviceId, enabled -> settings.setAutoClipboardForDevice(deviceId, enabled) },
                            setDeviceSync = { deviceId, on -> pairing.settingsSync.setDeviceEnabled(deviceId, on) },
                            openPerfTest = { stack.push(Route.PerfTest) },
                            openSpeedTest = { stack.push(Route.SpeedTest) },
                            versionTapped = {
                                when (val tap = developerMenu.tap()) {
                                    DeveloperMenu.Tap.Counting -> Unit
                                    is DeveloperMenu.Tap.Remaining -> android.widget.Toast.makeText(
                                        context, context.resources.getQuantityString(R.plurals.developer_taps_left, tap.left, tap.left), android.widget.Toast.LENGTH_SHORT,
                                    ).show()
                                    DeveloperMenu.Tap.Unlocked -> {
                                        android.widget.Toast.makeText(context, context.getString(R.string.developer_on), android.widget.Toast.LENGTH_SHORT).show()
                                        showSection(dev.continoid.android.ui.SettingsSection.DEVELOPER)
                                    }
                                    DeveloperMenu.Tap.Open -> showSection(dev.continoid.android.ui.SettingsSection.DEVELOPER)
                                }
                            },
                            // The card goes; App stays open.
                            turnOffDeveloper = { developerMenu.turnOff() },
                            openNotificationApps = { stack.push(Route.NotificationApps) },
                            appNotifications = {
                                if (appNotificationsEnabled) onOpenAppNotificationSettings()
                                else permissionPrompt = PermissionPrompt.ContinoidNotifications
                            },
                            notificationAccess = {
                                if (notificationAccessEnabled) onOpenNotificationAccessSettings()
                                else permissionPrompt = PermissionPrompt.NotificationForwarding
                            },
                            rename = onDeviceNameChanged,
                            setGlobal = { feature, on ->
                                onSetGlobalFeature(feature, on)
                                settingsUi.applySingleDeviceChoice(settings, feature, on)
                                // Text messages asks for SMS and contacts only now, when it is turned on.
                                if (feature == ContinoidFeature.SMS && on && BuildGates.sms) messagesPermissions.askAll()
                                // The Calls window asks for Phone, contacts and call history only now, when it is turned on.
                                if (feature == ContinoidFeature.DIALER && on) dialerPermissions.askAll()
                                if (feature == ContinoidFeature.PHONE_QUIET && on && !dndAccess) onOpenDndAccess()
                            },
                            smartRouting = dev.continoid.android.ui.SmartRoutingSettingsActions(
                                setEnabled = settings::setSmartNotificationRouting,
                                setPreferred = settings::setPreferredNotificationDeviceId,
                            ),
                            setDirectCalls = onSetDirectCalls,
                            callQuiet = dev.continoid.android.ui.CallQuietSettingsActions(
                                setMode = settings::setCallMediaMode,
                                setRestoration = settings::setCallMediaRestoration,
                                requestPhoneState = { quietPhonePermission.launch(Manifest.permission.READ_PHONE_STATE) },
                                openNotificationAccess = onOpenNotificationAccessSettings,
                            ),
                            setAutoClipboard = { on ->
                                settings.setAutoClipboardGlobal(on)
                                if (on) settingsUi.devices.singleOrNull()?.let { device ->
                                    if (settings.state.value.autoClipboardDevices[device.id] == false) settings.setAutoClipboardForDevice(device.id, true)
                                }
                            },
                            setBackgroundClipboard = settings::setBackgroundClipboardEnabled,
                            setClipboardNotification = settings::setClipboardNotificationEnabled,
                            setClipboardFiles = settings::setClipboardFilesEnabled,
                            setClipboardEagerLimit = settings::setClipboardEagerLimit,
                            setScreenshotSend = screenshotAccess::setEnabled,
                            setScreenshotAutoSync = screenshotAccess::setAutoSync,
                            setShareAlwaysAsk = settings::setShareAlwaysAsk,
                            copyCommand = {
                                context.getSystemService(ClipboardManager::class.java)
                                    .setPrimaryClip(ClipData.newPlainText("Continoid", backgroundCommand))
                                android.widget.Toast.makeText(context, context.getString(R.string.bg_clipboard_copied), android.widget.Toast.LENGTH_SHORT).show()
                            },
                            addTile = onAddTile,
                            setReduceMotion = uiPreferences::setReduceMotion,
                            setShowPreviews = uiPreferences::setShowPreviews,
                            clearActivity = {
                                activityLog.clear()
                                pairing.clearClipboardCache()
                            },
                            exportDiagnostics = onExportDiagnostics,
                            setLogging = settings::setLogging,
                            clearLogs = pairing::clearDiagnostics,
                            turnOff = onTurnOff,
                            openConnectionNotificationSettings = onOpenConnectionNotificationSettings,
                            checkNow = updater::checkNow,
                            setChannel = updater::setChannel,
                            install = updater::install,
                            laterUpdate = updater::later,
                            skipUpdate = updater::skip,
                            showUpdate = updater::showUpdate,
                            dismissUpdateError = updater::dismissError,
                            openUrl = { runCatching { uriHandler.openUri(it) } },
                            setRemotePointerSpeed = remotePreferences::setPointerSpeed,
                            setRemoteVolumeKeys = remotePreferences::setVolumeKeysChangeSlides,
                            requestBatteryExemption = onRequestBatteryExemption,
                            openBatterySettings = onOpenBatterySettings,
                            setKeepWifiAwake = settings::setKeepWifiAwake,
                            folders = folderUi.settingsActions,
                            setup = dev.continoid.android.ui.SetupSettingsActions(
                                openPermissions = { stack.push(Route.Permissions) },
                                openReset = { stack.push(Route.Reset) },
                                runSetup = {
                                    setup.startRerun()
                                    stack.push(Route.Setup)
                                },
                                openOemStep = { dev.continoid.android.setup.OemBattery.open(context, it) },
                            ),
                            sync = dev.continoid.android.ui.SyncSettingsActions(
                                setEnabled = { on ->
                                    pairing.settingsSync.setEnabled(on)
                                    if (on) settingsUi.devices.singleOrNull()?.takeIf { !it.sync }?.let { device ->
                                        pairing.settingsSync.setDeviceEnabled(device.id, true)
                                    }
                                },
                                setSyncs = pairing.settingsSync::setSyncs,
                                applyToAll = pairing.settingsSync::applyToAll,
                                allow = { stack.openSettings(Route.Permissions) },
                            ),
                            updateAll = updateAllActions,
                            tailscale = tailscaleActions,
                            focus = FocusSettingsActions(
                                setShare = settings::setFocusShare,
                                setFollow = { on ->
                                    settings.setFocusFollow(on)
                                    // Asked only now, when the person turns Follow on.
                                    if (on && !dndAccess) onOpenDndAccess()
                                },
                                openAccess = onOpenDndAccess,
                                turnOffPhoneQuiet = pairing.phoneQuiet::releaseOwned,
                            ),
                            phoneControl = phoneControlUi.actions,
                            dialer = dev.continoid.android.ui.DialerSettingsActions(
                                allowPlace = dialerPermissions.askPlace,
                                allowContacts = dialerPermissions.askContacts,
                                allowCallLog = dialerPermissions.askCallLog,
                                setAskFirst = { on ->
                                    settings.setDialerAskFirst(on)
                                    pairing.dialerPermissionsChanged()
                                    // Each call then waits on a notification: ask for them now, not after a refused call.
                                    if (on && !appNotificationsEnabled) permissionPrompt = PermissionPrompt.ContinoidNotifications
                                },
                                allowNotifications = { permissionPrompt = PermissionPrompt.ContinoidNotifications },
                                setMacAllowed = { id, on -> settings.setForDevice(id, ContinoidFeature.DIALER, on) },
                            ),
                            messages = dev.continoid.android.ui.MessagesSettingsActions(
                                setReplyAsSms = settings::setSmsReplyAsSms,
                                allowSms = messagesPermissions.askSms,
                                allowContacts = messagesPermissions.askContacts,
                                allowSims = messagesPermissions.askSims,
                            ),
                            codes = CodesSettingsActions(
                                link = codes.linker::start,
                                linkTo = { deviceId ->
                                    codes.pickTarget(deviceId)
                                    codes.linker.start()
                                },
                                copyCommand = {
                                    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(
                                        ClipData.newPlainText("Continoid", dev.continoid.android.codes.codeAccessAdbCommand(BuildConfig.APPLICATION_ID)),
                                    )
                                    android.widget.Toast.makeText(context, context.getString(R.string.codes_adb_copied), android.widget.Toast.LENGTH_SHORT).show()
                                },
                                setEmailCodes = settings::setEmailCodes,
                            ),
                        )
                    when (route) {
                        Route.Setup -> SetupRoute(
                            hooks = setup,
                            settings = settingsUi,
                            actions = settingsUiActions,
                            pairedNames = trustedDevices.map { it.name },
                            nearby = listOfNotNull(usbPeer?.let { id ->
                                dev.continoid.android.ui.SetupNearbyMac(id, context.getString(R.string.pair_usb_mac), trustedDevices.any { it.id == id }, wired = true)
                            }) + peers.filter { usbPeer == null || it.deviceIdHint != usbPeer }.map { peer ->
                                dev.continoid.android.ui.SetupNearbyMac(peer.key, peer.deviceNameHint, trustedDevices.any { it.id == peer.deviceIdHint })
                            },
                            onPair = { mac ->
                                if (mac.wired) pairing.pairUsb(mac.key)
                                else peers.firstOrNull { it.key == mac.key }?.let { peer -> peer.host?.let { pairing.pair(it, peer.port ?: 42_458, peer.deviceNameHint, peer.deviceIdHint, peer.addresses) } }
                            },
                            pairingReady = SetupPairing(
                                request = pairingRequest,
                                armedSeconds = armedSeconds,
                                hold = pairing::holdPairingArmed,
                                allow = pairing::armPairing,
                                dismiss = pairing::dismissPairingRequest,
                                stop = pairing::disarmPairing,
                            ),
                            onAddDevice = { pairDialog = true },
                            onLookForDevices = pairing::lookForDevices,
                            onOpenNotificationAccess = onOpenNotificationAccessSettings,
                            onOpenSection = { showSection(it) },
                            onFinish = { openSettings ->
                                onOnboardingComplete()
                                stack.pop()
                                if (openSettings) stack.openSettings(Route.Settings)
                            },
                            onExit = { stack.pop() },
                            apply = { change ->
                                applySetupChange(change, settings, onSetGlobalFeature, uiPreferences, remotePreferences, updater, pairing.settingsSync::setEnabled)
                            },
                        )
                        Route.Permissions -> PermissionsRoute(
                            hooks = setup,
                            settings = settingsUi,
                            actions = settingsUiActions,
                            onRequestAppNotifications = onRequestAppNotifications,
                            onRequestDirectCalls = onRequestDirectCalls,
                            onOpenSection = { showSection(it) },
                        )
                        Route.Reset -> ResetRoute(setup, onBack = { stack.pop() })
                        Route.SettingsSearch -> {
                            val searchEntries = remember(settingsUi.developerMenu, settingsUi.sync, trustedDevices, androidx.compose.ui.platform.LocalConfiguration.current) {
                                dev.continoid.android.ui.search.SettingsSearchRegistry.resolve(
                                    context, settingsUi.developerMenu, settingsUi.sync,
                                    trustedDevices.map { dev.continoid.android.ui.search.SearchDevice(it.id, it.name, it.isAgent) },
                                )
                            }
                            dev.continoid.android.ui.search.SettingsSearchScreen(
                                entries = searchEntries,
                                onBack = { stack.pop() },
                                onOpen = { entry ->
                                    // The page opens on top of the search, so back returns to the results.
                                    searchHost.open(entry.route.key, entry.rowTitle.orEmpty(), entry.scope, entry.fallbackTitle, entry.expand, entry.fallbackScope)
                                    if (entry.route == Route.Settings) stack.pop() else stack.push(entry.route)
                                },
                            )
                        }
                        else -> SettingsScreen(group = (route as? Route.SettingsGroupPage)?.group, state = settingsUi, actions = settingsUiActions)
                    }
                }
                Route.SpeedTest -> {
                    val speedState by pairing.speedTest.state.collectAsStateWithLifecycle()
                    dev.continoid.android.ui.SpeedTestScreen(
                        state = speedState,
                        devices = remember(connections) { pairing.speedTestDevices() },
                        actions = dev.continoid.android.ui.SpeedTestActions(
                            back = { stack.pop() },
                            start = pairing.speedTest::start,
                            stop = pairing.speedTest::cancel,
                            copy = { report ->
                                context.getSystemService(ClipboardManager::class.java).setPrimaryClip(
                                    ClipData.newPlainText("Continoid speed test", report.plainText(BuildConfig.VERSION_NAME)),
                                )
                                android.widget.Toast.makeText(context, context.getString(R.string.speed_copied), android.widget.Toast.LENGTH_SHORT).show()
                            },
                        ),
                    )
                }
                Route.PerfTest -> {
                    val benchState by BenchState.state.collectAsStateWithLifecycle()
                    PerfTestScreen(
                        state = benchState,
                        pluggedIn = AndroidBenchProbe.isPluggedIn(context),
                        actions = PerfTestActions(
                            back = { stack.pop() },
                            run = { BenchService.start(context, it) },
                            cancel = { BenchService.cancel(context) },
                            copy = { report ->
                                context.getSystemService(ClipboardManager::class.java).setPrimaryClip(
                                    ClipData.newPlainText("Continoid performance test", report.toText { mode -> mode.english }),
                                )
                                android.widget.Toast.makeText(context, context.getString(R.string.perf_copied), android.widget.Toast.LENGTH_SHORT).show()
                            },
                            share = { report ->
                                context.startActivity(
                                    Intent.createChooser(
                                        Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, report.toJson()),
                                        context.getString(R.string.perf_share),
                                    ),
                                )
                            },
                            openCodeTest = if (BuildConfig.CODE_TEST_AVAILABLE) ({ stack.push(Route.CodeTest) }) else null,
                        ),
                    )
                }
                Route.CodeTest -> CodeTestScreen(
                    state = codeTestState,
                    smsDenied = codes.smsDenied,
                    smsGranted = codes.smsGranted,
                    actions = CodeTestActions(
                        back = { stack.pop() },
                        start = codes.startTest,
                        stop = codes.stopTest,
                        label = dev.continoid.android.codes.CodeTestSession::label,
                        finishReview = dev.continoid.android.codes.CodeTestSession::finishReview,
                        export = { report ->
                            context.startActivity(
                                Intent.createChooser(
                                    Intent(Intent.ACTION_SEND).setType("application/json").putExtra(Intent.EXTRA_TEXT, report.toJson().toString(2)),
                                    context.getString(R.string.codetest_export),
                                ),
                            )
                        },
                        delete = codes.stopTest,
                        restart = codes.restart,
                        openAppSettings = codes.openAppSettings,
                    ),
                )
                Route.Places -> dev.continoid.android.ui.PlacesScreen(
                    state = folderUi.placesState,
                    actions = dev.continoid.android.ui.PlacesScreenActions(
                        back = { stack.pop() },
                        add = folderUi.placesActions.add,
                        allowFullAccess = folderUi.placesActions.allowFullAccess,
                        grantAgain = folderUi.placesActions.grantAgain,
                        remove = folderUi.placesActions.remove,
                        rename = folderUi.placesActions.rename,
                    ),
                )
                Route.NotificationApps -> NotificationAppsScreen(
                    state = NotificationAppsState(
                        applications = notificationApplications.entries
                            .sortedBy { "${it.value.lowercase()}\u0000${it.key}" }
                            .map { it.key to it.value },
                        disabled = settingsState.disabledNotificationPackages,
                    ),
                    back = { stack.pop() },
                    setEnabled = { packageName, enabled ->
                        settings.observeNotificationApplication(packageName, notificationApplications.getValue(packageName))
                        settings.setNotificationApplicationEnabled(packageName, enabled)
                        ContinoidNotificationListenerService.filterChanged(packageName, enabled)
                    },
                )
            }
        }
    }

    UpdatePrompts(updater)
    dev.continoid.android.ui.UpdateAllSheetHost(updateAllSheet, updateAllState, updateAllActions)
    FolderQuestionHost(folderUi)
    AttachSheetHost(attach)

    // Asked once, after the first connection, while Android may still pause Continoid in Doze.
    if (!batteryExempt && !batteryPromptShown && !showOnboarding && connections.isNotEmpty() && pairingFlow == PairingState.Idle) {
        AlertDialog(
            onDismissRequest = uiPreferences::setBatteryPromptShown,
            title = { Text(stringResource(R.string.battery_prompt_title)) },
            text = { Text(stringResource(R.string.battery_prompt_body)) },
            confirmButton = {
                Button(onClick = {
                    uiPreferences.setBatteryPromptShown()
                    onRequestBatteryExemption()
                }) { Text(stringResource(R.string.action_allow)) }
            },
            dismissButton = { TextButton(onClick = uiPreferences::setBatteryPromptShown) { Text(stringResource(R.string.action_not_now)) } },
        )
    }

    // What's new, once after an update (the Home banner first for people who updated from before setup).
    WhatsNewHost(
        hooks = setup,
        updater = updater,
        onHome = stack.top == Route.Home,
        setupShowing = Route.Setup in stack.entries,
        onReviewSetup = {
            setup.startReview()
            stack.push(Route.Setup)
        },
        openUrl = { runCatching { uriHandler.openUri(it) } },
    )

    if (pairDialog) {
        LaunchedEffect(Unit) { pairing.usbAccessoryAttached() }
        PairDialog(
            peers = peers,
            trustedIds = trustedDevices.mapTo(HashSet()) { it.id },
            connectedIds = connections.mapTo(HashSet()) { it.deviceId },
            request = pairingRequest,
            armedSeconds = armedSeconds,
            onHold = pairing::holdPairingArmed,
            onAllow = pairing::armPairing,
            onNotNow = pairing::dismissPairingRequest,
            onStop = pairing::disarmPairing,
            onPair = { peer ->
                pairDialog = false
                peer.host?.let { pairing.pair(it, peer.port ?: 42_458, peer.deviceNameHint, peer.deviceIdHint, peer.addresses) }
            },
            onDismiss = { pairDialog = false },
            usbPeer = usbPeer?.takeUnless { id -> connections.any { it.deviceId == id } },
            onPairUsb = { id -> pairDialog = false; pairing.pairUsb(id) },
            onPairBluetooth = { pairDialog = false; pairing.pairBluetooth() },
            onInvite = {
                pairDialog = false
                inviteDialog = ""
            },
            onAddress = { typed ->
                pairDialog = false
                val (host, port) = dev.continoid.android.agents.tailnetTarget(typed)
                // Only tailnet addresses: a name is looked up first and dialled only where it points into the tailnet.
                val main = android.os.Handler(android.os.Looper.getMainLooper())
                val notOnTailnet = {
                    android.widget.Toast.makeText(context, context.getString(R.string.pair_tailnet_not_found), android.widget.Toast.LENGTH_LONG).show()
                }
                if (dev.continoid.android.agents.refusedTailnetLiteral(host)) {
                    notOnTailnet()
                } else {
                    Thread {
                        val address = runCatching { java.net.InetAddress.getAllByName(host).map { it.hostAddress.orEmpty() } }.getOrDefault(emptyList())
                            .firstOrNull { dev.continoid.android.agents.isTailnetAddress(it) }
                        main.post { if (address != null) pairing.pair(address, port, host) else notOnTailnet() }
                    }.start()
                }
            },
            tailscale = tailscaleState,
            tailscaleActions = tailscaleActions,
        )
    }

    inviteDialog?.let { link ->
        dev.continoid.android.ui.InviteDialog(
            initial = link.ifEmpty { null },
            parse = { text ->
                when (val result = dev.continoid.android.agents.parseInvite(text, agentHooks.controlUrl, System.currentTimeMillis())) {
                    is dev.continoid.android.agents.InviteParse.Ok ->
                        if (pairing.inviteReady()) result.invite to null else null to dev.continoid.android.ui.InviteProblem.NEEDS_CONNECT
                    dev.continoid.android.agents.InviteParse.Expired -> null to dev.continoid.android.ui.InviteProblem.EXPIRED
                    dev.continoid.android.agents.InviteParse.OtherService -> null to dev.continoid.android.ui.InviteProblem.OTHER_SERVICE
                    dev.continoid.android.agents.InviteParse.Invalid -> null to dev.continoid.android.ui.InviteProblem.INVALID
                }
            },
            start = pairing::startInvitePairing,
            readClipboard = readClipboard,
            onScan = {
                inviteDialog = null
                context.startActivity(android.content.Intent(context, dev.continoid.android.agents.InviteScanActivity::class.java))
            },
            onDismiss = { inviteDialog = null },
        )
    }

    askOpen?.let { open ->
        val deviceId = open.first
        val askId = open.second
        val ask = remember(deviceId, askId, agentChanges) { pairing.agents.openAsk(deviceId, askId) }
        if (ask == null) {
            LaunchedEffect(Unit) { askOpen = null }
        } else {
            dev.continoid.android.ui.AskDialog(
                ask,
                deviceName = trustedDevices.firstOrNull { it.id == deviceId }?.name.orEmpty(),
                onAnswer = { option, text ->
                    askOpen = null
                    Thread { pairing.agents.answer(deviceId, askId, option, text) }.start()
                },
                onDismiss = { askOpen = null },
            )
        }
    }

    forgetting?.let { ring ->
        AlertDialog(
            onDismissRequest = { forgetting = null },
            title = { Text(stringResource(R.string.forget_title, ring.name)) },
            text = { Text(stringResource(R.string.forget_body)) },
            confirmButton = {
                TextButton(onClick = {
                    forgetting = null
                    ring.deviceId?.let(pairing::forget)
                }) { Text(stringResource(R.string.action_forget), color = ContinoidTheme.colors.warn) }
            },
            dismissButton = { TextButton(onClick = { forgetting = null }) { Text(stringResource(R.string.action_cancel)) } },
        )
    }

    // The pairing flow only: connected devices never hide or replace the prompt.
    PairingSheet(
        pairingFlow,
        PairingSheetActions(
            confirm = pairing::confirm,
            reject = pairing::reject,
            cancel = pairing::cancel,
            // The dialled end retries by finding the device nearby; when it is not there, the nearby list opens.
            retry = { if (!pairing.retryPairing()) pairDialog = true },
            dismiss = pairing::dismiss,
        ),
    )

    ScreenshotAccessDialog(screenshotAccess)

    // The explainer the first time a feature needs the permission; straight on once explained.
    permissionPrompt?.let { prompt ->
        val kind = when (prompt) {
            PermissionPrompt.ContinoidNotifications -> dev.continoid.android.setup.PermissionKind.POST_NOTIFICATIONS
            PermissionPrompt.NotificationForwarding -> dev.continoid.android.setup.PermissionKind.NOTIFICATION_ACCESS
            PermissionPrompt.DirectCalls -> dev.continoid.android.setup.PermissionKind.PHONE_CALLS
        }
        ExplainedPermission(
            setup, kind,
            onContinue = {
                permissionPrompt = null
                when (prompt) {
                    PermissionPrompt.NotificationForwarding -> onOpenNotificationAccessSettings()
                    PermissionPrompt.DirectCalls -> onRequestDirectCalls()
                    PermissionPrompt.ContinoidNotifications -> onRequestAppNotifications()
                }
            },
            onDismiss = { permissionPrompt = null },
        )
    }


}

/** An agent's page: grants and activity from the coordinator's agents, export through the system's Save dialog. */
@Composable
private fun AgentRoute(
    ring: DeviceRing,
    pairing: PairingCoordinator,
    connected: Boolean,
    showPresets: Boolean,
    now: Long,
    changes: Long,
    back: () -> Unit,
    forget: () -> Unit,
) {
    val deviceId = ring.deviceId ?: return
    val context = LocalContext.current
    val hub = pairing.agents
    val grants = remember(deviceId, changes, now) { hub.views(deviceId) }
    val activity = remember(deviceId, changes, now) { hub.audit.entries(deviceId) }
    val info = remember(deviceId, changes) { hub.info(deviceId) }
    val export = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.CreateDocument("application/json"),
    ) { uri ->
        uri ?: return@rememberLauncherForActivityResult
        val json = hub.audit.exportJson(deviceId, ring.name)
        Thread { runCatching { context.contentResolver.openOutputStream(uri)?.use { it.write(json.toByteArray()) } } }.start()
    }
    dev.continoid.android.ui.AgentDeviceScreen(
        state = dev.continoid.android.ui.AgentPageState(
            ring = ring,
            info = info,
            connected = connected,
            grants = grants,
            activity = activity,
            showPresets = showPresets,
            folderName = dev.continoid.android.agents.agentFolderName(ring.name),
            now = now,
            overTailnet = remember(deviceId, changes) { pairing.pairedOverTailnet(deviceId) },
        ),
        actions = dev.continoid.android.ui.AgentPageActions(
            back = back,
            forget = forget,
            disconnect = { pairing.disconnectByUser(deviceId) },
            connect = { pairing.retryNow(deviceId) },
            setGrant = { grant, on, window -> Thread { hub.setGrant(deviceId, grant, on, window) }.start() },
            applyPreset = { preset, window -> Thread { hub.applyPreset(deviceId, preset, window) }.start() },
            export = { export.launch("continoid-activity-${dev.continoid.android.agents.agentFolderName(ring.name)}.json") },
            clear = { Thread { hub.clearActivity(deviceId) }.start() },
            trustAsDevice = { pairing.trustAsMyDevice(deviceId); back() },
        ),
    )
}

/**
 * Pairing over the tailnet (docs/mesh-and-codes.md, phase 2): with Tailscale on, a device's tailnet name (MagicDNS) or
 * address, dialled like a device found on this Wi-Fi. The other device taps Allow pairing (or runs
 * `continoid pair --allow`); both then show the same code.
 */
@Composable
private fun TailnetAddressRow(onPair: (String) -> Unit) {
    var address by androidx.compose.runtime.saveable.rememberSaveable { androidx.compose.runtime.mutableStateOf("") }
    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(stringResource(R.string.pair_tailnet_title), style = ContinoidType.itemTitle)
        Text(stringResource(R.string.pair_tailnet_detail), style = ContinoidType.itemBody, color = ContinoidTheme.colors.onSurfaceVariant)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            androidx.compose.material3.OutlinedTextField(
                value = address,
                onValueChange = { address = it.take(253) },
                singleLine = true,
                placeholder = { Text(stringResource(R.string.pair_tailnet_hint)) },
                colors = dev.continoid.android.ui.continoidTextFieldColors(),
                modifier = Modifier.weight(1f).testTag("pair-tailnet-address"),
            )
            TextButton(onClick = { address.trim().takeIf { it.isNotEmpty() }?.let(onPair); address = "" }, enabled = address.isNotBlank()) {
                Text(stringResource(R.string.pair_tailnet_pair))
            }
        }
    }
}

@androidx.annotation.RequiresApi(31)
@Composable
private fun BluetoothPairButton(start: () -> Unit) {
    val context = LocalContext.current
    if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) return
    val permissions = arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
    fun granted() = permissions.all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (granted()) start()
        else android.widget.Toast.makeText(context, R.string.pair_ble_permission, android.widget.Toast.LENGTH_LONG).show()
    }
    androidx.compose.material3.TextButton(onClick = { if (granted()) start() else request.launch(permissions) }) {
        Text(stringResource(R.string.pair_ble))
    }
    Text(stringResource(R.string.pair_ble_help), style = ContinoidType.bodyText, color = ContinoidTheme.colors.onSurfaceVariant)
}

/** Add: devices on this Wi-Fi, to pair or reconnect. */
@Composable
internal fun PairDialog(
    peers: List<DiscoveredPeer>,
    trustedIds: Set<String>,
    connectedIds: Set<String>,
    onPair: (DiscoveredPeer) -> Unit,
    onDismiss: () -> Unit,
    request: PairingRequest? = null,
    armedSeconds: Int = 0,
    onHold: (Boolean) -> Unit = {},
    onAllow: () -> Unit = {},
    onNotNow: () -> Unit = {},
    onStop: () -> Unit = {},
    /** Remote pairing by invite (the continoid command); null hides the entry. */
    onInvite: (() -> Unit)? = null,
    /** Pairing over the tailnet: a typed tailnet name or address; null hides the field. */
    onAddress: ((String) -> Unit)? = null,
    tailscale: dev.continoid.android.tailscale.TailscaleSetupState? = null,
    tailscaleActions: dev.continoid.android.tailscale.TailscaleSetupActions = dev.continoid.android.tailscale.TailscaleSetupActions(),
    scrollState: androidx.compose.foundation.ScrollState = rememberScrollState(),
    initiallyShowAddress: Boolean = false,
    usbPeer: String? = null,
    onPairUsb: (String) -> Unit = {},
    onPairBluetooth: (() -> Unit)? = null,
) {
    var showAddress by rememberSaveable { mutableStateOf(initiallyShowAddress) }
    val colors = ContinoidTheme.colors
    val visible = peers.filter { it.deviceIdHint == null || (it.deviceIdHint !in connectedIds && it.deviceIdHint != usbPeer) }
    // While this screen is open a Mac can start pairing from its side too.
    val hold by rememberUpdatedState(onHold)
    DisposableEffect(Unit) {
        hold(true)
        onDispose { hold(false) }
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.pair_title)) },
        text = {
            Column(
                Modifier.heightIn(max = LocalConfiguration.current.screenHeightDp.dp * 0.55f).verticalScroll(scrollState),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(stringResource(R.string.pair_body), style = ContinoidType.bodyText, color = colors.onSurfaceVariant)
                PairingReadyCard(request, armedSeconds, onAllow, onNotNow, onStop, Modifier.padding(top = 4.dp))
                if (Build.VERSION.SDK_INT >= 31 && onPairBluetooth != null) {
                    BluetoothPairButton(onPairBluetooth)
                }
                if (usbPeer != null) {
                    androidx.compose.material3.TextButton(onClick = { onPairUsb(usbPeer) }) {
                        Text(stringResource(R.string.pair_usb_mac))
                    }
                }
                if (visible.isEmpty() && usbPeer == null) {
                    Text(stringResource(R.string.pair_searching), style = ContinoidType.bodyText, modifier = Modifier.padding(top = 8.dp))
                }
                visible.forEach { peer ->
                    val trusted = peer.deviceIdHint in trustedIds
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .heightIn(min = 56.dp)
                            .clip(RoundedCornerShape(16.dp))
                            .clickable(role = Role.Button) { onPair(peer) }
                            .padding(horizontal = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        DeviceGlyph(RingState.NEARBY.style(), deviceIcon(peer.platformHint), 40.dp, iconSize = 18.dp)
                        Column(Modifier.weight(1f)) {
                            Text(peer.deviceNameHint, style = ContinoidType.itemTitle)
                            Text(
                                stringResource(if (trusted) R.string.pair_paired_suffix else R.string.pair_new_suffix),
                                style = ContinoidType.itemBody,
                                color = colors.onSurfaceVariant,
                            )
                        }
                    }
                }
                onInvite?.let { dev.continoid.android.ui.InviteEntryRow(it, Modifier.padding(top = 8.dp)) }
                onAddress?.let { pairAddress ->
                    TextButton(onClick = { showAddress = !showAddress }, modifier = Modifier.fillMaxWidth()) {
                        Text(stringResource(R.string.tailscale_title), Modifier.weight(1f))
                        Icon(ContinoidIcons.ChevronRight, stringResource(if (showAddress) R.string.settings_expanded else R.string.settings_collapsed),
                            Modifier.rotate(if (showAddress) -90f else 90f))
                    }
                    if (showAddress) {
                        tailscale?.let { dev.continoid.android.ui.TailscaleSetupGuidance(it, tailscaleActions) }
                        TailnetAddressRow(pairAddress)
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) } },
    )
}

private fun decodeArtwork(encoded: String?): ImageBitmap? = runCatching {
    val bytes = Base64.decode(encoded ?: return@runCatching null, Base64.DEFAULT)
    if (bytes.size > 16384) return@runCatching null
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth !in 1..128 || bounds.outHeight !in 1..128) return@runCatching null
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
}.getOrNull()

private val CALL_INTEGRATION_PERMISSIONS = arrayOf(
    Manifest.permission.CALL_PHONE,
    Manifest.permission.READ_PHONE_STATE,
    Manifest.permission.ANSWER_PHONE_CALLS,
)

/** The feedback line after "Look for devices again". */
private fun rediscoverMessage(context: android.content.Context, result: RediscoverState.Done): String {
    fun names(list: List<String>): String =
        if (list.size > 2) context.resources.getQuantityString(R.plurals.rediscover_many, list.size, list.size) else list.joinToString(", ")
    return when {
        result.found.isNotEmpty() && result.stillMissing.isNotEmpty() ->
            context.getString(R.string.rediscover_found_missing, names(result.found), names(result.stillMissing))
        result.found.isNotEmpty() -> context.getString(R.string.rediscover_found, names(result.found))
        result.stillMissing.isNotEmpty() -> context.getString(R.string.rediscover_missing, names(result.stillMissing))
        else -> context.getString(R.string.rediscover_none)
    }
}

/** The snackbar line for a Mac action status, or null when the screen already shows it. */
/** A shared stream Continoid may read: a content URI from another app, not a file path or one of Continoid's own providers. */
internal fun isShareableStream(scheme: String?, authority: String?, applicationId: String): Boolean {
    if (!scheme.equals(android.content.ContentResolver.SCHEME_CONTENT, ignoreCase = true) || authority.isNullOrEmpty()) return false
    val owner = authority.substringAfterLast('@').lowercase()
    val id = applicationId.lowercase()
    return owner != id && !owner.startsWith("$id.")
}

internal fun macActionMessage(
    context: android.content.Context,
    status: dev.continoid.android.actions.MacActionStatus,
    title: String?,
    macName: String,
): String? {
    val kind = dev.continoid.android.actions.MacActionIds.kind(status.actionId)
    return when (status.outcome) {
        dev.continoid.android.actions.MacActionOutcome.RUNNING -> null
        dev.continoid.android.actions.MacActionOutcome.DONE -> when (kind) {
            dev.continoid.android.actions.MacActionKind.APP -> context.getString(R.string.mac_action_done_app, title ?: "", macName)
            dev.continoid.android.actions.MacActionKind.SHORTCUT -> context.getString(R.string.mac_action_done_shortcut, title ?: "", macName)
            else -> null
        }
        dev.continoid.android.actions.MacActionOutcome.NOT_CONFIRMED -> context.getString(R.string.mac_action_not_confirmed, macName)
        dev.continoid.android.actions.MacActionOutcome.NOT_SENT -> context.getString(R.string.mac_action_not_sent, macName)
        dev.continoid.android.actions.MacActionOutcome.REFUSED -> when (status.reason) {
            "not_allowed" -> context.getString(R.string.mac_action_refused_not_allowed, macName)
            "invalid" -> context.getString(R.string.mac_action_refused_invalid, macName)
            "rate_limited" -> context.getString(R.string.mac_action_refused_rate_limited)
            "busy" -> context.getString(R.string.mac_action_refused_busy, macName)
            "permission_required" -> context.getString(R.string.mac_action_refused_permission, macName)
            "unavailable" -> context.getString(R.string.mac_action_refused_unavailable, macName)
            else -> context.getString(R.string.mac_action_refused_failed, macName)
        }
    }
}
