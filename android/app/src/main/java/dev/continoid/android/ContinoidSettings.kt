package dev.continoid.android

import android.content.Context
import dev.continoid.android.media.CallMediaMode
import dev.continoid.android.media.CallMediaPolicy
import dev.continoid.android.media.CallMediaRestoration
import dev.continoid.android.folders.ConflictPolicy
import dev.continoid.android.folders.DEFAULT_PLACE_ID
import dev.continoid.android.folders.DestinationMode
import dev.continoid.android.folders.FolderDestination
import dev.continoid.android.folders.FolderReceiveSettings
import dev.continoid.android.folders.isPlaceId
import dev.continoid.android.folders.recentDestinations
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

enum class ContinoidFeature(val key: String, val title: String) {
    CLIPBOARD("clipboard", "Clipboard"),
    FILES("files", "File transfer"),
    NOTIFICATIONS("notifications", "Notification forwarding"),
    BATTERY("battery", "Battery status"),
    FIND_DEVICE("find_device", "Find Device"),
    PING("ping", "Ping"),
    LINKS("links", "Web links"),
    MEDIA("media", "Mac media controls"),
    CALLS("calls", "Calls from Mac"),

    /** Draft, edition only: this phone may control a Mac that grants remote input. */
    REMOTE_INPUT("remote_input_draft1", "Remote control"),

    /**
     * Draft, edition only: this phone may run the actions a Mac allows it (lock, sleep, volume, apps,
     * Shortcuts). On by default here; the Mac is the gate (off by default and granted per phone).
     */
    MAC_ACTIONS("mac_actions_draft1", "Mac actions"),

    /** Draft, edition only: a Mac may ask this phone for a photo; the person takes it. On by default. */
    CAMERA("camera_draft1", "Take photos for the Mac"),

    /**
     * Draft, edition only (v0.9 prototype, view only): a Mac may see this phone's screen. The person confirms in
     * Android's dialog every time; off by default on every install.
     */
    SCREEN("screen_draft1", "Share screen with Macs"),

    /**
     * Draft, edition only: the Mac shows this phone's SMS conversations, sends texts and answers SMS
     * notifications. Off by default on every install, including ones from before off-until-chosen.
     */
    SMS("sms_draft1", "Text messages"),

    /** Optional, per-device call state and local media quieting. Never enabled for old peers. */
    CALL_QUIET("call_quiet_draft1", "Quiet media during calls"),

    /**
     * Draft, edition only: the Mac's Calls window (keypad, contact search, recent calls, calls through this
     * phone and its WhatsApp). Off by default, and each Mac needs its own permission.
     */
    DIALER("dialer_draft1", "Calls window"),

    /**
     * Draft, edition only: see a Mac's screen on this phone, and control it when the Mac allows that
     * (screen_control_draft1). Access is granted per phone on the Mac.
     */
    SCREEN_CONTROL("screen_control_draft1", "See Mac screens"),

    /**
     * Draft, edition only: paired Macs can turn Do Not Disturb or ringer silence on and off on this
     * phone, with optional duration timers. Protocol 2 only, on by default.
     */
    PHONE_QUIET("phone_quiet_draft1", "Quiet phone from Mac"),
}

/** These switches grant permission to receive alerts on this device. */
val ContinoidFeature.incomingAlert: Boolean get() = this == ContinoidFeature.FIND_DEVICE || this == ContinoidFeature.PING

internal fun ContinoidFeature.canSend(localEnabled: Boolean, remoteEnabled: Boolean): Boolean =
    effectiveFeatureAvailable(incomingAlert || localEnabled, remoteEnabled)

/** Client capabilities whose access is controlled by the Mac. */
val ContinoidFeature.controlledByMac: Boolean get() =
    this == ContinoidFeature.REMOTE_INPUT || this == ContinoidFeature.MAC_ACTIONS ||
        this == ContinoidFeature.SCREEN_CONTROL || this == ContinoidFeature.MEDIA

/** Off for a device until it is allowed there: the global switch alone allows nothing. */
val ContinoidFeature.needsDeviceGrant: Boolean get() = this == ContinoidFeature.CALL_QUIET || this == ContinoidFeature.DIALER

internal fun featureEnabledByLegacyPeer(feature: ContinoidFeature): Boolean =
    feature !in setOf(
        ContinoidFeature.CALLS, ContinoidFeature.PING, ContinoidFeature.LINKS, ContinoidFeature.MEDIA,
        ContinoidFeature.REMOTE_INPUT, ContinoidFeature.MAC_ACTIONS, ContinoidFeature.CAMERA, ContinoidFeature.SCREEN, ContinoidFeature.SMS, ContinoidFeature.CALL_QUIET,
        ContinoidFeature.DIALER, ContinoidFeature.SCREEN_CONTROL, ContinoidFeature.PHONE_QUIET,
    )

/** Features that start off until the person turns them on. */
/** Connect away from home while nobody chose: off. */
const val CONNECT_AWAY_DEFAULT = false

internal fun featureOnByDefault(feature: ContinoidFeature): Boolean =
    feature !in setOf(ContinoidFeature.SCREEN, ContinoidFeature.SMS, ContinoidFeature.CALL_QUIET, ContinoidFeature.DIALER)

data class ContinoidSettingsState(
    val deviceName: String,
    val globalFeatures: Map<ContinoidFeature, Boolean>,
    val deviceFeatures: Map<String, Map<ContinoidFeature, Boolean>>,
    val notificationApplications: Map<String, String>,
    val disabledNotificationPackages: Set<String>,
    val hiddenContentNotificationPackages: Set<String> = emptySet(),
    val directCallsEnabled: Boolean,
    /** Automatic clipboard: send on copy, paste on the other device. On by default. */
    val autoClipboardGlobal: Boolean,
    /** Per-device automatic clipboard; absent means it follows [autoClipboardGlobal]. */
    val autoClipboardDevices: Map<String, Boolean>,
    /** Optional background clipboard via READ_LOGS (off by default; advanced, needs ADB setup). */
    val backgroundClipboardEnabled: Boolean,
    /** Show clipboard controls in this phone's connection notification. Off by default. */
    val clipboardNotificationEnabled: Boolean = false,
    /** Clipboard > Copy images and files: offers for images, files and long text. On by default. */
    val clipboardFilesEnabled: Boolean = true,
    /** Clipboard > Send right away up to, in bytes; 0 is "Always ask when pasting". */
    val clipboardEagerLimit: Long = ClipLimits.DEFAULT_EAGER_LIMIT,
    /** Clipboard > Show Send last screen capture in the connection notification. */
    val screenshotSendEnabled: Boolean = true,
    /** Clipboard > Send screenshots automatically: new screenshots go to the selected Mac. Never synced. */
    val screenshotAutoSyncEnabled: Boolean = false,
    /** Files > Send camera photos and videos automatically: new DCIM/Camera items go to the selected Mac. Never synced. */
    val cameraMediaAutoSyncEnabled: Boolean = false,
    /** This phone > Keep Wi-Fi awake: a Wi-Fi lock while connected (Android 13 and older; off by default). */
    val keepWifiAwake: Boolean = false,
    /** Files > Folders sent to this phone (3.2). Synced later with settings sync; per phone for now. */
    val folderMode: DestinationMode = DestinationMode.SENDER_PICKS,
    /** Files > When a folder already exists (3.3). */
    val folderConflict: ConflictPolicy = ConflictPolicy.ASK,
    /** Files > Default folder: a place ID, `default` for Download/Continoid. Never synced. */
    val folderDefaultPlace: String = DEFAULT_PLACE_ID,
    /**
     * Files > Allow other devices to change files here: phone only, off by default (Rahul, 2026-10-25; widened
     * from "replace" in Files 2.0). Off: a Replace chosen on the other device asks here first, and uploads into
     * places from the Mac's Phone files window are refused (`read_only`). Browsing and downloading need only
     * [allowBrowseFromOtherDevices].
     */
    val allowReplaceFromOtherDevices: Boolean = false,
    /**
     * Files > Let other devices browse this phone: paired devices with File transfer on can list granted
     * places, recent documents and (with photo access) photos and videos, see thumbnails and download.
     * On by default (Rahul, 2026-10-27: "browsing allowed, writing needs the switch"). Advertised as
     * files_browse_draft1.
     */
    val allowBrowseFromOtherDevices: Boolean = true,
    /**
     * Files > Resume interrupted files automatically: single files a disconnect interrupted go again when their
     * device reconnects within 24 hours, from what it kept (files_resume_draft1), as folders resume. On by default
     * (the coordinator's call under Rahul's "sensible default with customisation" rule). On this phone only.
     */
    val autoResumeFiles: Boolean = true,
    /**
     * Files > Include hidden files when sending folders: dotfiles and dot-folders that are not system files. Off by
     * default, as on the Mac (`settings.folders.includeHidden`). Applies to folders this phone sends and to folders a
     * Mac downloads from it.
     */
    val folderIncludeHidden: Boolean = false,
    /**
     * Files > Include system files when sending folders: `.DS_Store`, `._*`, `Thumbs.db` and the rest of
     * [dev.continoid.android.folders.SystemFiles]. Off by default, as on the Mac (`settings.folders.includeSystem`).
     */
    val folderIncludeSystem: Boolean = false,
    /** The Save to… sheet's recent destinations, newest first. On this phone only. */
    val recentFolderDestinations: List<FolderDestination> = emptyList(),
    /** Privacy > Logging: what reaches Logcat and exported diagnostics. On this phone only. */
    val logging: LoggingPolicy = LoggingPolicy(),
    /** Local notification routing preference; never synced as another device's identity. */
    val smartNotificationRouting: Boolean = true,
    val preferredNotificationDeviceId: String? = null,
    /** Notifications > Share Do Not Disturb with Macs (focus_sync_draft1). Off by default. */
    val focusShare: Boolean = false,
    /** Notifications > Follow the Mac's Focus: Do Not Disturb follows the Macs. Off by default. */
    val focusFollow: Boolean = false,
    /**
     * Updates > Let paired devices start updates on this phone (updates_draft1). On by default: it only
     * starts Continoid's own update from this phone's channel, with its own checks (docs/continoid-edition.md).
     */
    val updatesRemoteStart: Boolean = true,
    /**
     * Updates > Update all devices automatically, as the person set it, or null when they never did:
     * then it follows the release channel (on for Beta, off for Stable, see
     * [dev.continoid.android.updates.AutoUpdateRules.enabled]). A choice they made sticks across channel changes.
     */
    val updatesAutoAll: Boolean? = null,
    /** Text messages > Send replies as SMS: answers to SMS notifications skip the messaging app's own reply. Off by default. */
    val smsReplyAsSms: Boolean = false,
    /** Calls > Calls window > Ask on this phone first: every call from a Mac waits for a tap here. Off by default. */
    val dialerAskFirst: Boolean = false,
    /**
     * Connect away from home (draft connect_draft1): reach paired devices off the local network
     * through the QUIC tunnel, directly or through a Continoid relay. The person's choice (or a
     * synced one), or null when nobody chose: then it is off ([connectAway]).
     */
    val connectAwayChoice: Boolean? = null,
    /**
     * Notifications > Codes > Also read codes in email (email_codes_draft1, docs/codes-from-email.md): forward the
     * preview of mail-app notifications to Macs that read codes. The person's choice (or a synced one), or null when
     * nobody chose: then it is on ([emailCodes]). Synced as `codes.email`.
     */
    val emailCodesChoice: Boolean? = null,
    /** Local call/media behavior; the feature and every peer still need explicit permission. */
    val callMediaPolicy: CallMediaPolicy = CallMediaPolicy(),
    val shareAlwaysAsk: Boolean = false,
    val lastSharedMac: String? = null,
) {
    /** What Connect away from home does now: the choice, or off while there is none. */
    val connectAway: Boolean get() = connectAwayChoice ?: CONNECT_AWAY_DEFAULT

    /** What Also read codes in email does now: the choice, or on while there is none. */
    val emailCodes: Boolean get() = emailCodesChoice ?: dev.continoid.android.codes.EMAIL_CODES_DEFAULT

    /** What a folder transfer to this phone reads when it decides. */
    val folderReceiveSettings: FolderReceiveSettings
        get() = FolderReceiveSettings(folderMode, folderConflict, folderDefaultPlace, allowReplaceFromOtherDevices)

    /** What a folder this phone sends (or a Mac downloads) skips. */
    val folderScanOptions: dev.continoid.android.folders.FolderScanOptions
        get() = dev.continoid.android.folders.FolderScanOptions(folderIncludeHidden, folderIncludeSystem)
}

/** Automatic clipboard is on for a device when global and the per-device switch both allow it. */
internal fun effectiveAutoClipboardEnabled(
    globalEnabled: Boolean,
    deviceEnabled: Boolean?,
): Boolean = globalEnabled && deviceEnabled != false

internal fun effectiveFeatureEnabled(
    globalEnabled: Boolean,
    deviceEnabled: Boolean?,
): Boolean = globalEnabled && deviceEnabled != false

internal fun effectiveFeatureAvailable(localEnabled: Boolean, remoteEnabled: Boolean): Boolean =
    localEnabled && remoteEnabled

/** Include apps that have never posted a notification, including ones without a launcher icon. */
internal fun installedNotificationApplications(context: Context): Map<String, String> {
    val packageManager = context.packageManager
    return packageManager.getInstalledApplications(0)
        .filter { it.packageName != context.packageName }
        .associate { it.packageName to packageManager.getApplicationLabel(it).toString().ifBlank { it.packageName } }
}

/**
 * [defaultsGeneration]: which defaults a feature without a stored value takes
 * ([dev.continoid.android.setup.DefaultsGeneration]); stored values always win.
 */
class ContinoidSettings(context: Context, defaultDeviceName: String, private val defaultsGeneration: Int = dev.continoid.android.setup.DefaultsGeneration.FEATURES_ON) {
    private val preferences = context.getSharedPreferences("continoid.settings", Context.MODE_PRIVATE)
    private val mutableState = MutableStateFlow(load(defaultDeviceName))
    val state: StateFlow<ContinoidSettingsState> = mutableState.asStateFlow()

    init {
        ContinoidLogging.policy = mutableState.value.logging
    }

    fun setLogging(policy: LoggingPolicy) {
        preferences.edit().apply {
            loggingPreferenceValues(policy).forEach { (key, value) -> putBoolean(key, value) }
        }.apply()
        ContinoidLogging.policy = policy
        mutableState.value = mutableState.value.copy(logging = policy)
    }

    fun setDeviceName(value: String) {
        val name = value.trim().take(64).ifBlank { "Android device" }
        preferences.edit().putString(KEY_DEVICE_NAME, name).apply()
        mutableState.value = mutableState.value.copy(deviceName = name)
    }

    /**
     * A switch turned on or off here. Share screen with Macs cannot be turned on while a Mac controls this phone: with
     * Unattended access it would let a Mac on Default see the phone without asking (raisingBlocked).
     */
    fun setGlobal(feature: ContinoidFeature, enabled: Boolean) {
        if (!applyGlobal(feature, enabled)) return
        if (feature == ContinoidFeature.SCREEN) preferences.edit().remove(KEY_SCREEN_ON_BY_SYNC).apply()
    }

    /**
     * The same switch, set by settings sync from another device. Share screen with Macs turned on this way never allows
     * unattended viewing ([screenOnBySync]): a synced choice is not this phone's consent.
     */
    fun setGlobalFromSync(feature: ContinoidFeature, enabled: Boolean) {
        val wasOn = mutableState.value.globalFeatures[feature] == true
        if (!applyGlobal(feature, enabled)) return
        if (feature != ContinoidFeature.SCREEN) return
        when {
            !enabled -> preferences.edit().remove(KEY_SCREEN_ON_BY_SYNC).apply()
            !wasOn -> preferences.edit().putBoolean(KEY_SCREEN_ON_BY_SYNC, true).apply()
        }
    }

    /** Share screen with Macs is on because another device turned it on, not this phone's own choice. */
    val screenOnBySync: Boolean get() = preferences.getBoolean(KEY_SCREEN_ON_BY_SYNC, false)

    private fun applyGlobal(feature: ContinoidFeature, enabled: Boolean): Boolean {
        if (feature.controlledByMac) return false
        if (enabled && feature == ContinoidFeature.SCREEN && mutableState.value.globalFeatures[feature] != true && raisingBlocked()) return false
        val effective = enabled && BuildGates.featureBuilt(feature)
        preferences.edit().putBoolean("global.${feature.key}", effective).apply()
        mutableState.value = mutableState.value.copy(
            globalFeatures = mutableState.value.globalFeatures + (feature to effective),
        )
        return true
    }

    fun setForDevice(deviceId: String, feature: ContinoidFeature, enabled: Boolean) {
        if (feature.controlledByMac) return
        if (enabled && feature == ContinoidFeature.SCREEN && mutableState.value.deviceFeatures[deviceId]?.get(feature) != true && raisingBlocked()) return
        preferences.edit().putBoolean("device.$deviceId.${feature.key}", enabled).apply()
        val current = mutableState.value.deviceFeatures[deviceId].orEmpty() + (feature to enabled)
        mutableState.value = mutableState.value.copy(
            deviceFeatures = mutableState.value.deviceFeatures + (deviceId to current),
        )
    }

    fun isEnabled(feature: ContinoidFeature, deviceId: String?): Boolean {
        val snapshot = mutableState.value
        if (!BuildGates.featureBuilt(feature)) return false
        if (feature.controlledByMac) return true
        if (feature.needsDeviceGrant && deviceId != null) {
            return snapshot.globalFeatures[feature] == true && snapshot.deviceFeatures[deviceId]?.get(feature) == true
        }
        return effectiveFeatureEnabled(
            globalEnabled = snapshot.globalFeatures[feature] != false,
            deviceEnabled = deviceId?.let { snapshot.deviceFeatures[it]?.get(feature) },
        )
    }

    @Synchronized
    fun observeNotificationApplication(packageName: String, applicationName: String) {
        val safePackage = packageName.take(256)
        val safeName = applicationName.take(128)
        if (safePackage.isBlank() || safeName.isBlank() || mutableState.value.notificationApplications[safePackage] == safeName) return
        preferences.edit().putString("$KEY_NOTIFICATION_APPLICATION_PREFIX$safePackage", safeName).apply()
        mutableState.value = mutableState.value.copy(
            notificationApplications = mutableState.value.notificationApplications + (safePackage to safeName),
        )
    }

    @Synchronized
    fun setNotificationApplicationEnabled(packageName: String, enabled: Boolean) {
        if (!mutableState.value.notificationApplications.containsKey(packageName)) return
        val disabled = if (enabled) {
            mutableState.value.disabledNotificationPackages - packageName
        } else {
            mutableState.value.disabledNotificationPackages + packageName
        }
        preferences.edit().putStringSet(KEY_DISABLED_NOTIFICATION_PACKAGES, disabled).apply()
        mutableState.value = mutableState.value.copy(disabledNotificationPackages = disabled)
    }

    @Synchronized
    fun isNotificationApplicationEnabled(packageName: String): Boolean =
        packageName !in mutableState.value.disabledNotificationPackages

    @Synchronized
    fun setNotificationContentHidden(packageName: String, hidden: Boolean) {
        if (!mutableState.value.notificationApplications.containsKey(packageName)) return
        val updated = if (hidden) {
            mutableState.value.hiddenContentNotificationPackages + packageName
        } else {
            mutableState.value.hiddenContentNotificationPackages - packageName
        }
        preferences.edit().putStringSet(KEY_HIDDEN_CONTENT_NOTIFICATION_PACKAGES, updated).apply()
        mutableState.value = mutableState.value.copy(hiddenContentNotificationPackages = updated)
    }

    @Synchronized
    fun isNotificationContentHidden(packageName: String): Boolean =
        packageName in mutableState.value.hiddenContentNotificationPackages

    fun setDirectCallsEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_DIRECT_CALLS_ENABLED, enabled).apply()
        mutableState.value = mutableState.value.copy(directCallsEnabled = enabled)
    }

    fun setCallMediaMode(mode: CallMediaMode) {
        preferences.edit().putString(KEY_CALL_MEDIA_MODE, mode.key).apply()
        mutableState.value = mutableState.value.copy(callMediaPolicy = mutableState.value.callMediaPolicy.copy(mode = mode))
    }

    fun setCallMediaRestoration(restoration: CallMediaRestoration) {
        preferences.edit().putString(KEY_CALL_MEDIA_RESTORATION, restoration.key).apply()
        mutableState.value = mutableState.value.copy(callMediaPolicy = mutableState.value.callMediaPolicy.copy(restoration = restoration))
    }

    fun setAutoClipboardGlobal(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_AUTO_CLIPBOARD_GLOBAL, enabled).apply()
        mutableState.value = mutableState.value.copy(autoClipboardGlobal = enabled)
    }

    fun setAutoClipboardForDevice(deviceId: String, enabled: Boolean) {
        preferences.edit().putBoolean("$KEY_AUTO_CLIPBOARD_DEVICE_PREFIX$deviceId", enabled).apply()
        mutableState.value = mutableState.value.copy(
            autoClipboardDevices = mutableState.value.autoClipboardDevices + (deviceId to enabled),
        )
    }

    fun setBackgroundClipboardEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_BACKGROUND_CLIPBOARD, enabled).apply()
        mutableState.value = mutableState.value.copy(backgroundClipboardEnabled = enabled)
    }

    fun setClipboardNotificationEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_CLIPBOARD_NOTIFICATION, enabled).apply()
        mutableState.value = mutableState.value.copy(clipboardNotificationEnabled = enabled)
    }

    fun setClipboardFilesEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_CLIPBOARD_FILES, enabled).apply()
        mutableState.value = mutableState.value.copy(clipboardFilesEnabled = enabled)
    }

    fun setClipboardEagerLimit(bytes: Long) {
        val value = bytes.takeIf { it in ClipLimits.EAGER_LIMIT_CHOICES } ?: ClipLimits.DEFAULT_EAGER_LIMIT
        preferences.edit().putLong(KEY_CLIPBOARD_EAGER_LIMIT, value).apply()
        mutableState.value = mutableState.value.copy(clipboardEagerLimit = value)
    }

    fun setShareAlwaysAsk(enabled: Boolean) {
        preferences.edit().putBoolean("share.alwaysAsk", enabled).apply()
        mutableState.value = mutableState.value.copy(shareAlwaysAsk = enabled)
    }

    fun setLastSharedMac(deviceId: String) {
        preferences.edit().putString("share.lastMac", deviceId).apply()
        mutableState.value = mutableState.value.copy(lastSharedMac = deviceId)
    }

    fun setScreenshotSendEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_SCREENSHOT_SEND, enabled).apply()
        mutableState.value = mutableState.value.copy(screenshotSendEnabled = enabled)
    }

    fun setScreenshotAutoSyncEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_SCREENSHOT_AUTO_SYNC, enabled).apply()
        mutableState.value = mutableState.value.copy(screenshotAutoSyncEnabled = enabled)
    }

    fun setCameraMediaAutoSyncEnabled(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_CAMERA_MEDIA_AUTO_SYNC, enabled).apply()
        mutableState.value = mutableState.value.copy(cameraMediaAutoSyncEnabled = enabled)
    }

    fun setKeepWifiAwake(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_KEEP_WIFI_AWAKE, enabled).apply()
        mutableState.value = mutableState.value.copy(keepWifiAwake = enabled)
    }

    fun setSmartNotificationRouting(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_SMART_NOTIFICATIONS, enabled).apply()
        mutableState.value = mutableState.value.copy(smartNotificationRouting = enabled)
    }

    fun setPreferredNotificationDeviceId(deviceId: String?) {
        val id = deviceId?.takeIf { it.isNotBlank() && it.length <= 128 }
        preferences.edit().apply { if (id == null) remove(KEY_PREFERRED_NOTIFICATION_DEVICE) else putString(KEY_PREFERRED_NOTIFICATION_DEVICE, id) }.apply()
        mutableState.value = mutableState.value.copy(preferredNotificationDeviceId = id)
    }

    fun setFocusShare(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_FOCUS_SHARE, enabled).apply()
        mutableState.value = mutableState.value.copy(focusShare = enabled)
    }

    /**
     * True while a Mac controls this phone (phone_control_draft1). The switches that let other devices in later (browse
     * this phone, change files here, start updates here) cannot be turned on meanwhile, as the phone control grants
     * cannot be raised: the controlling Mac could otherwise allow itself (security review 1.0). Turning them off works.
     */
    @Volatile var raisingBlocked: () -> Boolean = { false }

    fun setUpdatesRemoteStart(enabled: Boolean) {
        if (enabled && raisingBlocked()) return
        preferences.edit().putBoolean(KEY_UPDATES_REMOTE_START, enabled).apply()
        mutableState.value = mutableState.value.copy(updatesRemoteStart = enabled)
    }

    /** The person's own choice for Update all devices automatically: from now on it no longer follows the channel. */
    fun setUpdatesAutoAll(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_UPDATES_AUTO_ALL, enabled).apply()
        mutableState.value = mutableState.value.copy(updatesAutoAll = enabled)
    }

    fun setFocusFollow(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_FOCUS_FOLLOW, enabled).apply()
        mutableState.value = mutableState.value.copy(focusFollow = enabled)
    }

    fun setDialerAskFirst(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_DIALER_ASK_FIRST, enabled).apply()
        mutableState.value = mutableState.value.copy(dialerAskFirst = enabled)
    }

    fun setSmsReplyAsSms(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_SMS_REPLY_AS_SMS, enabled).apply()
        mutableState.value = mutableState.value.copy(smsReplyAsSms = enabled)
    }

    /** Text messages is on for at least one Mac (its global switch). */
    fun smsOn(): Boolean = BuildGates.sms && mutableState.value.globalFeatures[ContinoidFeature.SMS] == true

    /** The person's own choice (or a synced one) for Connect away from home: from now on it no longer follows the default. */
    fun setConnectAway(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_CONNECT_AWAY, enabled).apply()
        mutableState.value = mutableState.value.copy(connectAwayChoice = enabled)
    }

    /** The person's own choice (or a synced one) for Also read codes in email. */
    fun setEmailCodes(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_EMAIL_CODES, enabled).apply()
        mutableState.value = mutableState.value.copy(emailCodesChoice = enabled)
    }

    /**
     * Test builds only (debuggable): a control service URL and relay-only mode, set with
     * `adb shell run-as <app> ...` or the debug intent; release builds ignore both.
     */
    val connectDebugControlUrl: String? get() = preferences.getString(KEY_CONNECT_DEBUG_URL, null)?.takeIf { it.isNotBlank() }
    val connectDebugRelayOnly: Boolean get() = preferences.getBoolean(KEY_CONNECT_DEBUG_RELAY_ONLY, false)

    fun setConnectDebug(controlUrl: String?, relayOnly: Boolean) {
        preferences.edit().putString(KEY_CONNECT_DEBUG_URL, controlUrl).putBoolean(KEY_CONNECT_DEBUG_RELAY_ONLY, relayOnly).apply()
    }

    fun setFolderMode(mode: DestinationMode) {
        preferences.edit().putString(KEY_FOLDER_MODE, mode.wire).apply()
        mutableState.value = mutableState.value.copy(folderMode = mode)
    }

    fun setFolderConflict(policy: ConflictPolicy) {
        preferences.edit().putString(KEY_FOLDER_CONFLICT, policy.wire).apply()
        mutableState.value = mutableState.value.copy(folderConflict = policy)
    }

    fun setFolderDefaultPlace(placeId: String) {
        val value = placeId.takeIf(::isPlaceId) ?: DEFAULT_PLACE_ID
        preferences.edit().putString(KEY_FOLDER_DEFAULT_PLACE, value).apply()
        mutableState.value = mutableState.value.copy(folderDefaultPlace = value)
    }

    fun setFolderIncludeHidden(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_FOLDER_INCLUDE_HIDDEN, enabled).apply()
        mutableState.value = mutableState.value.copy(folderIncludeHidden = enabled)
    }

    fun setFolderIncludeSystem(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_FOLDER_INCLUDE_SYSTEM, enabled).apply()
        mutableState.value = mutableState.value.copy(folderIncludeSystem = enabled)
    }

    fun setAllowReplaceFromOtherDevices(enabled: Boolean) {
        if (enabled && raisingBlocked()) return
        preferences.edit().putBoolean(KEY_FOLDER_ALLOW_REPLACE, enabled).apply()
        mutableState.value = mutableState.value.copy(allowReplaceFromOtherDevices = enabled)
    }

    fun setAllowBrowseFromOtherDevices(enabled: Boolean) {
        if (enabled && raisingBlocked()) return
        preferences.edit().putBoolean(KEY_FILES_ALLOW_BROWSE, enabled).apply()
        mutableState.value = mutableState.value.copy(allowBrowseFromOtherDevices = enabled)
    }

    fun setAutoResumeFiles(enabled: Boolean) {
        preferences.edit().putBoolean(KEY_FILES_AUTO_RESUME, enabled).apply()
        mutableState.value = mutableState.value.copy(autoResumeFiles = enabled)
    }

    @Synchronized
    fun addRecentFolderDestination(destination: FolderDestination) {
        val list = recentDestinations(mutableState.value.recentFolderDestinations, destination)
        preferences.edit().putString(KEY_FOLDER_RECENT, encodeDestinations(list)).apply()
        mutableState.value = mutableState.value.copy(recentFolderDestinations = list)
    }

    /** A removed place leaves the recent list. */
    @Synchronized
    fun forgetPlace(placeId: String) {
        val list = mutableState.value.recentFolderDestinations.filterNot { it.placeId == placeId }
        preferences.edit().putString(KEY_FOLDER_RECENT, encodeDestinations(list)).apply()
        mutableState.value = mutableState.value.copy(recentFolderDestinations = list)
    }

    /** Settings sync (8.4): the person stored [key] before, so the first sync stamp counts it as chosen. */
    internal fun hasStored(key: String): Boolean = preferences.contains(key)

    /** Automatic clipboard for [deviceId], falling back to the global switch when unset. */
    fun isAutoClipboardEnabled(deviceId: String?): Boolean {
        val snapshot = mutableState.value
        return effectiveAutoClipboardEnabled(
            globalEnabled = snapshot.autoClipboardGlobal,
            deviceEnabled = deviceId?.let { snapshot.autoClipboardDevices[it] },
        )
    }

    fun removeDevice(deviceId: String) {
        if (mutableState.value.preferredNotificationDeviceId == deviceId) setPreferredNotificationDeviceId(null)
        val editor = preferences.edit()
        ContinoidFeature.entries.forEach { editor.remove("device.$deviceId.${it.key}") }
        editor.remove("$KEY_AUTO_CLIPBOARD_DEVICE_PREFIX$deviceId")
        editor.apply()
        mutableState.value = mutableState.value.copy(
            deviceFeatures = mutableState.value.deviceFeatures - deviceId,
            autoClipboardDevices = mutableState.value.autoClipboardDevices - deviceId,
        )
    }

    private fun load(defaultDeviceName: String): ContinoidSettingsState {
        val globals = ContinoidFeature.entries.associateWith {
            BuildGates.featureBuilt(it) &&
                (it.controlledByMac || preferences.getBoolean("global.${it.key}", dev.continoid.android.setup.DefaultsGeneration.featureDefault(it, defaultsGeneration)))
        }
        val perDevice = mutableMapOf<String, MutableMap<ContinoidFeature, Boolean>>()
        preferences.all.forEach { (key, value) ->
            if (!key.startsWith("device.") || value !is Boolean) return@forEach
            ContinoidFeature.entries.firstOrNull { key.endsWith(".${it.key}") }?.let { feature ->
                val deviceId = key.removePrefix("device.").removeSuffix(".${feature.key}")
                if (deviceId.isNotBlank() && !feature.controlledByMac) perDevice.getOrPut(deviceId, ::mutableMapOf)[feature] = value
            }
        }
        val notificationApplications = preferences.all.mapNotNull { (key, value) ->
            if (!key.startsWith(KEY_NOTIFICATION_APPLICATION_PREFIX) || value !is String) return@mapNotNull null
            val packageName = key.removePrefix(KEY_NOTIFICATION_APPLICATION_PREFIX)
            if (packageName.isBlank() || value.isBlank()) null else packageName to value
        }.toMap()
        val autoClipboardDevices = preferences.all.mapNotNull { (key, value) ->
            if (!key.startsWith(KEY_AUTO_CLIPBOARD_DEVICE_PREFIX) || value !is Boolean) return@mapNotNull null
            val deviceId = key.removePrefix(KEY_AUTO_CLIPBOARD_DEVICE_PREFIX)
            if (deviceId.isBlank()) null else deviceId to value
        }.toMap()
        return ContinoidSettingsState(
            deviceName = preferences.getString(KEY_DEVICE_NAME, null) ?: defaultDeviceName,
            globalFeatures = globals,
            deviceFeatures = perDevice,
            notificationApplications = notificationApplications,
            disabledNotificationPackages = preferences.getStringSet(KEY_DISABLED_NOTIFICATION_PACKAGES, emptySet()).orEmpty(),
            hiddenContentNotificationPackages = preferences.getStringSet(KEY_HIDDEN_CONTENT_NOTIFICATION_PACKAGES, emptySet()).orEmpty(),
            directCallsEnabled = preferences.getBoolean(KEY_DIRECT_CALLS_ENABLED, false),
            autoClipboardGlobal = preferences.getBoolean(KEY_AUTO_CLIPBOARD_GLOBAL, true),
            autoClipboardDevices = autoClipboardDevices,
            backgroundClipboardEnabled = preferences.getBoolean(KEY_BACKGROUND_CLIPBOARD, false),
            clipboardNotificationEnabled = preferences.getBoolean(KEY_CLIPBOARD_NOTIFICATION, false),
            clipboardFilesEnabled = preferences.getBoolean(KEY_CLIPBOARD_FILES, true),
            clipboardEagerLimit = preferences.getLong(KEY_CLIPBOARD_EAGER_LIMIT, ClipLimits.DEFAULT_EAGER_LIMIT)
                .takeIf { it in ClipLimits.EAGER_LIMIT_CHOICES } ?: ClipLimits.DEFAULT_EAGER_LIMIT,
            screenshotSendEnabled = preferences.getBoolean(KEY_SCREENSHOT_SEND, true),
            screenshotAutoSyncEnabled = preferences.getBoolean(KEY_SCREENSHOT_AUTO_SYNC, false),
            cameraMediaAutoSyncEnabled = preferences.getBoolean(KEY_CAMERA_MEDIA_AUTO_SYNC, false),
            keepWifiAwake = preferences.getBoolean(KEY_KEEP_WIFI_AWAKE, false),
            folderMode = DestinationMode.fromWire(preferences.getString(KEY_FOLDER_MODE, null)) ?: DestinationMode.SENDER_PICKS,
            folderConflict = ConflictPolicy.fromWire(preferences.getString(KEY_FOLDER_CONFLICT, null)) ?: ConflictPolicy.ASK,
            folderDefaultPlace = preferences.getString(KEY_FOLDER_DEFAULT_PLACE, null)?.takeIf(::isPlaceId) ?: DEFAULT_PLACE_ID,
            allowReplaceFromOtherDevices = preferences.getBoolean(KEY_FOLDER_ALLOW_REPLACE, false),
            folderIncludeHidden = preferences.getBoolean(KEY_FOLDER_INCLUDE_HIDDEN, false),
            folderIncludeSystem = preferences.getBoolean(KEY_FOLDER_INCLUDE_SYSTEM, false),
            allowBrowseFromOtherDevices = preferences.getBoolean(KEY_FILES_ALLOW_BROWSE, true),
            autoResumeFiles = preferences.getBoolean(KEY_FILES_AUTO_RESUME, true),
            recentFolderDestinations = decodeDestinations(preferences.getString(KEY_FOLDER_RECENT, null)),
            logging = loggingPolicyFrom { key, default -> preferences.getBoolean(key, default) },
            smartNotificationRouting = preferences.getBoolean(KEY_SMART_NOTIFICATIONS, true),
            preferredNotificationDeviceId = preferences.getString(KEY_PREFERRED_NOTIFICATION_DEVICE, null)?.takeIf { it.isNotBlank() && it.length <= 128 },
            focusShare = preferences.getBoolean(KEY_FOCUS_SHARE, false),
            focusFollow = preferences.getBoolean(KEY_FOCUS_FOLLOW, false),
            updatesRemoteStart = preferences.getBoolean(KEY_UPDATES_REMOTE_START, true),
            updatesAutoAll = if (preferences.contains(KEY_UPDATES_AUTO_ALL)) preferences.getBoolean(KEY_UPDATES_AUTO_ALL, false) else null,
            smsReplyAsSms = preferences.getBoolean(KEY_SMS_REPLY_AS_SMS, false),
            dialerAskFirst = preferences.getBoolean(KEY_DIALER_ASK_FIRST, false),
            connectAwayChoice = if (preferences.contains(KEY_CONNECT_AWAY)) preferences.getBoolean(KEY_CONNECT_AWAY, CONNECT_AWAY_DEFAULT) else null,
            emailCodesChoice = if (preferences.contains(KEY_EMAIL_CODES)) preferences.getBoolean(KEY_EMAIL_CODES, true) else null,

            callMediaPolicy = CallMediaPolicy(
                mode = CallMediaMode.entries.firstOrNull { it.key == preferences.getString(KEY_CALL_MEDIA_MODE, null) } ?: CallMediaMode.PAUSE_THEN_MUTE,
                restoration = CallMediaRestoration.entries.firstOrNull { it.key == preferences.getString(KEY_CALL_MEDIA_RESTORATION, null) } ?: CallMediaRestoration.RESTORE_AND_RESUME,
            ),
            shareAlwaysAsk = preferences.getBoolean("share.alwaysAsk", false),
            lastSharedMac = preferences.getString("share.lastMac", null),
        )
    }

    companion object {
        private const val KEY_DEVICE_NAME = "device_name"
        private const val KEY_NOTIFICATION_APPLICATION_PREFIX = "notification.application."
        private const val KEY_DISABLED_NOTIFICATION_PACKAGES = "notification.disabled_packages"
        private const val KEY_HIDDEN_CONTENT_NOTIFICATION_PACKAGES = "notification.hidden_content_packages"
        private const val KEY_DIRECT_CALLS_ENABLED = "calls.direct_enabled"
        private const val KEY_CALL_MEDIA_MODE = "calls.quiet.mode"
        private const val KEY_CALL_MEDIA_RESTORATION = "calls.quiet.restoration"
        internal const val KEY_AUTO_CLIPBOARD_GLOBAL = "clipboard.auto.global"
        private const val KEY_AUTO_CLIPBOARD_DEVICE_PREFIX = "clipboard.auto.device."
        private const val KEY_BACKGROUND_CLIPBOARD = "clipboard.background.enabled"
        private const val KEY_CLIPBOARD_NOTIFICATION = "clipboard.notification.enabled"
        internal const val KEY_CLIPBOARD_FILES = "clipboard.files.enabled"
        private const val KEY_CLIPBOARD_EAGER_LIMIT = "clipboard.files.eager_limit"
        private const val KEY_SCREENSHOT_SEND = "clipboard.screenshot.enabled"
        private const val KEY_SCREENSHOT_AUTO_SYNC = "clipboard.screenshot.auto_sync"
        private const val KEY_CAMERA_MEDIA_AUTO_SYNC = "files.camera_media.auto_sync"
        private const val KEY_KEEP_WIFI_AWAKE = "connection.keep_wifi_awake"
        internal const val KEY_FOLDER_MODE = "files.folder_destination"
        internal const val KEY_FOLDER_CONFLICT = "files.folder_conflict"
        private const val KEY_FOLDER_DEFAULT_PLACE = "files.folder_default_place"
        private const val KEY_FOLDER_ALLOW_REPLACE = "files.folder_allow_replace"
        // Same meaning and defaults as the Mac's `settings.folders.includeHidden` and `.includeSystem`.
        internal const val KEY_FOLDER_INCLUDE_HIDDEN = "files.folder_include_hidden"
        internal const val KEY_FOLDER_INCLUDE_SYSTEM = "files.folder_include_system"
        private const val KEY_FILES_ALLOW_BROWSE = "files.allow_browse"
        private const val KEY_FILES_AUTO_RESUME = "files.auto_resume"
        private const val KEY_FOLDER_RECENT = "files.folder_recent"
        private const val KEY_SMART_NOTIFICATIONS = "notifications.smart_routing"
        private const val KEY_PREFERRED_NOTIFICATION_DEVICE = "notifications.preferred_device"
        internal const val KEY_FOCUS_SHARE = "focus.share"
        internal const val KEY_FOCUS_FOLLOW = "focus.follow"
        private const val KEY_UPDATES_REMOTE_START = "updates.remote_start"
        internal const val KEY_SCREEN_ON_BY_SYNC = "screen.on_by_sync"
        private const val KEY_UPDATES_AUTO_ALL = "updates.auto_all"
        private const val KEY_SMS_REPLY_AS_SMS = "sms.reply_as_sms"
        private const val KEY_DIALER_ASK_FIRST = "dialer.ask_first"
        internal const val KEY_CONNECT_AWAY = "connect.away"
        internal const val KEY_EMAIL_CODES = "codes.email"
        private const val KEY_CONNECT_DEBUG_URL = "connect.debug.controlUrl"
        private const val KEY_CONNECT_DEBUG_RELAY_ONLY = "connect.debug.relayOnly"
    }
}

internal fun encodeDestinations(list: List<FolderDestination>): String =
    org.json.JSONArray().apply { list.forEach { put(it.toJson()) } }.toString()

internal fun decodeDestinations(json: String?): List<FolderDestination> = runCatching {
    val array = org.json.JSONArray(json ?: return emptyList())
    (0 until minOf(array.length(), 5)).mapNotNull { array.optJSONObject(it)?.let(FolderDestination::parse) }
}.getOrDefault(emptyList())

/** Preference keys of [LoggingPolicy], with their values. */
internal fun loggingPreferenceValues(policy: LoggingPolicy): Map<String, Boolean> = mapOf(
    "logging.connection" to policy.connection,
    "logging.calls" to policy.calls,
    "logging.calls.numbers" to policy.callNumbers,
    "logging.notifications" to policy.notifications,
    "logging.notifications.content" to policy.notificationContent,
    "logging.clipboard" to policy.clipboard,
    "logging.clipboard.previews" to policy.clipboardPreviews,
    "logging.files.names" to policy.fileNames,
    "logging.remote_control" to policy.remoteControl,
)

internal fun loggingPolicyFrom(read: (key: String, default: Boolean) -> Boolean): LoggingPolicy {
    val defaults = loggingPreferenceValues(LoggingPolicy())
    fun value(key: String) = read(key, defaults.getValue(key))
    return LoggingPolicy(
        connection = value("logging.connection"),
        calls = value("logging.calls"),
        callNumbers = value("logging.calls.numbers"),
        notifications = value("logging.notifications"),
        notificationContent = value("logging.notifications.content"),
        clipboard = value("logging.clipboard"),
        clipboardPreviews = value("logging.clipboard.previews"),
        fileNames = value("logging.files.names"),
        remoteControl = value("logging.remote_control"),
    )
}
