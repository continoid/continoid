package dev.continoid.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.TextButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import dev.continoid.android.R
import dev.continoid.android.setup.OemChecklist
import dev.continoid.android.setup.OemStep
import dev.continoid.android.setup.PermissionKind
import dev.continoid.android.setup.QuickStep
import dev.continoid.android.setup.RestrictedSettings
import dev.continoid.android.setup.SetupFacts
import dev.continoid.android.setup.SetupEvent
import dev.continoid.android.setup.SetupPath
import dev.continoid.android.setup.SetupScreen
import dev.continoid.android.setup.SetupState
import dev.continoid.android.setup.StepOutcome
import dev.continoid.android.ui.theme.ContinoidTheme
import dev.continoid.android.ui.theme.ContinoidType
import dev.continoid.android.ui.theme.ScreenBackdrop

/** A Mac setup's Pair step can pair with: found on this network, or already paired. */
data class SetupNearbyMac(val key: String, val name: String, val paired: Boolean, val wired: Boolean = false)

/** Everything the setup screens show. [settings] is the same state the Settings pages read. */
data class SetupUiState(
    val flow: SetupState,
    val settings: SettingsState,
    val pairedNames: List<String> = emptyList(),
    val nearby: List<SetupNearbyMac> = emptyList(),
    val oem: OemChecklist? = null,
    /** Opened again from Settings: Welcome shows a back arrow. */
    val rerun: Boolean = false,
    /** What the questions depend on: the settings now, permissions, a paired Mac. */
    val facts: SetupFacts = SetupFacts(),
    /** Screenshots: text already typed on the Intro, and bundles already picked. */
    val typedText: String = "",
    val pickedBundles: Set<String> = emptySet(),
    /** A Mac that asked to pair, and Allow pairing's seconds left, for the Pair step's ready card. */
    val pairingRequest: dev.continoid.android.PairingRequest? = null,
    val armedSeconds: Int = 0,
) {
    /** Whether a quick step's permission is granted (or a Mac is paired) right now. */
    fun stepDone(step: QuickStep): Boolean = when (step) {
        QuickStep.PAIR -> pairedNames.isNotEmpty()
        QuickStep.NOTIFICATION_ACCESS -> settings.notificationAccessEnabled
        QuickStep.BATTERY -> settings.batteryExempt
    }
}

class SetupActions(
    val event: (SetupEvent) -> Unit = {},
    /** The real settings: what setup changes is applied at once. */
    val settings: SettingsActions = SettingsActions(),
    val pair: (SetupNearbyMac) -> Unit = {},
    /** The Pair step is on show (true) or went away: this phone takes pairings from a Mac meanwhile. */
    val holdPairing: (Boolean) -> Unit = {},
    val allowPairing: () -> Unit = {},
    val dismissPairingRequest: () -> Unit = {},
    val stopPairing: () -> Unit = {},
    val addDevice: () -> Unit = {},
    val lookForDevices: () -> Unit = {},
    val allowNotificationAccess: () -> Unit = {},
    val allowBattery: () -> Unit = {},
    val openOemStep: (OemStep) -> Unit = {},
    /** Continoid's App info (the three dots there hold Allow restricted settings). */
    val openAppInfo: () -> Unit = {},
    /** More options and Change in Settings: a Settings page (a [SettingsSection] name), above setup; Back returns here. */
    val openPage: (String) -> Unit = {},
    /** Allow on a permissions row: its system dialog or screen; the page refreshes when Continoid is back. */
    val allowPermission: (PermissionKind) -> Unit = {},
    /** Allow all: the runtime permissions in one dialog, then each special access screen in order. */
    val allowAll: () -> Unit = {},
    val openSettings: () -> Unit = {},
    val start: () -> Unit = {},
    /** Back on Welcome: leave setup (it is offered again next launch until it is finished). */
    val exit: () -> Unit = {},
    /** The close button: leave now, or ask first when something was chosen. */
    val leave: () -> Unit = exit,
)

/** First-run setup: Welcome, the quick steps, the questions and their summary, Done. */
@Composable
fun SetupScreen(state: SetupUiState, actions: SetupActions) {
    // A granted permission or a new pairing ticks its quick step (also when setup was left and resumed).
    QuickStep.entries.forEach { step ->
        val done = state.stepDone(step)
        LaunchedEffect(step, done, state.flow.path) {
            if (state.flow.path == SetupPath.QUICK && done && state.flow.outcomes[step] != StepOutcome.DONE) {
                actions.event(SetupEvent.StepDone(step))
            }
        }
    }
    when (val screen = state.flow.screen) {
        SetupScreen.Welcome -> WelcomePage(state, actions)
        is SetupScreen.Quick -> if (screen.step == QuickStep.PAIR) QuickPairPage(state, actions) else QuickPermissionsPage(state, actions)
        SetupScreen.Intro, is SetupScreen.Question, SetupScreen.Switches, SetupScreen.Permissions, SetupScreen.Summary -> QuestionPath(state, actions)
        is SetupScreen.Done -> DonePage(screen.path, state, actions)
    }
    if (state.flow.confirmLeave) {
        LeaveSetupDialog(onLeave = actions.exit, onStay = { actions.event(SetupEvent.KeepGoing) })
    }
}

@Composable
private fun WelcomePage(state: SetupUiState, actions: SetupActions) {
    ScreenBackdrop {
        Column(Modifier.align(Alignment.Center).capWidth().fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
            if (state.rerun) {
                BarIconButton(ContinoidIcons.ArrowBack, stringResource(R.string.action_back), actions.exit)
            }
            Column(
                Modifier.weight(1f).fillMaxWidth().padding(28.dp)
                    .then(Modifier.verticalScroll(rememberScrollState())),
                verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically),
            ) {
                DeviceGlyph(RingStyle.SAME_WIFI, ContinoidIcons.Devices, 88.dp, iconSize = 44.dp)
                Text(
                    stringResource(R.string.setup_welcome_title),
                    style = MaterialTheme.typography.displaySmall,
                    modifier = Modifier.semantics { heading() },
                )
                Text(
                    stringResource(R.string.setup_welcome_body),
                    style = MaterialTheme.typography.bodyLarge,
                    color = ContinoidTheme.colors.onSurfaceVariant,
                )
                if (state.rerun) Note(stringResource(R.string.setup_run_again_detail))
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                PrimaryButton(
                    stringResource(R.string.setup_get_started), null,
                    { actions.event(SetupEvent.ChooseQuick) }, modifier = Modifier.fillMaxWidth(),
                )
                TextButton(onClick = { actions.event(SetupEvent.ChooseAdvanced) }, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.setup_customize))
                }
            }
        }
    }
}

/** The frame of every step: page bar, optional chips, the content, then the footer. */
@Composable
private fun SetupFrame(
    title: String,
    position: Pair<Int, Int>?,
    onBack: () -> Unit,
    footer: @Composable () -> Unit,
    content: LazyListScope.() -> Unit,
) {
    ScreenBackdrop {
        Column(Modifier.fillMaxSize()) {
            PageBar(title, onBack) {
                if (position != null) {
                    Text(
                        stringResource(R.string.setup_step_of, position.first, position.second),
                        style = ContinoidType.label,
                        color = ContinoidTheme.colors.onSurfaceVariant,
                        modifier = Modifier.padding(end = 16.dp),
                    )
                }
            }
            LazyColumn(
                Modifier.weight(1f).align(Alignment.CenterHorizontally).capWidth().fillMaxWidth(),
                contentPadding = PaddingValues(bottom = 24.dp), content = content,
            )
            Box(
                Modifier.align(Alignment.CenterHorizontally).capWidth().fillMaxWidth()
                    .background(ContinoidTheme.colors.background).navigationBarsPadding()
                    .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 12.dp),
            ) { footer() }
        }
    }
}

@Composable
private fun QuickPairPage(state: SetupUiState, actions: SetupActions) {
    val done = state.stepDone(QuickStep.PAIR)
    HoldPairing(actions)
    SetupFrame(
        title = stringResource(R.string.setup_title),
        position = state.flow.position,
        onBack = { actions.event(SetupEvent.Back) },
        footer = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                PrimaryButton(
                    stringResource(if (done) R.string.setup_next else R.string.devices_pair_new),
                    null, if (done) ({ actions.event(SetupEvent.Next) }) else actions.addDevice,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (!done) TextButton(
                    onClick = { actions.event(SetupEvent.Skip) }, modifier = Modifier.fillMaxWidth(),
                ) { Text(stringResource(R.string.setup_pair_later)) }
            }
        },
    ) {
        item(key = "heading") {
            SetupHeading(R.string.setup_pair_title, R.string.setup_pair_why, ContinoidIcons.LaptopMac)
        }
        if (done) item(key = "paired") {
            Column(Modifier.padding(horizontal = 24.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                state.pairedNames.forEach { name ->
                    StatusPill(stringResource(R.string.setup_pair_done, name), null, Tint.GREEN)
                }
            }
        }
        pairRows(state, actions)
    }
}

/** Permissions are independent, so users can grant any of them in any order and finish once. */
@Composable
private fun QuickPermissionsPage(state: SetupUiState, actions: SetupActions) {
    val access = state.settings.notificationAccessEnabled
    val battery = state.settings.batteryExempt
    SetupFrame(
        title = stringResource(R.string.setup_title),
        position = state.flow.position,
        onBack = { actions.event(SetupEvent.Back) },
        footer = {
            PrimaryButton(
                stringResource(R.string.setup_finish), null,
                { actions.event(SetupEvent.FinishQuickPermissions) }, modifier = Modifier.fillMaxWidth(),
            )
        },
    ) {
        item(key = "heading") {
            SetupHeading(R.string.setup_quick_permissions, R.string.setup_quick_permissions_body, ContinoidIcons.Shield)
        }
        item(key = "permissions") {
            RowGroup {
                row { shape ->
                    QuickPermissionRow(shape, PermissionKind.NOTIFICATION_ACCESS, ContinoidIcons.Notifications, access) {
                        actions.event(SetupEvent.Asked(setOf(PermissionKind.NOTIFICATION_ACCESS)))
                        actions.allowNotificationAccess()
                    }
                }
                row { shape ->
                    QuickPermissionRow(shape, PermissionKind.POST_NOTIFICATIONS, ContinoidIcons.Notifications, state.settings.appNotificationsEnabled, actions.settings.appNotifications)
                }
                row { shape -> QuickPermissionRow(shape, PermissionKind.BATTERY, ContinoidIcons.Bolt, battery, actions.allowBattery) }
            }
        }
        if (RestrictedSettings.mayBeBlocked(PermissionKind.NOTIFICATION_ACCESS, state.facts.sdkInt, PermissionKind.NOTIFICATION_ACCESS in state.flow.asked, access)) {
            item(key = "restricted") {
                RestrictedSettingsHint(PermissionKind.NOTIFICATION_ACCESS, actions.openAppInfo, Modifier.padding(16.dp))
            }
        }
        state.oem?.let { checklist ->
            item(key = "oem") {
                var expanded by rememberSaveable { mutableStateOf(false) }
                RowGroup(Modifier.padding(top = 16.dp)) {
                    row { shape ->
                        val disclosureState = stringResource(if (expanded) R.string.settings_expanded else R.string.settings_collapsed)
                        ListRow(
                            shape, stringResource(R.string.oem_title, oemVendorName(checklist.vendor)),
                            null, ContinoidIcons.Settings, Tint.NEUTRAL,
                            onClick = { expanded = !expanded },
                            modifier = Modifier.semantics {
                                stateDescription = disclosureState
                            },
                        ) { Icon(ContinoidIcons.ChevronRight, null, modifier = Modifier.graphicsLayer { rotationZ = if (expanded) 90f else 0f }) }
                    }
                }
                if (expanded) OemChecklistCard(checklist, actions.openOemStep, actions.settings.openUrl, Modifier.padding(top = 4.dp))
            }
        }
    }
}

@Composable
private fun SetupHeading(title: Int, detail: Int, icon: ImageVector) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        DeviceGlyph(RingStyle.SAME_WIFI, icon, 64.dp, iconSize = 32.dp)
        Text(stringResource(title), style = MaterialTheme.typography.headlineMedium, modifier = Modifier.semantics { heading() })
        Text(stringResource(detail), style = MaterialTheme.typography.bodyLarge, color = ContinoidTheme.colors.onSurfaceVariant)
    }
}

@Composable
private fun QuickPermissionRow(
    shape: androidx.compose.ui.graphics.Shape,
    kind: PermissionKind,
    icon: ImageVector,
    granted: Boolean,
    onAllow: () -> Unit,
) {
    ListRow(
        shape, permissionName(kind),
        if (kind == PermissionKind.NOTIFICATION_ACCESS) stringResource(R.string.perm_notification_access_why) else permissionWhy(kind),
        icon, if (granted) Tint.GREEN else Tint.NEUTRAL,
        onClick = if (granted) null else onAllow,
        onClickLabel = if (granted) null else stringResource(R.string.setup_allow),
        role = Role.Button,
    ) {
        if (granted) StatusPill(stringResource(R.string.setup_status_allowed), null, Tint.GREEN)
        else Icon(ContinoidIcons.ChevronRight, stringResource(R.string.setup_allow), tint = ContinoidTheme.colors.primary)
    }
}

/** While a Pair step is on show, this phone answers a Mac that starts pairing from its side. */
@Composable
internal fun HoldPairing(actions: SetupActions) {
    val hold by rememberUpdatedState(actions.holdPairing)
    DisposableEffect(Unit) {
        hold(true)
        onDispose { hold(false) }
    }
}

/** The Pair step's line or card: ready to pair, a Mac's request with Allow pairing, or the countdown. */
@Composable
internal fun SetupPairingReady(state: SetupUiState, actions: SetupActions, modifier: Modifier = Modifier) {
    PairingReadyCard(
        request = state.pairingRequest,
        armedSeconds = state.armedSeconds,
        onAllow = actions.allowPairing,
        onNotNow = actions.dismissPairingRequest,
        onStop = actions.stopPairing,
        modifier = modifier,
    )
}

/** The Pair step: paired Macs, or the Macs found on this network to pair with. */
private fun LazyListScope.pairRows(state: SetupUiState, actions: SetupActions) {
    // Once a Mac is paired the step is done; the ready line goes, unless another Mac is asking.
    if (!state.stepDone(QuickStep.PAIR) || state.pairingRequest != null || state.armedSeconds > 0) {
        item(key = "pair.ready") { SetupPairingReady(state, actions, Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp)) }
    }
    if (state.nearby.isNotEmpty() || !state.stepDone(QuickStep.PAIR)) {
        item(key = "pair.label") { SectionLabel(stringResource(R.string.setup_pair_nearby), Modifier.padding(top = 24.dp, bottom = 8.dp)) }
        item(key = "pair.list") {
            val colors = ContinoidTheme.colors
            if (state.nearby.isEmpty()) {
                Note(stringResource(R.string.setup_pair_searching), Modifier.padding(horizontal = 32.dp))
            } else {
                RowGroup {
                    state.nearby.forEach { mac ->
                        row { shape ->
                            ListRow(
                                shape, mac.name,
                                stringResource(if (mac.paired) R.string.home_paired else if (mac.wired) R.string.route_usb else R.string.ring_nearby),
                                null, Tint.NEUTRAL,
                                onClick = if (mac.paired) null else ({ actions.pair(mac) }),
                                leading = { DeviceGlyph(if (mac.paired) RingStyle.SAME_WIFI else RingStyle.NEARBY, ContinoidIcons.LaptopMac, 40.dp, iconSize = 18.dp) },
                            ) {
                                if (!mac.paired) {
                                    Icon(ContinoidIcons.ChevronRight, null, tint = colors.primary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    item(key = "pair.more") {
        RowGroup(Modifier.padding(top = 12.dp)) {
            if (state.stepDone(QuickStep.PAIR)) row { shape ->
                ListRow(shape, stringResource(R.string.devices_pair_new), null, ContinoidIcons.Add, Tint.BLUE, onClick = actions.addDevice) { Chevron() }
            }
            row { shape ->
                ListRow(shape, stringResource(R.string.look_again), null, ContinoidIcons.Refresh, Tint.NEUTRAL, onClick = actions.lookForDevices) { Chevron() }
            }
        }
    }
}

@Composable
private fun DonePage(path: SetupPath, state: SetupUiState, actions: SetupActions) {
    val colors = ContinoidTheme.colors
    val skipped = state.flow.skipped.filter { !state.stepDone(it) }
    SetupFrame(
        title = stringResource(R.string.setup_title),
        position = null,
        onBack = { actions.event(SetupEvent.Back) },
        footer = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                PrimaryButton(stringResource(R.string.setup_start), null, actions.start, modifier = Modifier.fillMaxWidth())
                TextButton(onClick = actions.openSettings, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.setup_open_settings))
                }
            }
        },
    ) {
        item(key = "done") {
            Column(
                Modifier.fillMaxWidth().padding(start = 28.dp, end = 28.dp, top = 48.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                IconTile(ContinoidIcons.CheckCircle, Tint.GREEN, size = 72.dp, corner = 24.dp, iconSize = 40.dp)
                Text(
                    stringResource(R.string.setup_done_title),
                    style = ContinoidType.deviceName,
                    color = colors.onSurface,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.semantics { heading() },
                )
                Text(stringResource(R.string.setup_done_body), style = ContinoidType.bodyText, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
            }
        }
        if (path == SetupPath.QUICK) {
            item(key = "essentials") {
                Note(stringResource(R.string.setup_done_essentials), Modifier.padding(start = 32.dp, end = 32.dp, top = 20.dp), center = true)
            }
        }
        if (path == SetupPath.QUICK && skipped.isNotEmpty()) {
            item(key = "skipped") {
                val names = skipped.map { quickStepName(it) }.joinToString(", ")
                Note(stringResource(R.string.setup_done_skipped, names), Modifier.padding(start = 32.dp, end = 32.dp, top = 20.dp), center = true)
            }
        }
    }
}

@Composable
private fun quickStepName(step: QuickStep): String = when (step) {
    QuickStep.PAIR -> stringResource(R.string.setup_pair_title)
    QuickStep.NOTIFICATION_ACCESS -> stringResource(R.string.perm_notification_access_name)
    QuickStep.BATTERY -> stringResource(R.string.perm_battery_name)
}
