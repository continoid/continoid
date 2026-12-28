package dev.continoid.android.ui

import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.ui.unit.dp
import dev.continoid.android.ContinoidFeature
import dev.continoid.android.ContinoidSettings
import dev.continoid.android.incomingAlert
import dev.continoid.android.needsDeviceGrant
import dev.continoid.android.R
import dev.continoid.android.ui.motion.LocalMotion
import dev.continoid.android.ui.search.LocalSearchRoute
import dev.continoid.android.ui.search.LocalSearchScope
import dev.continoid.android.ui.search.LocalSettingsSearch
import dev.continoid.android.ui.search.settingsSearchHighlight
import dev.continoid.android.ui.theme.ContinoidTheme
import dev.continoid.android.ui.theme.ContinoidType

/*
 * Settings home lists the six categories. Each feature has a disclosure with its master
 * switch and related settings grouped beneath it.
 */

/** The Settings home's rows, top to bottom. The Mac's sidebar has the same groups ("Phone" there). */
enum class SettingsGroup(@StringRes val titleRes: Int, val icon: () -> ImageVector, val tint: Tint) {
    DEVICES(R.string.settings_group_devices, { ContinoidIcons.Devices }, Tint.BLUE),
    SHARING(R.string.settings_group_sharing, { ContinoidIcons.IosShare }, Tint.BLUE),
    PHONE(R.string.settings_group_phone, { ContinoidIcons.Notifications }, Tint.PURPLE),
    CONTROL(R.string.settings_group_control, { ContinoidIcons.AdsClick }, Tint.GREEN),
    PRIVACY(R.string.settings_group_privacy, { ContinoidIcons.Shield }, Tint.NEUTRAL),
    APP(R.string.settings_group_app, { ContinoidIcons.Settings }, Tint.NEUTRAL),
}

/** Every card on the group pages, in page order. Search uses [key] to open the feature. */
enum class SettingsCard(val group: SettingsGroup) {
    THIS_PHONE(SettingsGroup.DEVICES),
    PAIRED(SettingsGroup.DEVICES),
    PAIR(SettingsGroup.DEVICES),
    TAILSCALE(SettingsGroup.DEVICES),
    CLIPBOARD(SettingsGroup.SHARING),
    FILES(SettingsGroup.SHARING),
    LINKS(SettingsGroup.SHARING),
    CAMERA(SettingsGroup.SHARING),
    NOTIFICATIONS(SettingsGroup.PHONE),
    CODES(SettingsGroup.PHONE),
    FOCUS(SettingsGroup.PHONE),
    MESSAGES(SettingsGroup.PHONE),
    CALLS(SettingsGroup.PHONE),
    CALLS_WINDOW(SettingsGroup.PHONE),
    CALL_QUIET(SettingsGroup.PHONE),
    BATTERY(SettingsGroup.PHONE),
    FIND(SettingsGroup.PHONE),
    PING(SettingsGroup.PHONE),
    REMOTE(SettingsGroup.CONTROL),
    SHARE_SCREEN(SettingsGroup.CONTROL),
    PHONE_CONTROL(SettingsGroup.CONTROL),
    ACTIVITY(SettingsGroup.PRIVACY),
    PERMISSIONS(SettingsGroup.PRIVACY),
    LOGGING(SettingsGroup.PRIVACY),
    RESET(SettingsGroup.PRIVACY),
    UPDATES(SettingsGroup.APP),
    GENERAL(SettingsGroup.APP),
    SYNC(SettingsGroup.APP),
    ABOUT(SettingsGroup.APP),
    DEVELOPER(SettingsGroup.APP),
    ;

    val key: String get() = name.lowercase()
}

/** The card's name in breadcrumbs (its header, or its first row); null for a card that has neither. */
@get:StringRes
val SettingsCard.titleRes: Int?
    get() = when (this) {
        SettingsCard.THIS_PHONE -> R.string.settings_this_phone
        SettingsCard.PAIRED -> R.string.devices_paired
        SettingsCard.PAIR -> R.string.devices_pair_new
        SettingsCard.TAILSCALE -> R.string.tailscale_title
        SettingsCard.FIND -> R.string.feature_find
        SettingsCard.PING -> R.string.feature_ping
        SettingsCard.BATTERY -> R.string.feature_battery
        SettingsCard.CLIPBOARD -> R.string.feature_clipboard
        SettingsCard.FILES -> R.string.feature_files
        SettingsCard.LINKS -> R.string.feature_links
        SettingsCard.CAMERA -> R.string.feature_camera
        SettingsCard.NOTIFICATIONS -> R.string.settings_forwarding_title
        SettingsCard.CODES -> R.string.codes_title
        SettingsCard.FOCUS -> R.string.focus_section
        SettingsCard.MESSAGES -> R.string.feature_sms
        SettingsCard.CALLS -> R.string.feature_calls
        SettingsCard.CALLS_WINDOW -> R.string.dialer_title
        SettingsCard.CALL_QUIET -> R.string.call_quiet_title
        SettingsCard.REMOTE -> R.string.feature_remote_input
        SettingsCard.SHARE_SCREEN -> R.string.feature_screen
        SettingsCard.PHONE_CONTROL -> R.string.control_settings_title
        SettingsCard.ACTIVITY -> R.string.settings_activity
        SettingsCard.PERMISSIONS -> R.string.perm_page_title
        SettingsCard.RESET -> R.string.reset_title
        SettingsCard.LOGGING -> R.string.settings_logging
        SettingsCard.UPDATES -> R.string.settings_updates
        SettingsCard.GENERAL -> R.string.settings_general
        SettingsCard.SYNC -> R.string.settings_sync_title
        SettingsCard.ABOUT -> R.string.settings_about
        SettingsCard.DEVELOPER -> R.string.settings_developer
    }

fun cardTitle(context: android.content.Context, card: SettingsCard): String? = card.titleRes?.let(context::getString)

/**
 * The card that holds each per-device choice, and the title its chip answers to in search (the title the per-device
 * row had, so the registry's "device.<id>.<n>" entries keep pointing at it). [more] is true for a chip row inside
 * More options. Order and titles match SettingsSearchRegistry.devicePermissionRows.
 */
data class DeviceChoice(@StringRes val titleRes: Int, val features: List<ContinoidFeature>, val card: SettingsCard, val more: Boolean = false) {
    fun showsFor(deviceCount: Int): Boolean = deviceCount > 1

    /** The shared setting a device-page link opens when there is no device selector. */
    val sharedAnchorRes: Int get() = when (card) {
        SettingsCard.NOTIFICATIONS -> R.string.settings_forwarding_title
        SettingsCard.SYNC -> R.string.settings_sync_title
        else -> titleRes
    }
}

val DeviceChoices: List<DeviceChoice> = listOf(
    DeviceChoice(R.string.feature_clipboard, listOf(ContinoidFeature.CLIPBOARD), SettingsCard.CLIPBOARD),
    DeviceChoice(R.string.auto_clipboard_title, listOf(ContinoidFeature.CLIPBOARD), SettingsCard.CLIPBOARD, more = true),
    DeviceChoice(R.string.feature_files, listOf(ContinoidFeature.FILES), SettingsCard.FILES),
    DeviceChoice(R.string.feature_notifications, listOf(ContinoidFeature.NOTIFICATIONS), SettingsCard.NOTIFICATIONS),
    DeviceChoice(R.string.feature_sms, listOf(ContinoidFeature.SMS), SettingsCard.MESSAGES),
    DeviceChoice(R.string.feature_calls, listOf(ContinoidFeature.CALLS), SettingsCard.CALLS),
    DeviceChoice(R.string.feature_camera, listOf(ContinoidFeature.CAMERA), SettingsCard.CAMERA),
    DeviceChoice(R.string.call_quiet_title, listOf(ContinoidFeature.CALL_QUIET), SettingsCard.CALL_QUIET),
    DeviceChoice(R.string.dialer_title, listOf(ContinoidFeature.DIALER), SettingsCard.CALLS_WINDOW),
    DeviceChoice(R.string.feature_screen, listOf(ContinoidFeature.SCREEN), SettingsCard.SHARE_SCREEN),
    DeviceChoice(R.string.feature_find, listOf(ContinoidFeature.FIND_DEVICE), SettingsCard.FIND),
    DeviceChoice(R.string.feature_ping, listOf(ContinoidFeature.PING), SettingsCard.PING),
    DeviceChoice(R.string.feature_links, listOf(ContinoidFeature.LINKS), SettingsCard.LINKS),
    DeviceChoice(R.string.feature_battery, listOf(ContinoidFeature.BATTERY), SettingsCard.BATTERY),
    DeviceChoice(R.string.phone_quiet_title, listOf(ContinoidFeature.PHONE_QUIET), SettingsCard.FOCUS),
    DeviceChoice(R.string.devices_sync_title, emptyList(), SettingsCard.SYNC),
)

/**
 * A paired device (not an agent) as the cards' Devices rows see it: what each feature is set to for it (the same value
 * the device page's switches showed: ContinoidSettings.isEnabled), what it turned off on its side, its Automatic
 * clipboard and its settings sync.
 */
data class SettingsDevice(
    val id: String,
    val name: String,
    val on: Map<ContinoidFeature, Boolean> = emptyMap(),
    /** Features it has off on its side (only known while connected). */
    val remoteOff: Set<ContinoidFeature> = emptySet(),
    val autoClipboard: Boolean = true,
    val sync: Boolean = true,
    val syncOffRemote: Boolean = false,
)

/** A paired device for the chips, read from the stored settings exactly as the device page read its switches. */
fun settingsDevice(
    settings: dev.continoid.android.ContinoidSettings,
    id: String,
    name: String,
    /** Its own feature state while connected; null while not. */
    remoteFeatures: Map<ContinoidFeature, Boolean>?,
    sync: Boolean,
    syncOffRemote: Boolean,
): SettingsDevice = SettingsDevice(
    id = id,
    name = name,
    on = ContinoidFeature.entries.associateWith { settings.isEnabled(it, id) },
    remoteOff = remoteFeatures?.filterValues { !it }?.keys.orEmpty(),
    autoClipboard = settings.isAutoClipboardEnabled(id),
    sync = sync,
    syncOffRemote = syncOffRemote,
)

/** Apply a local header tap to the only paired device. Offline Macs still count, so
 * a connection change can never silently grant access to a different Mac. */
internal fun SettingsState.applySingleDeviceChoice(settings: ContinoidSettings, feature: ContinoidFeature, on: Boolean) {
    val id = devices.singleOrNull()?.id ?: return
    val prefs = settings.state.value
    if (feature.needsDeviceGrant && !on) {
        settings.setForDevice(id, feature, false)
    } else if (on && prefs.globalFeatures[feature] == true &&
        (feature.needsDeviceGrant || prefs.deviceFeatures[id]?.get(feature) == false)
    ) {
        settings.setForDevice(id, feature, true)
    }
}

/** What a feature chip writes: the device page's switch's write, for each feature behind it. */
fun setDeviceChoice(settings: dev.continoid.android.ContinoidSettings, deviceId: String, features: List<ContinoidFeature>, enabled: Boolean) {
    features.forEach { settings.setForDevice(deviceId, it, enabled) }
}

/** One chip in a Devices row. */
data class DeviceChip(val id: String, val name: String, val checked: Boolean, val enabled: Boolean, val onChange: (Boolean) -> Unit)

/** The chips for a per-device feature choice, exactly as the device page's switch read and wrote it. */
fun featureChips(state: SettingsState, features: List<ContinoidFeature>, set: (String, List<ContinoidFeature>, Boolean) -> Unit): List<DeviceChip> {
    val globallyOff = features.all { state.globalFeatures[it] == false }
    return state.devices.map { device ->
        val remotelyOff = features.all { !it.incomingAlert && it in device.remoteOff }
        val requiresGrant = features.any { it.needsDeviceGrant }
        val editable = !globallyOff && (requiresGrant || !remotelyOff)
        DeviceChip(
            device.id, device.name,
            checked = features.any { device.on[it] == true } && editable,
            enabled = editable,
        ) { set(device.id, features, it) }
    }
}

/**
 * Automatic clipboard for each device, as the device page's switch under Clipboard read and wrote it: usable only while
 * Clipboard is on for the device and Automatic clipboard is on.
 */
fun autoClipboardChips(state: SettingsState, set: (String, Boolean) -> Unit): List<DeviceChip> = state.devices.map { device ->
    val usable = state.autoClipboardEnabled && state.featureOn(ContinoidFeature.CLIPBOARD) &&
        device.on[ContinoidFeature.CLIPBOARD] == true && ContinoidFeature.CLIPBOARD !in device.remoteOff
    DeviceChip(device.id, device.name, checked = usable && device.autoClipboard, enabled = usable) { set(device.id, it) }
}

/** Sync settings with each device, as the device page's switch read and wrote it: only while sync is on. */
fun syncChips(state: SettingsState, set: (String, Boolean) -> Unit): List<DeviceChip> = state.devices.map { device ->
    val enabled = state.sync.switches.enabled
    DeviceChip(device.id, device.name, checked = device.sync && enabled, enabled = enabled) { set(device.id, it) }
}

/** "Off on Work MacBook": the devices that turned [features] off on their side. */
fun remotelyOffNames(state: SettingsState, features: List<ContinoidFeature>): List<String> =
    state.devices.filter { device -> features.isNotEmpty() && features.all { !it.incomingAlert && it in device.remoteOff } }.map { it.name }

/** Tests and screenshots: every feature drawn expanded (true) or collapsed (false); null in the app. */
val LocalCardsExpanded = staticCompositionLocalOf<Boolean?> { null }

/** The card (its key) a page was opened at, drawn expanded. */
val LocalOpenCard = staticCompositionLocalOf<String?> { null }

/** A card's header: feature name, summary and optional master switch. */
data class CardHeader(
    val title: String,
    val detail: String? = null,
    val switch: CardSwitch? = null,
)

data class CardSwitch(val checked: Boolean, val onChange: (Boolean) -> Unit, val enabled: Boolean = true, val synced: Boolean = false)

/**
 * A feature's summary and master switch stay visible. Its disclosure opens all related
 * settings, including device choices and advanced options, in one place.
 */
@Composable
fun FeatureCard(
    card: SettingsCard,
    header: CardHeader?,
    modifier: Modifier = Modifier,
    hasDetails: Boolean = true,
    rows: GroupScope.() -> Unit = {},
    more: (GroupScope.() -> Unit)? = null,
    footer: (@Composable ColumnScope.() -> Unit)? = null,
) {
    val host = LocalSettingsSearch.current
    val route = LocalSearchRoute.current
    val initiallyOpen = LocalOpenCard.current == card.key
    var expanded by rememberSaveable(card.key) { mutableStateOf(initiallyOpen) }
    val searchOpens = host?.pending?.let {
        it.routeKey == route && (it.expand == card.key || it.scope == card.key)
    } == true
    if (searchOpens && !expanded) SideEffect { expanded = true }
    val shown = hasDetails && (LocalCardsExpanded.current ?: (expanded || searchOpens))
    val title = header?.title ?: stringResource(requireNotNull(card.titleRes))
    Column(modifier) {
        RowGroup {
            row { shape ->
                CardDisclosureRow(shape, title, header, shown, onToggle = if (hasDetails) {
                    {
                        if (shown && searchOpens) host.pending?.let { host.finish(it.token) }
                        expanded = !shown
                    }
                } else null)
            }
        }
        if (shown) {
            RowGroup(Modifier.padding(start = 12.dp, top = 2.dp)) {
                rows()
                more?.invoke(this)
            }
            footer?.invoke(this)
        }
    }
}

@Composable
private fun CardDisclosureRow(
    shape: Shape,
    title: String,
    header: CardHeader?,
    expanded: Boolean,
    onToggle: (() -> Unit)?,
) {
    val colors = ContinoidTheme.colors
    val switch = header?.switch
    val motion = LocalMotion.current
    val rotation by animateFloatAsState(
        if (expanded) 90f else 0f,
        motion.spatial(motion.small),
        label = "settingsDisclosure",
    )
    val state = stringResource(if (expanded) R.string.settings_expanded else R.string.settings_collapsed)
    val detail = header?.detail?.takeIf { expanded || onToggle == null || switch == null } ?: switch?.let {
        stringResource(if (it.checked) R.string.settings_summary_on else R.string.settings_summary_off)
    }
    ListRow(
        shape = shape,
        title = title,
        detail = detail,
        icon = null,
        tint = Tint.NEUTRAL,
        modifier = if (onToggle != null) Modifier.semantics { stateDescription = state } else Modifier,
        onClick = onToggle,
        role = Role.Button.takeIf { onToggle != null },
        synced = switch?.synced == true,
        searchable = switch != null,
        containerColor = colors.surface2,
        leading = if (onToggle != null) {
            {
                Icon(
                    ContinoidIcons.ChevronRight, null,
                    tint = if (expanded) colors.primary else colors.onSurfaceVariant,
                    modifier = Modifier.size(24.dp).graphicsLayer { rotationZ = rotation },
                )
            }
        } else null,
    ) {
        if (switch != null) {
            ContinoidSwitch(
                checked = switch.checked,
                onCheckedChange = switch.onChange,
                enabled = switch.enabled,
                modifier = Modifier.semantics { contentDescription = title },
            )
        }
    }
}

/**
 * A card's Devices row: one chip per paired device, checked while the choice is on for it. [anchor] is the title each
 * chip answers to in search (inside its device's scope). [offOn] are the devices that turned it off on their side.
 */
fun GroupScope.deviceChips(
    @StringRes anchor: Int,
    chips: List<DeviceChip>,
    offOn: List<String> = emptyList(),
    @StringRes title: Int = R.string.settings_card_devices,
) {
    if (chips.isEmpty()) return
    row { shape ->
        val note = offOn.takeIf { it.isNotEmpty() }?.let { stringResource(R.string.permission_off_remote, it.joinToString(", ")) }
        DeviceChipsRow(shape, stringResource(title), stringResource(anchor), chips, note)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DeviceChipsRow(shape: Shape, title: String, anchor: String, chips: List<DeviceChip>, note: String?) {
    val colors = ContinoidTheme.colors
    Column(
        Modifier.fillMaxWidth().clip(shape).background(colors.surface1).padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 14.dp),
    ) {
        Text(title, style = ContinoidType.label, color = colors.onSurfaceVariant)
        if (note != null) Text(note, style = ContinoidType.itemBody, color = colors.scheme.tertiary, modifier = Modifier.padding(top = 1.dp))
        FlowRow(
            Modifier.padding(top = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            chips.forEach { chip ->
                CompositionLocalProvider(LocalSearchScope provides chip.id) { DeviceChipView(chip, anchor) }
            }
        }
    }
}

@Composable
private fun DeviceChipView(chip: DeviceChip, anchor: String) {
    val colors = ContinoidTheme.colors
    val shape = RoundedCornerShape(10.dp)
    val description = stringResource(R.string.settings_chip_description, chip.name, anchor)
    val content = when {
        !chip.enabled -> colors.onSurfaceVariant.copy(alpha = 0.6f)
        chip.checked -> colors.onTintBlue
        else -> colors.warn
    }
    val fill = when {
        !chip.enabled -> colors.surface1
        chip.checked -> colors.tintBlue
        else -> colors.warn.copy(alpha = 0.08f)
    }
    val access = if (chip.enabled) stringResource(if (chip.checked) R.string.perm_state_allowed else R.string.perm_state_not_allowed) else null
    Row(
        Modifier
            // Drawn 40 dp tall; the touch target is 48 dp.
            .minimumInteractiveComponentSize()
            .heightIn(min = 40.dp)
            .clip(shape)
            .background(fill)
            .then(if (chip.checked) Modifier else Modifier.border(1.dp, if (chip.enabled) colors.warn.copy(alpha = 0.5f) else colors.outlineVariant, shape))
            .settingsSearchHighlight(anchor, shape)
            .toggleable(value = chip.checked, enabled = chip.enabled, role = Role.Checkbox, onValueChange = chip.onChange)
            .semantics {
                contentDescription = description
                if (access != null) stateDescription = access
            }
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (chip.checked) {
            Icon(ContinoidIcons.Check, null, tint = content, modifier = Modifier.size(18.dp))
        } else {
            Box(Modifier.size(15.dp).border(1.5.dp, content, RoundedCornerShape(4.dp)))
        }
        // The chip's description already says the name; the label is not read a second time.
        Text(chip.name, style = ContinoidType.label, color = content, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.clearAndSetSemantics {})
    }
}
