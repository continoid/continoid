package dev.continoid.android.sync

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import dev.continoid.android.ContinoidFeature
import dev.continoid.android.ContinoidSettings
import dev.continoid.android.NotificationAccess
import dev.continoid.android.folders.ConflictPolicy
import dev.continoid.android.folders.DestinationMode
import dev.continoid.android.ui.UiPreferences

/** The feature switch behind each `feature.*` key. */
internal val SyncFeatureKeys: Map<SyncKey, ContinoidFeature> = mapOf(
    SyncKey.CLIPBOARD to ContinoidFeature.CLIPBOARD,
    SyncKey.FILES to ContinoidFeature.FILES,
    SyncKey.NOTIFICATIONS to ContinoidFeature.NOTIFICATIONS,
    SyncKey.BATTERY to ContinoidFeature.BATTERY,
    SyncKey.LINKS to ContinoidFeature.LINKS,
    SyncKey.CALLS to ContinoidFeature.CALLS,
    SyncKey.CAMERA to ContinoidFeature.CAMERA,
    SyncKey.SCREEN to ContinoidFeature.SCREEN,
    SyncKey.SMS to ContinoidFeature.SMS,
)

/** What only this phone can allow, per key. Read fresh each time; never synced. */
interface SyncPermissions {
    fun notificationAccess(): Boolean
    fun phoneCalls(): Boolean
    fun camera(): Boolean
    fun doNotDisturb(): Boolean
    /** Text messages: read and send SMS. */
    fun sms(): Boolean = true
}

class AndroidSyncPermissions(private val context: Context) : SyncPermissions {
    private fun granted(permission: String) = context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    override fun notificationAccess(): Boolean = NotificationAccess.isEnabled(context)

    // The same three the Permissions page counts as "Phone calls".
    override fun phoneCalls(): Boolean =
        listOf(Manifest.permission.CALL_PHONE, Manifest.permission.READ_PHONE_STATE, Manifest.permission.ANSWER_PHONE_CALLS).all(::granted)

    override fun camera(): Boolean = granted(Manifest.permission.CAMERA)

    override fun doNotDisturb(): Boolean = context.getSystemService(NotificationManager::class.java).isNotificationPolicyAccessGranted

    // The same two the Permissions page counts as "Text messages".
    override fun sms(): Boolean = granted(Manifest.permission.READ_SMS) && granted(Manifest.permission.SEND_SMS)
}

/**
 * The phone's settings behind the sync keys. Mac-owned settings have no local binding: they are stored and relayed so two
 * Macs share it. `updates.auto_all` is Update all devices automatically: it follows the release channel
 * ([autoUpdateDefault]) until the person, or a synced value, chooses; `connect.away` is off and `codes.email` is on until then. Messages' pinned, muted, archived and read state is
 * per Mac and never syncs. Per-device overrides, grants, paths and the file access guards are not here, so they never
 * sync.
 */
fun phoneSyncedSettings(
    settings: ContinoidSettings,
    ui: UiPreferences,
    permissions: SyncPermissions,
    autoUpdateDefault: () -> Boolean = { false },
): Map<SyncKey, SyncedSetting> {
    val state = { settings.state.value }
    fun switch(key: String, get: () -> Boolean, set: (Boolean) -> Unit, waiting: () -> Boolean = { false }, stored: () -> Boolean) = object : SyncedSetting {
        override fun read(): Any = get()
        override fun write(value: Any) { if (value is Boolean) set(value) }
        override fun stored(): Boolean = stored.invoke()
        override fun waitingForPermission(): Boolean = get() && waiting()
        override fun toString(): String = key
    }
    val result = LinkedHashMap<SyncKey, SyncedSetting>()
    result[SyncKey.FOLDER_DESTINATION] = object : SyncedSetting {
        override fun read(): Any = state().folderMode.wire
        override fun write(value: Any) { DestinationMode.fromWire(value as? String)?.let(settings::setFolderMode) }
        override fun stored(): Boolean = settings.hasStored(ContinoidSettings.KEY_FOLDER_MODE)
    }
    result[SyncKey.FOLDER_CONFLICT] = object : SyncedSetting {
        override fun read(): Any = state().folderConflict.wire
        override fun write(value: Any) { ConflictPolicy.fromWire(value as? String)?.let(settings::setFolderConflict) }
        override fun stored(): Boolean = settings.hasStored(ContinoidSettings.KEY_FOLDER_CONFLICT)
    }
    result[SyncKey.ACTIVITY_PREVIEWS] = switch(
        "previews", { ui.showPreviews.value }, ui::setShowPreviews, stored = { ui.hasStored(UiPreferences.KEY_SHOW_PREVIEWS) },
    )
    result[SyncKey.REDUCE_MOTION] = switch(
        "reduce_motion", { ui.reduceMotion.value }, ui::setReduceMotion, stored = { ui.hasStored(UiPreferences.KEY_REDUCE_MOTION) },
    )
    result[SyncKey.FOLDER_INCLUDE_HIDDEN] = switch(
        "folder_include_hidden", { state().folderIncludeHidden }, settings::setFolderIncludeHidden,
        stored = { settings.hasStored(ContinoidSettings.KEY_FOLDER_INCLUDE_HIDDEN) },
    )
    result[SyncKey.FOLDER_INCLUDE_SYSTEM] = switch(
        "folder_include_system", { state().folderIncludeSystem }, settings::setFolderIncludeSystem,
        stored = { settings.hasStored(ContinoidSettings.KEY_FOLDER_INCLUDE_SYSTEM) },
    )
    SyncFeatureKeys.forEach { (key, feature) ->
        val waiting: () -> Boolean = when (key) {
            SyncKey.NOTIFICATIONS -> { { !permissions.notificationAccess() } }
            SyncKey.CALLS -> { { !permissions.phoneCalls() } }
            SyncKey.CAMERA -> { { !permissions.camera() } }
            SyncKey.SMS -> { { !permissions.sms() } }
            else -> { { false } }
        }
        result[key] = switch(
            key.token, { state().globalFeatures[feature] != false }, { settings.setGlobalFromSync(feature, it) }, waiting,
            stored = { settings.hasStored("global.${feature.key}") },
        )
    }
    result[SyncKey.AUTO_CLIPBOARD] = switch(
        "auto_clipboard", { state().autoClipboardGlobal }, settings::setAutoClipboardGlobal,
        stored = { settings.hasStored(ContinoidSettings.KEY_AUTO_CLIPBOARD_GLOBAL) },
    )
    result[SyncKey.CLIPBOARD_FILES] = switch(
        "clipboard_files", { state().clipboardFilesEnabled }, settings::setClipboardFilesEnabled,
        stored = { settings.hasStored(ContinoidSettings.KEY_CLIPBOARD_FILES) },
    )
    result[SyncKey.FOCUS_SHARE] = switch(
        "focus_share", { state().focusShare }, settings::setFocusShare, stored = { settings.hasStored(ContinoidSettings.KEY_FOCUS_SHARE) },
    )
    // Off while nobody chose (an unset default is not a choice: never sent, never shown as different).
    result[SyncKey.CONNECT_AWAY] = object : SyncedSetting {
        override fun read(): Any = state().connectAway
        override fun write(value: Any) { if (value is Boolean) settings.setConnectAway(value) }
        override fun stored(): Boolean = state().connectAwayChoice != null
        override fun followsDefault(): Boolean = state().connectAwayChoice == null
        override fun toString(): String = "connect_away"
    }
    // Also read codes in email: on while nobody chose, and that default is never sent as a choice.
    result[SyncKey.EMAIL_CODES] = object : SyncedSetting {
        override fun read(): Any = state().emailCodes
        override fun write(value: Any) { if (value is Boolean) settings.setEmailCodes(value) }
        override fun stored(): Boolean = state().emailCodesChoice != null
        override fun followsDefault(): Boolean = state().emailCodesChoice == null
        override fun toString(): String = "codes_email"
    }
    result[SyncKey.FOCUS_FOLLOW] = switch(
        "focus_follow", { state().focusFollow }, settings::setFocusFollow, { !permissions.doNotDisturb() },
        stored = { settings.hasStored(ContinoidSettings.KEY_FOCUS_FOLLOW) },
    )
    result[SyncKey.AUTO_UPDATE_ALL] = object : SyncedSetting {
        override fun read(): Any = state().updatesAutoAll ?: autoUpdateDefault()
        override fun write(value: Any) { if (value is Boolean) settings.setUpdatesAutoAll(value) }
        override fun stored(): Boolean = state().updatesAutoAll != null
        override fun followsDefault(): Boolean = state().updatesAutoAll == null
        override fun toString(): String = "auto_update_all"
    }
    return result
}
