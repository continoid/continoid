package dev.continoid.android.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import dev.continoid.android.R
import dev.continoid.android.activity.ActivityItem
import dev.continoid.android.ui.motion.LocalMotion
import dev.continoid.android.ui.motion.tabContentTransform
import dev.continoid.android.ui.theme.ContinoidTheme
import dev.continoid.android.ui.theme.ContinoidType
import dev.continoid.android.ui.theme.ScreenBackdrop
import java.util.TimeZone

data class HomeState(
    val rings: List<DeviceRing>,
    val target: DeviceRing?,
    val activity: List<ActivityItem>,
    val live: List<LiveCard>,
    /** Clipboard can be sent to the target right now. */
    val canSendClipboard: Boolean,
    val now: Long,
    /** "Look for devices again" is running. */
    val rediscovering: Boolean = false,
    /** Files can go to the target: the attach button opens the attach sheet. */
    val canAttach: Boolean = false,
    val targetDetail: String? = null,
)

class HomeActions(
    val selectTab: (MainTab) -> Unit = {},
    val openDevice: (DeviceRing) -> Unit = {},
    val pairRing: (DeviceRing) -> Unit = {},
    val addDevice: () -> Unit = {},
    val pickTarget: (String) -> Unit = {},
    val sendClipboard: () -> Unit = {},
    /** Opens the attach sheet (photos, documents, folders) for the target. */
    val attach: () -> Unit = {},
    /** Restarts discovery, announces this phone again and retries every paired device now. */
    val lookForDevices: () -> Unit = {},
    val live: LiveActions = LiveActions(),
    val turnOff: () -> Unit = {},
)

enum class MainTab(val route: Route, val title: Int, val icon: () -> ImageVector) {
    DEVICES(Route.Home, R.string.settings_group_devices, { ContinoidIcons.Devices }),
    ACTIVITY(Route.Activity, R.string.device_tab_activity, { ContinoidIcons.History }),
    SETTINGS(Route.Settings, R.string.settings_title, { ContinoidIcons.Settings }),
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MainPage(
    tab: MainTab,
    select: (MainTab) -> Unit,
    actions: @Composable RowScope.() -> Unit = {},
    content: @Composable () -> Unit,
) {
    ScreenBackdrop {
        Column(Modifier.fillMaxSize()) {
            TopAppBar(
                title = {
                    Text(
                        stringResource(if (tab == MainTab.DEVICES) R.string.brand_name else tab.title),
                        modifier = Modifier.semantics { heading() },
                    )
                },
                actions = actions,
            )
            Box(Modifier.weight(1f).fillMaxWidth()) { content() }
            NavigationBar {
                MainTab.entries.forEach { entry ->
                    NavigationBarItem(
                        selected = entry == tab,
                        onClick = { select(entry) },
                        icon = { Icon(entry.icon(), null) },
                        label = { Text(stringResource(entry.title), textAlign = TextAlign.Center, style = if (largeText()) ContinoidType.tiny else MaterialTheme.typography.labelMedium) },
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen(
    state: HomeState,
    actions: HomeActions,
    snackbar: SnackbarHostState,
    deviceName: (ActivityItem) -> String,
    activityPage: Boolean = false,
) {
    var confirmTurnOff by rememberSaveable { mutableStateOf(false) }
    MainPage(if (activityPage) MainTab.ACTIVITY else MainTab.DEVICES, actions.selectTab, actions = {
        if (!activityPage) {
            BarIconButton(ContinoidIcons.Add, stringResource(R.string.devices_pair_new), actions.addDevice)
            BarIconButton(ContinoidIcons.Refresh, stringResource(R.string.look_again), actions.lookForDevices, enabled = !state.rediscovering)
            BarIconButton(ContinoidIcons.PowerSettingsNew, stringResource(R.string.settings_turn_off), { confirmTurnOff = true })
        }
    }) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            if (activityPage) {
                Box(Modifier.capWidth().fillMaxSize()) { ActivityFeed(state, actions, deviceName) }
            } else {
                PullToRefreshBox(
                    isRefreshing = state.rediscovering,
                    onRefresh = actions.lookForDevices,
                    modifier = Modifier.capWidth().fillMaxSize(),
                ) { DevicesPage(state, actions, deviceName) }
            }
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).padding(12.dp))
        }
    }
    if (confirmTurnOff && !activityPage) {
        AlertDialog(
            onDismissRequest = { confirmTurnOff = false },
            title = { Text(stringResource(R.string.settings_turn_off)) },
            text = { Text(stringResource(R.string.settings_turn_off_detail)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmTurnOff = false
                    actions.turnOff()
                }) {
                    Text(stringResource(R.string.notification_turn_off))
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmTurnOff = false }) { Text(stringResource(R.string.action_cancel)) }
            },
        )
    }
}

@Composable
private fun DevicesPage(state: HomeState, actions: HomeActions, deviceName: (ActivityItem) -> String) {
    val recent = remember(state.activity, state.now) {
        streamRows(state.activity, StreamFilter.ALL, null, state.now, TimeZone.getDefault()).filterIsInstance<StreamRow.Item>().take(2)
    }
    val paired = state.rings.filter { it.trusted && it.deviceId != null }
    val nearby = state.rings.filterNot { it.trusted }
    val recipients = paired.filterNot { it.isAgent }
    val tracker = remember { ArrivalTracker() }
    tracker.update(state.live.map { it.key })
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 24.dp)) {
        val target = state.target?.takeIf { selected -> recipients.any { it.deviceId == selected.deviceId } }
        if (target == null && recipients.isEmpty()) {
            item(key = "pair") {
                Card(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer),
                    shape = MaterialTheme.shapes.extraLarge,
                ) {
                    Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(ContinoidIcons.Devices, null, Modifier.size(40.dp))
                        Text(stringResource(R.string.home_pair_title), style = ContinoidType.cardTitle)
                        Text(stringResource(R.string.stream_empty_unpaired), style = ContinoidType.bodyText)
                        PrimaryButton(stringResource(R.string.devices_pair_new), ContinoidIcons.Add, actions.addDevice, height = 48.dp)
                    }
                }
            }
        }
        if (state.live.isNotEmpty()) {
            item(key = "live") { SectionLabel(stringResource(R.string.home_live), Modifier.padding(top = 24.dp, bottom = 8.dp)) }
            liveItems(state.live, actions.live, tracker, hasItemsBelow = false)
        }
        if (paired.isNotEmpty()) {
            item(key = "paired") {
                SectionLabel(stringResource(R.string.devices_paired), Modifier.padding(top = 12.dp, bottom = 8.dp))
            }
            deviceRows(paired, actions)
        }
        if (nearby.isNotEmpty()) {
            item(key = "nearby") { SectionLabel(stringResource(R.string.ring_nearby), Modifier.padding(top = 24.dp, bottom = 8.dp)) }
            deviceRows(nearby, actions)
        }
        if (target != null) {
            item(key = "send") {
                Spacer(Modifier.height(16.dp))
                SendCard(target, recipients, state, actions)
            }
        }
        if (recent.isNotEmpty()) {
            item(key = "recent") {
                Row(Modifier.fillMaxWidth().padding(top = 12.dp, end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    SectionLabel(stringResource(R.string.home_recent), Modifier.weight(1f))
                    TextButton(onClick = { actions.selectTab(MainTab.ACTIVITY) }) { Text(stringResource(R.string.home_history)) }
                }
            }
            itemsIndexed(recent, key = { _, row -> row.key }) { index, row ->
                StreamItemRow(row.copy(last = index == recent.lastIndex), deviceName(row.item), state.now, first = index == 0)
            }
        }
    }
}

private fun LazyListScope.deviceRows(devices: List<DeviceRing>, actions: HomeActions) {
    itemsIndexed(devices, key = { _, ring -> "device/${ring.key}" }) { index, ring ->
        val pairing = !ring.trusted && ring.state == RingState.CONNECTING
        ListRow(
            shape = groupShape(index, devices.size),
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 1.dp),
            title = ring.name,
            detail = ringStatusLabel(ring),
            icon = null,
            tint = Tint.NEUTRAL,
            leading = { DeviceGlyph(ring.state.style(), deviceIcon(ring.platform), 44.dp) },
            onClick = when {
                ring.trusted -> ({ actions.openDevice(ring) })
                pairing -> null
                else -> ({ actions.pairRing(ring) })
            },
            onClickLabel = stringResource(if (ring.trusted) R.string.ring_open_device else R.string.ring_pair_action),
            role = Role.Button,
            searchable = false,
        ) {
            if (ring.trusted) Chevron()
            else if (!pairing) Text(stringResource(R.string.ring_pair), color = MaterialTheme.colorScheme.primary, style = ContinoidType.label)
        }
    }
}

@Composable
private fun SendCard(target: DeviceRing, recipients: List<DeviceRing>, state: HomeState, actions: HomeActions) {
    val scheme = MaterialTheme.colorScheme
    val canPick = recipients.size > 1
    var picking by remember(canPick) { mutableStateOf(false) }
    Card(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        shape = MaterialTheme.shapes.extraLarge,
        colors = CardDefaults.cardColors(containerColor = scheme.surfaceContainerHigh),
    ) {
        Box {
            Row(
                Modifier.fillMaxWidth()
                    .then(if (canPick) Modifier.clickable(role = Role.DropdownList, onClickLabel = stringResource(R.string.composer_pick_device)) { picking = true } else Modifier)
                    .padding(horizontal = 20.dp, vertical = 18.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                DeviceGlyph(target.state.style(), deviceIcon(target.platform), 52.dp, iconSize = 26.dp)
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.composer_send_to), style = ContinoidType.label, color = scheme.primary)
                    Text(target.name, style = ContinoidType.cardTitle)
                    val status = listOfNotNull(ringStatusLabel(target), state.targetDetail).joinToString(" · ")
                    Text(status, style = ContinoidType.itemBody, color = ringStateColor(target.state))
                }
                if (canPick) Icon(ContinoidIcons.ArrowDropDown, null)
            }
            if (canPick) DropdownMenu(expanded = picking, onDismissRequest = { picking = false }) {
                recipients.forEach { ring ->
                    DropdownMenuItem(
                        text = {
                            Column {
                                Text(ring.name, style = ContinoidType.rowTitle, color = if (ring.deviceId == target.deviceId) ContinoidTheme.colors.primary else ContinoidTheme.colors.onSurface)
                                Text(ringStatusLabel(ring), style = ContinoidType.itemBody, color = ringStateColor(ring.state))
                            }
                        },
                        leadingIcon = { Icon(deviceIcon(ring.platform), null) },
                        modifier = Modifier.semantics { selected = ring.deviceId == target.deviceId },
                        onClick = { picking = false; ring.deviceId?.let(actions.pickTarget) },
                    )
                }
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 16.dp)) {
            val stacked = largeText() || maxWidth < 300.dp
            val buttons: @Composable (Modifier) -> Unit = { button ->
                PrimaryButton(
                    stringResource(R.string.composer_send_clipboard), ContinoidIcons.ContentPaste, actions.sendClipboard,
                    button, enabled = state.canSendClipboard, height = 48.dp,
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                )
                FilledTonalButton(
                    onClick = actions.attach, enabled = state.canAttach, modifier = button.heightIn(min = 48.dp),
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                ) {
                    Icon(ContinoidIcons.AttachFile, null, Modifier.size(20.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.home_send_files), textAlign = TextAlign.Center)
                }
            }
            if (!state.canSendClipboard && !state.canAttach) {
                Text(
                    stringResource(if (target.state == RingState.CONNECTED) R.string.home_sharing_off else R.string.composer_unavailable, target.name),
                    style = ContinoidType.bodyText, color = scheme.onSurfaceVariant,
                )
            } else if (stacked) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) { buttons(Modifier.fillMaxWidth()) }
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { buttons(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun ActivityFeed(state: HomeState, actions: HomeActions, deviceName: (ActivityItem) -> String) {
    var filter by rememberSaveable { mutableStateOf(StreamFilter.ALL) }
    val motion = LocalMotion.current
    Column {
        FilterChips(filter, onFilter = { filter = it })
        AnimatedContent(
            targetState = filter,
            transitionSpec = { motion.tabContentTransform(forward = targetState.ordinal > initialState.ordinal) },
            label = "streamFilter", modifier = Modifier.weight(1f),
        ) { shown ->
            val rows = remember(state.activity, shown, state.now) {
                streamRows(state.activity, shown, null, state.now, TimeZone.getDefault())
            }
            StreamList(
                rows = rows,
                live = state.live.filter { shown == StreamFilter.ALL || (shown == StreamFilter.FILES && it is LiveCard.Transfer) },
                liveActions = actions.live,
                deviceName = deviceName, now = state.now, state = rememberLazyListState(),
                contentPadding = PaddingValues(bottom = 24.dp),
                empty = {
                    val all = shown == StreamFilter.ALL
                    StreamEmpty(
                        stringResource(if (all) R.string.stream_empty_title else R.string.stream_empty_filter_title),
                        stringResource(if (all) R.string.stream_empty_body else R.string.stream_empty_filter_body),
                    )
                },
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

@Composable
private fun FilterChips(filter: StreamFilter, onFilter: (StreamFilter) -> Unit) {
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        StreamFilter.entries.forEach { chip ->
            val label = when (chip) {
                StreamFilter.ALL -> R.string.filter_all
                StreamFilter.CLIPBOARD -> R.string.filter_clipboard
                StreamFilter.FILES -> R.string.filter_files
                StreamFilter.ALERTS -> R.string.filter_alerts
                StreamFilter.CALLS -> R.string.filter_calls
            }
            FilterChip(
                selected = chip == filter, onClick = { onFilter(chip) },
                label = { Text(stringResource(label)) },
                leadingIcon = if (chip == filter) ({ Icon(ContinoidIcons.Check, null, Modifier.size(18.dp)) }) else null,
            )
        }
    }
}

@Composable
fun ComposerSurface(field: Boolean = false, content: @Composable RowScope.() -> Unit) {
    Surface(
        modifier = Modifier.padding(horizontal = 16.dp).fillMaxWidth(),
        color = ContinoidTheme.colors.composer,
        shape = MaterialTheme.shapes.extraLarge,
        border = if (field) androidx.compose.foundation.BorderStroke(1.dp, fieldBorderColor) else null,
    ) {
        Row(
            Modifier.heightIn(min = 64.dp).padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            content = content,
        )
    }
}
