package dev.continoid.android.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.continoid.android.ContinoidFeature
import dev.continoid.android.R
import dev.continoid.android.RemoteBatteryStatus
import dev.continoid.android.activity.ActivityItem
import dev.continoid.android.ui.motion.LocalMotion
import dev.continoid.android.ui.motion.SpringTabIndicator
import dev.continoid.android.ui.motion.tabContentTransform
import dev.continoid.android.ui.search.settingsSearchScroll
import dev.continoid.android.ui.theme.ContinoidTheme
import dev.continoid.android.ui.theme.ContinoidType
import dev.continoid.android.ui.theme.ScreenBackdrop
import java.util.TimeZone

/** One per-device permission row. */
data class PermissionRow(
    val features: List<ContinoidFeature>,
    val checked: Boolean,
    /** Off for every device in Settings: the switch is shown off and disabled. */
    val globallyOff: Boolean,
    /** Turned off on the other device. */
    val remotelyOff: Boolean,
)

data class DeviceState(
    val ring: DeviceRing,
    val battery: RemoteBatteryStatus?,
    val connected: Boolean,
    /** Features usable with this device right now (on both sides and connected). */
    val available: Set<ContinoidFeature>,
    val ringing: Boolean,
    val permissions: List<PermissionRow>,
    val notificationAccess: Boolean,
    val notificationAppsEnabled: Int,
    /** Automatic clipboard for this device (global and per-device both on). */
    val autoClipboard: Boolean,
    /** The global Automatic clipboard switch is on, so the per-device one is worth showing. */
    val autoClipboardGlobalOn: Boolean,
    val activity: List<ActivityItem>,
    val live: List<LiveCard>,
    val now: Long,
    /** What this Mac lets the phone run, while Mac actions is available with it; null hides the card. */
    val macActions: dev.continoid.android.actions.MacActionCatalog? = null,
    /** Mac action identifiers waiting for the Mac's answer. */
    val runningActions: Set<String> = emptySet(),
    /** The Connection tab. */
    val health: dev.continoid.android.health.DeviceHealth? = null,
    /** Screen sharing with this Mac, while it is asked for, starting or running; null otherwise. */
    val screen: dev.continoid.android.screen.ScreenShareState? = null,
    /** Settings sync with this device; null hides the row. */
    val sync: DeviceSyncState? = null,
    val extendedDisplayAvailable: Boolean = false,
    val canAttach: Boolean = ContinoidFeature.FILES in available,
)

/** "Sync settings with this device": this side's switch, the global switch, and the other side's. */
data class DeviceSyncState(val on: Boolean, val globalOn: Boolean, val offRemote: Boolean)

class DeviceActions(
    val back: () -> Unit = {},
    val forget: () -> Unit = {},
    /** Disconnects this Mac until the user connects again. */
    val disconnect: () -> Unit = {},
    /** Connects again to a Mac the user disconnected. */
    val connect: () -> Unit = {},
    val sendFile: () -> Unit = {},
    val sendLink: () -> Unit = {},
    val ping: () -> Unit = {},
    val find: () -> Unit = {},
    val stopFind: () -> Unit = {},
    val setPermission: (List<ContinoidFeature>, Boolean) -> Unit = { _, _ -> },
    val setAutoClipboard: (Boolean) -> Unit = {},
    val notificationAccess: () -> Unit = {},
    val sendClipboard: () -> Unit = {},
    val sendText: (String) -> Unit = {},
    /** Opens the touchpad and presentation remote for this Mac. */
    val remoteControl: () -> Unit = {},
    /** Opens this Mac's screen on the phone (Mac screen to phone). */
    val seeScreen: () -> Unit = {},
    val extendScreen: () -> Unit = {},
    /** Opens Android's consent dialog to share this phone's screen with this Mac. */
    val shareScreen: () -> Unit = {},
    val stopScreen: () -> Unit = {},
    /** Runs one Mac action; the value only for volume_set. */
    val runMacAction: (String, Int?) -> Unit = { _, _ -> },
    val setSync: (Boolean) -> Unit = {},
    /** Opens the Settings card that holds one of this device's choices, at its chip. */
    val openChoice: (DeviceChoice) -> Unit = {},
    val live: LiveActions = LiveActions(),
)

enum class DeviceTab { ACTIVITY, PERMISSIONS, CONNECTION }

/** Only offer tabs that have content, including when a device disconnects mid-session. */
internal fun DeviceState.visibleTabs() = buildList {
    add(DeviceTab.ACTIVITY)
    if (sync != null || permissions.any { row -> DeviceChoices.any { !it.more && it.features == row.features } }) {
        add(DeviceTab.PERMISSIONS)
    }
    if (health != null) add(DeviceTab.CONNECTION)
}

@Composable
fun DeviceScreen(
    state: DeviceState,
    actions: DeviceActions,
    snackbar: SnackbarHostState,
    deviceName: (ActivityItem) -> String,
    initialTab: DeviceTab = DeviceTab.ACTIVITY,
) {
    var draft by rememberSaveable(state.ring.key) { mutableStateOf("") }
    val tabs = state.visibleTabs()
    var selected by rememberSaveable { mutableStateOf(initialTab) }
    val tab = selected.takeIf { it in tabs } ?: DeviceTab.ACTIVITY
    val motion = LocalMotion.current
    val compact = LocalConfiguration.current.screenHeightDp < 520
    ScreenBackdrop {
        Column(Modifier.fillMaxSize().navigationBarsPadding().imePadding()) {
            PageBar(title = if (compact) state.ring.name else null, onBack = actions.back) {
                DeviceMenu(state.ring, state.connected, actions.connect, actions.disconnect, actions.forget)
            }
            if (!compact) DeviceHeader(state)
            if (tabs.size > 1) DeviceTabs(tabs, tab, onTab = { selected = it })
            AnimatedContent(
                targetState = tab,
                transitionSpec = { motion.tabContentTransform(forward = targetState.ordinal > initialState.ordinal) },
                label = "deviceTab",
                modifier = Modifier.weight(1f),
            ) { shown ->
                val padding = PaddingValues(bottom = 24.dp)
                when (shown) {
                    DeviceTab.ACTIVITY -> {
                        val rows = remember(state.activity, state.ring.deviceId, state.now) {
                            streamRows(state.activity, StreamFilter.ALL, state.ring.deviceId ?: "", state.now, TimeZone.getDefault())
                        }
                        StreamList(
                            rows = rows, live = state.live, liveActions = actions.live, deviceName = deviceName,
                            now = state.now, state = rememberLazyListState(), contentPadding = padding,
                            leading = {
                                if (compact) item(key = "header") { DeviceHeader(state) }
                                item(key = "actions") { DeviceControls(state, actions) }
                            },
                            empty = { StreamEmpty(stringResource(R.string.device_activity_empty_title), stringResource(R.string.device_activity_empty_body, state.ring.name)) },
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    DeviceTab.PERMISSIONS -> PermissionsList(state, actions, padding)
                    DeviceTab.CONNECTION -> state.health?.let { ConnectionHealthList(it, state.ring.name, padding) }
                }
            }
            SnackbarHost(snackbar, Modifier.padding(horizontal = 16.dp))
            if (tab == DeviceTab.ACTIVITY && ContinoidFeature.CLIPBOARD in state.available) {
                Box(Modifier.padding(vertical = 8.dp)) {
                    DeviceComposer(draft, { draft = it }, actions.sendText)
                }
            }
        }
    }
}

@Composable
private fun DeviceControls(state: DeviceState, actions: DeviceActions) {
    Column {
        QuickActionGroup(state, actions)
        val remote = ContinoidFeature.REMOTE_INPUT in state.available
        val view = ContinoidFeature.SCREEN_CONTROL in state.available
        val share = ContinoidFeature.SCREEN in state.available || state.screen?.active == true
        if (remote || view || share) {
            SectionLabel(stringResource(R.string.device_controls), Modifier.padding(top = 20.dp))
            if (remote) RemoteControlEntry(actions.remoteControl, Modifier.padding(top = 8.dp))
            if (view) MacScreenEntry(state.ring.name, actions.seeScreen, Modifier.padding(top = 8.dp))
            if (view && state.extendedDisplayAvailable && LocalConfiguration.current.smallestScreenWidthDp >= 600) {
                MacScreenEntry(state.ring.name, actions.extendScreen, Modifier.padding(top = 8.dp), extended = true)
            }
            if (share) ScreenShareEntry(state, actions, Modifier.padding(top = 8.dp))
        }
        state.macActions?.takeIf { ContinoidFeature.MAC_ACTIONS in state.available }?.let { catalog ->
            MacActionsCard(catalog, state.ring.name, state.runningActions, actions.runMacAction, Modifier.padding(top = 12.dp))
        }
    }
}

/** Forget opens a confirmation. Only use an overflow menu when there is a second action. */
@Composable
internal fun DeviceMenu(ring: DeviceRing, connected: Boolean, connect: () -> Unit, disconnect: () -> Unit, forget: () -> Unit) {
    val reconnect = ring.reconnect?.disconnectedByUser == true
    val canConnect = connected || reconnect
    val forgetLabel = stringResource(R.string.device_forget, ring.name)
    val connectionLabel = stringResource(if (connected) R.string.device_disconnect else R.string.device_connect, ring.name)
    val connectionIcon = if (connected) ContinoidIcons.PowerSettingsNew else ContinoidIcons.Link
    val connectionAction = if (connected) disconnect else connect
    when {
        ring.trusted && canConnect -> {
            var menu by remember { mutableStateOf(false) }
            Box {
                BarIconButton(ContinoidIcons.MoreVert, stringResource(R.string.device_more), { menu = true })
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(
                        text = { Text(connectionLabel) },
                        leadingIcon = { Icon(connectionIcon, null) },
                        onClick = { menu = false; connectionAction() },
                    )
                    DropdownMenuItem(
                        text = { Text(forgetLabel, color = ContinoidTheme.colors.warn) },
                        leadingIcon = { Icon(ContinoidIcons.Delete, null, tint = ContinoidTheme.colors.warn) },
                        onClick = { menu = false; forget() },
                    )
                }
            }
        }
        ring.trusted -> BarIconButton(ContinoidIcons.Delete, forgetLabel, forget)
        canConnect -> BarIconButton(connectionIcon, connectionLabel, connectionAction)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DeviceHeader(state: DeviceState) {
    val colors = ContinoidTheme.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = 80.dp).padding(horizontal = 20.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        DeviceGlyph(state.ring.state.style(), deviceIcon(state.ring.platform), 64.dp)
        Column(Modifier.weight(1f)) {
            Text(
                state.ring.name,
                style = ContinoidType.deviceName,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.semantics { heading() },
            )
            FlowRow(
                Modifier.padding(top = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                RoutePill(state.ring.state, ringStatusLabel(state.ring), state.ring.route)
                state.battery?.let { battery ->
                    val description = stringResource(
                        if (battery.isCharging) R.string.device_battery_charging else R.string.device_battery,
                        battery.level,
                    )
                    Row(
                        Modifier.semantics(mergeDescendants = true) { contentDescription = description },
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Icon(
                            if (battery.isCharging) ContinoidIcons.BatteryChargingFull else ContinoidIcons.Battery5Bar,
                            null,
                            tint = colors.onSurfaceVariant,
                            modifier = Modifier.size(16.dp),
                        )
                        Text(
                            java.text.NumberFormat.getPercentInstance(LocalConfiguration.current.locales[0]).format(battery.level / 100.0),
                            style = ContinoidType.itemBody, color = colors.onSurfaceVariant, modifier = Modifier.clearAndSetSemantics {},
                        )
                    }
                }
            }
        }
    }
}

/** Keep sharing separate from actions that make the other device ring. */
@Composable
private fun QuickActionGroup(state: DeviceState, actions: DeviceActions) {
    val colors = ContinoidTheme.colors
    data class Action(val label: Int, val icon: ImageVector, val onClick: () -> Unit)
    val sharing = buildList {
        if (ContinoidFeature.CLIPBOARD in state.available) add(Action(R.string.composer_send_clipboard, ContinoidIcons.ContentPaste, actions.sendClipboard))
        if (state.canAttach) add(Action(R.string.home_send_files, ContinoidIcons.AttachFile, actions.sendFile))
        if (ContinoidFeature.LINKS in state.available) add(Action(R.string.home_send_link, ContinoidIcons.Link, actions.sendLink))
    }
    val locating = buildList {
        if (ContinoidFeature.PING in state.available) add(Action(R.string.action_ping, ContinoidIcons.Sensors, actions.ping))
        if (state.ringing) add(Action(R.string.action_stop, ContinoidIcons.Close, actions.stopFind))
        else if (ContinoidFeature.FIND_DEVICE in state.available) add(Action(R.string.action_find, ContinoidIcons.MyLocation, actions.find))
    }
    val large = largeText()
    val lines = sharing.chunked(if (large) 1 else 3) + locating.chunked(if (large) 1 else 2)
    if (lines.isEmpty()) return
    SectionLabel(stringResource(R.string.device_actions), Modifier.padding(top = 16.dp, bottom = 8.dp))
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        lines.forEach { line ->
            Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                line.forEach { item ->
                    val label = stringResource(item.label)
                    val button = Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(16.dp))
                    val isSharing = item in sharing
                    val background = if (isSharing) colors.scheme.secondaryContainer else colors.surface2
                    val iconColor = if (isSharing) colors.scheme.onSecondaryContainer else colors.primary
                    val labelColor = if (isSharing) colors.scheme.onSecondaryContainer else colors.onSurface
                    if (!isSharing || line.size == 1) {
                        Row(
                            button.heightIn(min = 48.dp).background(background)
                                .clickable(role = Role.Button, onClick = item.onClick).padding(8.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(item.icon, null, tint = iconColor, modifier = Modifier.size(20.dp))
                            Text(label, style = ContinoidType.label, color = labelColor, textAlign = TextAlign.Center)
                        }
                    } else {
                        Column(
                            button.heightIn(min = 80.dp).background(background)
                                .clickable(role = Role.Button, onClick = item.onClick).padding(vertical = 14.dp, horizontal = 4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Icon(item.icon, null, tint = iconColor, modifier = Modifier.size(22.dp))
                            Text(label, style = ContinoidType.label, color = labelColor, textAlign = TextAlign.Center)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun RemoteControlEntry(onClick: () -> Unit, modifier: Modifier = Modifier) {
    Box(modifier.padding(horizontal = 16.dp)) {
        ListRow(
            shape = RoundedCornerShape(24.dp),
            title = stringResource(R.string.remote_entry_title),
            detail = stringResource(R.string.remote_entry_detail),
            icon = ContinoidIcons.Mouse,
            tint = Tint.BLUE,
            compact = true,
            onClick = onClick,
            role = Role.Button,
            searchable = false,
        ) { Icon(ContinoidIcons.ChevronRight, null, tint = ContinoidTheme.colors.onSurfaceVariant) }
    }
}

/** See screen: this Mac's screen on the phone, in its own viewer. */
@Composable
private fun MacScreenEntry(macName: String, onClick: () -> Unit, modifier: Modifier = Modifier, extended: Boolean = false) {
    Box(modifier.padding(horizontal = 16.dp)) {
        ListRow(
            shape = RoundedCornerShape(24.dp),
            title = stringResource(if (extended) R.string.display_extend_title else R.string.display_entry_title),
            detail = stringResource(if (extended) R.string.display_extend_detail else R.string.display_entry_detail, macName),
            icon = ContinoidIcons.DesktopMac,
            tint = Tint.BLUE,
            compact = true,
            onClick = onClick,
            role = Role.Button,
            searchable = false,
        ) { Icon(ContinoidIcons.ChevronRight, null, tint = ContinoidTheme.colors.onSurfaceVariant) }
    }
}

/** Share screen, or the running share with its Stop: Android asks for consent each time. */
@Composable
private fun ScreenShareEntry(state: DeviceState, actions: DeviceActions, modifier: Modifier = Modifier) {
    val screen = state.screen?.takeIf { it.active }
    val colors = ContinoidTheme.colors
    Box(modifier.padding(horizontal = 16.dp)) {
        if (screen == null) {
            ListRow(
                shape = RoundedCornerShape(24.dp),
                title = stringResource(R.string.screen_entry_title),
                detail = stringResource(R.string.screen_entry_detail, state.ring.name),
                icon = ContinoidIcons.ScreenShare,
                tint = Tint.PURPLE,
                compact = true,
                onClick = actions.shareScreen,
                role = Role.Button,
                searchable = false,
            ) { Icon(ContinoidIcons.OpenInNew, null, tint = colors.onSurfaceVariant) }
        } else {
            val stats = screen.stats
            val detail = when {
                screen.phase != dev.continoid.android.screen.ScreenShareState.Phase.SHARING -> stringResource(R.string.screen_entry_starting, state.ring.name)
                stats != null -> stringResource(R.string.screen_entry_sharing, state.ring.name) + "\n" +
                    stringResource(R.string.screen_entry_stats, stats.latencyMs.toInt(), screenBitrateText(LocalContext.current, stats.sentBitrate), stats.fps)
                else -> stringResource(R.string.screen_entry_sharing, state.ring.name)
            }
            ListRow(
                shape = RoundedCornerShape(24.dp),
                title = stringResource(R.string.screen_entry_stop),
                detail = detail,
                icon = ContinoidIcons.StopCircle,
                tint = Tint.PURPLE,
                compact = true,
                onClick = actions.stopScreen,
                role = Role.Button,
                searchable = false,
            ) { Icon(ContinoidIcons.Close, null, tint = colors.onSurfaceVariant) }
        }
    }
}

/** 2.1 Mb/s, 850 kb/s (2,1 Мбит/с in Russian): the phone's language and decimal mark. */
internal fun screenBitrateText(context: android.content.Context, bitsPerSecond: Long): String =
    if (bitsPerSecond >= 1_000_000) {
        val number = java.text.NumberFormat.getNumberInstance(context.resources.configuration.locales[0]).apply { maximumFractionDigits = 1; minimumFractionDigits = 1 }
        context.getString(R.string.screen_bitrate_mbps, number.format(bitsPerSecond / 1_000_000.0))
    } else {
        context.getString(R.string.screen_bitrate_kbps, (bitsPerSecond / 1000).toInt())
    }

@Composable
private fun DeviceTabs(tabs: List<DeviceTab>, tab: DeviceTab, onTab: (DeviceTab) -> Unit, modifier: Modifier = Modifier) {
    val colors = ContinoidTheme.colors
    // 48 dp, taller when large text wraps a label.
    Box(modifier.fillMaxWidth().height(IntrinsicSize.Min).heightIn(min = 48.dp)) {
        Row(Modifier.fillMaxSize().padding(horizontal = 8.dp)) {
            tabs.forEach { entry ->
                val selected = entry == tab
                Box(
                    Modifier.weight(1f).fillMaxSize().selectable(selected = selected, role = Role.Tab) { onTab(entry) },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        stringResource(
                            when (entry) {
                                DeviceTab.ACTIVITY -> R.string.device_overview
                                DeviceTab.PERMISSIONS -> R.string.device_tab_permissions
                                DeviceTab.CONNECTION -> R.string.device_tab_connection
                            },
                        ),
                        // Large text in a narrow tab: break long words with a hyphen.
                        style = ContinoidType.label.copy(hyphens = Hyphens.Auto),
                        color = if (selected) colors.onSurface else colors.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 12.dp),
                    )
                }
            }
        }
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(1.dp).background(colors.outlineVariant))
        SpringTabIndicator(
            selected = tabs.indexOf(tab),
            count = tabs.size,
            color = colors.primary,
            modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(horizontal = 8.dp),
        )
    }
}

/**
 * What this phone shares with the device, one row per choice. Each choice lives in its feature's card in Settings
 * (the Devices chips, since 26 Nov 2026), so a row opens that card at this device's chip.
 */
@Composable
private fun PermissionsList(state: DeviceState, actions: DeviceActions, contentPadding: PaddingValues) {
    val listState = androidx.compose.foundation.lazy.rememberLazyListState()
    LazyColumn(
        Modifier.fillMaxSize().settingsSearchScroll(listState),
        state = listState,
        contentPadding = contentPadding,
    ) {
        item(key = "intro") {
            Note(stringResource(R.string.device_permissions_intro, state.ring.name), Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp))
        }
        val choices = state.permissions.mapNotNull { permission ->
            DeviceChoices.firstOrNull { it.features == permission.features && !it.more }?.let { it to permission }
        }.groupBy { (choice, _) -> choice.card.group }
        SettingsGroup.entries.forEach { group ->
            val rows = choices[group].orEmpty().sortedBy { (choice, _) -> choice.card.ordinal }
            val sync = state.sync.takeIf { group == SettingsGroup.APP }
            if (rows.isEmpty() && sync == null) return@forEach
            item(key = group.name) {
                SectionLabel(stringResource(group.titleRes), Modifier.padding(top = 20.dp, bottom = 8.dp))
                RowGroup {
                    rows.forEach { (choice, permission) ->
                        val feature = permission.features.first()
                        row { shape ->
                            val (icon, tint) = permissionVisual(feature)
                            val on = permission.checked && !permission.globallyOff && !permission.remotelyOff
                            val needsAccess = feature == ContinoidFeature.NOTIFICATIONS && !state.notificationAccess && on
                            val detail = when {
                                permission.globallyOff -> stringResource(R.string.permission_off_everywhere)
                                permission.remotelyOff -> stringResource(R.string.permission_off_remote, state.ring.name)
                                needsAccess -> stringResource(R.string.permission_needs_notification_access)
                                on -> stringResource(R.string.settings_summary_on)
                                else -> stringResource(R.string.settings_summary_off)
                            }
                            ListRow(
                                shape = shape,
                                title = permissionTitle(feature),
                                detail = detail,
                                icon = icon,
                                tint = if (on) tint else Tint.NEUTRAL,
                                compact = true,
                                detailWarning = permission.remotelyOff || permission.globallyOff || needsAccess,
                                onClick = if (needsAccess) actions.notificationAccess else ({ actions.openChoice(choice) }),
                                onClickLabel = stringResource(if (needsAccess) R.string.action_allow else R.string.device_permissions_change),
                                // A way to the setting's one home, not a setting: search offers the chip instead.
                                searchable = false,
                            ) {
                                if (needsAccess) Text(stringResource(R.string.action_allow), color = ContinoidTheme.colors.primary)
                                else Chevron()
                            }
                        }
                    }
                    if (sync != null) {
                        row { shape ->
                            val shown = sync.on && sync.globalOn && !sync.offRemote
                            ListRow(
                                shape = shape,
                                title = stringResource(R.string.devices_sync_title),
                                detail = when {
                                    !sync.globalOn -> stringResource(R.string.permission_off_everywhere)
                                    sync.on && sync.offRemote -> stringResource(R.string.permission_off_remote, state.ring.name)
                                    shown -> stringResource(R.string.settings_summary_on)
                                    else -> stringResource(R.string.settings_summary_off)
                                },
                                icon = ContinoidIcons.Sync,
                                tint = if (shown) Tint.BLUE else Tint.NEUTRAL,
                                compact = true,
                                detailWarning = !sync.globalOn || (sync.on && sync.offRemote),
                                onClick = { actions.openChoice(DeviceChoices.first { it.card == SettingsCard.SYNC }) },
                                onClickLabel = stringResource(R.string.device_permissions_change),
                                searchable = false,
                            ) { Icon(ContinoidIcons.ChevronRight, null, tint = ContinoidTheme.colors.onSurfaceVariant) }
                        }
                    }
                }
            }
        }
    }
}

fun permissionVisual(feature: ContinoidFeature): Pair<ImageVector, Tint> = when (feature) {
    ContinoidFeature.CLIPBOARD -> ContinoidIcons.ContentPaste to Tint.BLUE
    ContinoidFeature.FILES -> ContinoidIcons.Folder to Tint.GREEN
    ContinoidFeature.NOTIFICATIONS -> ContinoidIcons.Notifications to Tint.PURPLE
    ContinoidFeature.CALLS -> ContinoidIcons.Call to Tint.GREEN
    ContinoidFeature.MEDIA -> ContinoidIcons.MusicNote to Tint.BLUE
    ContinoidFeature.FIND_DEVICE, ContinoidFeature.PING -> ContinoidIcons.Sensors to Tint.BLUE
    ContinoidFeature.LINKS -> ContinoidIcons.Link to Tint.BLUE
    ContinoidFeature.BATTERY -> ContinoidIcons.Battery5Bar to Tint.GREEN
    ContinoidFeature.REMOTE_INPUT -> ContinoidIcons.Mouse to Tint.PURPLE
    ContinoidFeature.MAC_ACTIONS -> ContinoidIcons.Lock to Tint.PURPLE
    ContinoidFeature.CAMERA -> ContinoidIcons.PhotoCamera to Tint.GREEN
    ContinoidFeature.SCREEN -> ContinoidIcons.ScreenShare to Tint.PURPLE
    ContinoidFeature.SMS -> ContinoidIcons.Sms to Tint.GREEN
    ContinoidFeature.CALL_QUIET -> ContinoidIcons.MusicNote to Tint.BLUE
    ContinoidFeature.DIALER -> ContinoidIcons.Call to Tint.GREEN
    ContinoidFeature.SCREEN_CONTROL -> ContinoidIcons.DesktopMac to Tint.BLUE
    ContinoidFeature.PHONE_QUIET -> ContinoidIcons.Bedtime to Tint.PURPLE
}

@Composable
fun permissionTitle(feature: ContinoidFeature): String = stringResource(
    when (feature) {
        ContinoidFeature.CLIPBOARD -> R.string.feature_clipboard
        ContinoidFeature.FILES -> R.string.feature_files
        ContinoidFeature.NOTIFICATIONS -> R.string.feature_notifications
        ContinoidFeature.CALLS -> R.string.feature_calls
        ContinoidFeature.MEDIA -> R.string.feature_media
        ContinoidFeature.FIND_DEVICE -> R.string.feature_find
        ContinoidFeature.PING -> R.string.feature_ping
        ContinoidFeature.LINKS -> R.string.feature_links
        ContinoidFeature.BATTERY -> R.string.feature_battery
        ContinoidFeature.REMOTE_INPUT -> R.string.feature_remote_input
        ContinoidFeature.MAC_ACTIONS -> R.string.feature_mac_actions
        ContinoidFeature.CAMERA -> R.string.feature_camera
        ContinoidFeature.SCREEN -> R.string.feature_screen
        ContinoidFeature.SMS -> R.string.feature_sms
        ContinoidFeature.CALL_QUIET -> R.string.call_quiet_title
        ContinoidFeature.DIALER -> R.string.dialer_title
        ContinoidFeature.SCREEN_CONTROL -> R.string.feature_screen_control
        ContinoidFeature.PHONE_QUIET -> R.string.phone_quiet_title
    },
)

/** An empty message can never send the clipboard. The draft survives tabs and reconnection. */
@Composable
private fun DeviceComposer(text: String, edit: (String) -> Unit, sendText: (String) -> Unit) {
    val colors = ContinoidTheme.colors
    val send = {
        if (text.isNotBlank()) {
            sendText(text)
            edit("")
        }
    }
    val hint = stringResource(R.string.composer_type_message)
    ComposerSurface(field = true) {
        BasicTextField(
            value = text, onValueChange = { edit(it.take(32_000)) },
            singleLine = true,
            textStyle = ContinoidType.field.copy(color = colors.onSurface),
            cursorBrush = SolidColor(colors.primary),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
            keyboardActions = KeyboardActions(onSend = { send() }),
            modifier = Modifier.weight(1f).padding(start = 12.dp),
            decorationBox = { field ->
                Box(Modifier.fillMaxWidth().heightIn(min = 48.dp), contentAlignment = Alignment.CenterStart) {
                    if (text.isEmpty()) Text(hint, style = ContinoidType.field, color = colors.onSurfaceVariant)
                    field()
                }
            },
        )
        PrimaryIconButton(ContinoidIcons.Send, stringResource(R.string.composer_send_message), send, enabled = text.isNotBlank())
    }
}
