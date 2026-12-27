package dev.continoid.android.ui.search

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.continoid.android.BuildGates
import dev.continoid.android.ContinoidFeature
import dev.continoid.android.PairingState
import dev.continoid.android.R
import dev.continoid.android.TrustedDevice
import dev.continoid.android.agents.AGENT_PLATFORM
import dev.continoid.android.agents.AgentGrant
import dev.continoid.android.agents.AgentInfo
import dev.continoid.android.agents.GrantShown
import dev.continoid.android.agents.GrantView
import dev.continoid.android.setup.OemChecklist
import dev.continoid.android.setup.OemStep
import dev.continoid.android.setup.OemStepKind
import dev.continoid.android.setup.OemVendor
import dev.continoid.android.setup.PermissionCatalog
import dev.continoid.android.setup.PermissionEntry
import dev.continoid.android.setup.PermissionKind
import dev.continoid.android.setup.PermissionState
import dev.continoid.android.sync.SyncKey
import dev.continoid.android.sync.SyncRowStatus
import dev.continoid.android.sync.SyncSwitches
import dev.continoid.android.sync.SyncUiState
import dev.continoid.android.ui.AgentDeviceScreen
import dev.continoid.android.ui.AgentPageActions
import dev.continoid.android.ui.AgentPageState
import dev.continoid.android.ui.CodesSettingsState
import dev.continoid.android.ui.DeviceActions
import dev.continoid.android.ui.DeviceScreen
import dev.continoid.android.ui.DeviceState
import dev.continoid.android.ui.SmartRoutingSettingsState
import dev.continoid.android.ui.PreferredRoutingDevice
import dev.continoid.android.ui.DeviceChoices
import dev.continoid.android.ui.DeviceSyncState
import dev.continoid.android.ui.DeviceTab
import dev.continoid.android.ui.DialerMac
import dev.continoid.android.ui.DialerSettingsState
import dev.continoid.android.ui.PhoneControlMac
import dev.continoid.android.ui.PhoneControlSettingsState
import dev.continoid.android.control.PhoneControlGrantMode
import dev.continoid.android.ui.FocusSettingsState
import dev.continoid.android.ui.MessagesSettingsState
import dev.continoid.android.ui.PermissionRow
import dev.continoid.android.ui.PermissionsScreen
import dev.continoid.android.ui.ResetScreen
import dev.continoid.android.ui.Route
import dev.continoid.android.ui.SettingsActions
import dev.continoid.android.ui.SettingsScreen
import dev.continoid.android.ui.LocalCardsExpanded
import dev.continoid.android.ui.SettingsDevice
import dev.continoid.android.ui.SettingsGroup
import dev.continoid.android.ui.SettingsSection
import dev.continoid.android.ui.SettingsState
import dev.continoid.android.ui.SetupSettingsState
import dev.continoid.android.ui.deviceRings
import dev.continoid.android.ui.sampleSettingsState
import dev.continoid.android.ui.settingsRoute
import dev.continoid.android.ui.theme.ContinoidTheme
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Settings search cannot drift from the pages: every settings row drawn on every page has a registry entry, and
 * every registry entry is still drawn on its page. Pages render in a very tall window so every list item is
 * composed, with states that turn on every conditional row (developer menu, background clipboard, dual SIM...).
 */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w412dp-h8000dp-port-mdpi")
class SettingsSearchDriftTest {
    private val context: Context get() = ApplicationProvider.getApplicationContext()
    private val now = 1_793_000_000_000L
    private val work = TrustedDevice("work", "Work MacBook")
    private val agent = TrustedDevice("agent1", "build-server", AGENT_PLATFORM)
    private val home = TrustedDevice("home", "Home Mac")
    private val devices = listOf(SearchDevice(work.id, work.name, false), SearchDevice(home.id, home.name, false), SearchDevice(agent.id, agent.name, true))

    @Before
    fun setUp() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        shadowOf(app.packageManager).addActivityIfNotPresent(ComponentName(app, ComponentActivity::class.java))
    }

    private data class Drawn(val route: String?, val title: String, val searchable: Boolean, val scope: String? = null, val row: Any? = null)

    /** Every row [content] draws, with the route key it was drawn under; [expanded] opens or closes every More options. */
    private fun record(routeKey: String, expanded: Boolean? = null, content: @Composable () -> Unit): List<Drawn> {
        val drawn = mutableListOf<Drawn>()
        val host = SettingsSearchHost().apply { recorder = { route, scope, title, searchable, row -> drawn += Drawn(route, title, searchable, scope, row) } }
        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                activity.setContent {
                    ContinoidTheme {
                        CompositionLocalProvider(LocalSettingsSearch provides host, LocalSearchRoute provides routeKey, LocalCardsExpanded provides expanded) { content() }
                    }
                }
            }
            repeat(3) { shadowOf(Looper.getMainLooper()).idle() }
        }
        return drawn
    }

    /** Every conditional row on: developer menu, background clipboard, Wi-Fi lock, code link, dual SIM, OEM steps. */
    private fun fullState(): SettingsState {
        val base = sampleSettingsState(now)
        return base.copy(
            globalFeatures = ContinoidFeature.entries.associateWith { true },
            backgroundClipboardEnabled = true,
            keepWifiAwakeSupported = true,
            developerMenu = true,
            codes = CodesSettingsState(linkApplies = true),
            focus = FocusSettingsState(share = true, follow = true),
            messages = MessagesSettingsState(dualSim = true),
            setup = SetupSettingsState(oem = OemChecklist(OemVendor.ONEPLUS, listOf(OemStep(OemStepKind.AUTO_START, emptyList())))),
            // The paired Mac's chips on every card, and the paired devices list.
            devices = listOf(work, home).map { SettingsDevice(it.id, it.name, on = ContinoidFeature.entries.associateWith { true }) },
            smartRouting = SmartRoutingSettingsState(devices = listOf(work, home).map { PreferredRoutingDevice(it.id, it.name) }),
            rings = deviceRings(listOf(work, home, agent), emptyList(), PairingState.Connected("work", "Work MacBook")),
            // A paired Mac's own rows: Macs that can call, and control of this phone.
            dialer = DialerSettingsState(macs = listOf(work, home).map { DialerMac(it.id, it.name, allowed = true) }),
            phoneControl = PhoneControlSettingsState(macs = listOf(work, home).map { PhoneControlMac(it.id, it.name, PhoneControlGrantMode.ASK, sharing = true) }),
            // Sync on with status lines, so the lines are drawn (and must not count as settings).
            sync = SyncUiState(
                switches = SyncSwitches(enabled = true),
                rows = mapOf(SyncKey.CLIPBOARD to SyncRowStatus(waitingHere = true, differentOn = listOf("Work MacBook"), waitingOn = listOf("Mac mini"))),
            ),
        )
    }

    private fun deviceState(): DeviceState {
        val ring = deviceRings(listOf(work), emptyList(), PairingState.Connected("work", "Work MacBook")).first()
        val order = dev.continoid.android.PermissionOrder

        return DeviceState(
            ring = ring, battery = null, connected = true, available = emptySet(), ringing = false,
            permissions = order.map { PermissionRow(it, checked = true, globallyOff = false, remotelyOff = false) },
            notificationAccess = true, notificationAppsEnabled = 3, autoClipboard = true, autoClipboardGlobalOn = true,
            activity = emptyList(), live = emptyList(), now = now,
            sync = DeviceSyncState(on = true, globalOn = true, offRemote = false),
        )
    }

    /** Each page: its route key and the rows it draws, every card's More options open. */
    private fun drawAll(expanded: Boolean = true): Map<String, List<Drawn>> {
        val state = fullState()
        val pages = linkedMapOf<String, List<Drawn>>()
        pages[Route.Settings.key] = record(Route.Settings.key) { SettingsScreen(state = state, actions = SettingsActions()) }
        SettingsGroup.entries.forEach { group ->
            val key = settingsRoute(group).key
            pages[key] = record(key, expanded) { SettingsScreen(state = state, actions = SettingsActions(), group = group) }
        }
        pages[Route.Permissions.key] = record(Route.Permissions.key) {
            PermissionsScreen(PermissionKind.entries.filter(PermissionCatalog::built).map { PermissionEntry(it, PermissionState.ALLOWED) }, onBack = {}) {}
        }
        pages[Route.Reset.key] = record(Route.Reset.key) { ResetScreen(null, null, {}, {}, {}) }
        val deviceKey = Route.Device(work.id).key
        pages[deviceKey] = record(deviceKey) {
            DeviceScreen(deviceState(), DeviceActions(), remember { SnackbarHostState() }, { "" }, initialTab = DeviceTab.PERMISSIONS)
        }
        val agentKey = Route.Device(agent.id).key
        pages[agentKey] = record(agentKey) {
            val ring = deviceRings(listOf(agent), emptyList(), PairingState.Idle).first()
            AgentDeviceScreen(
                AgentPageState(
                    ring = ring, info = AgentInfo("continoid", "linux", now, now), connected = true,
                    grants = AgentGrant.entries.map { GrantView(it, GrantShown.OFF) }, activity = emptyList(),
                    showPresets = false, folderName = "build-server", now = now, overTailnet = true,
                ),
                AgentPageActions(),
            )
        }
        return pages
    }

    private fun Drawn.id() = scope to title

    private fun SearchResultEntry.id() = scope to rowTitle

    @Test fun everyRowHasAnEntryAndEveryEntryIsDrawn() {
        val pages = drawAll()
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = true, sync = fullState().sync, devices = devices)
        val offered = entries.filter { it.rowTitle != null }.groupBy({ it.route.key }, { it.id() })
        val problems = mutableListOf<String>()
        pages.forEach { (key, drawn) ->
            assertTrue("$key drew no rows", drawn.isNotEmpty())
            val allowed = offered[key].orEmpty().toSet()
            drawn.filter { it.searchable && it.route == key }.map { it.id() }.toSet().forEach { id ->
                if (id !in allowed) problems += "$key: row \"${id.second}\"${id.first?.let { " [$it]" } ?: ""} has no search entry"
            }
        }
        entries.filter { it.rowTitle != null }.forEach { entry ->
            val drawn = pages[entry.route.key]?.filter { it.searchable }?.map { it.id() }.orEmpty()
            if (entry.id() !in drawn) problems += "${entry.route.key}: entry ${entry.id} (\"${entry.rowTitle}\") is not drawn"
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
        // Guard against a harness that draws nothing: the pages hold well over a hundred settings rows.
        val total = pages.values.sumOf { drawn -> drawn.count { it.searchable } }
        pages.forEach { (key, drawn) -> println("drift: $key ${drawn.count { it.searchable }} rows") }
        assertTrue("only $total rows drawn", total >= 120)
    }

    /**
     * Every entry lands on a visible row or a feature card that can be expanded.
     */
    @Test fun everyEntryResolvesToAVisibleOrDisclosedRow() {
        val open = drawAll(expanded = true)
        val closed = drawAll(expanded = false)
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = true, sync = fullState().sync, devices = devices)
        val problems = mutableListOf<String>()
        var disclosed = 0
        entries.filter { it.rowTitle != null }.forEach { entry ->
            val shown = closed[entry.route.key].orEmpty().filter { it.searchable }.map { it.id() }
            val inMore = open[entry.route.key].orEmpty().filter { it.searchable }.map { it.id() }
            when {
                entry.id() !in inMore -> problems += "${entry.id} is missing from its expanded page"
                entry.id() !in shown && entry.expand == null -> problems += "${entry.id} is hidden without a disclosure target"
                entry.id() !in shown -> disclosed++
            }
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
        assertTrue("only $disclosed rows behind More options", disclosed >= 25)
    }

    /** One row per title on a page: rows sharing a title would all highlight, and the scroll would pick either. */
    @Test fun noPageDrawsATitleTwice() {
        val problems = drawAll().flatMap { (key, drawn) ->
            drawn.filter { it.searchable && it.route == key }.distinctBy { it.row }.groupingBy { it.scope to it.title }.eachCount()
                .filter { it.value > 1 }.keys.map { (_, title) -> "$key draws \"$title\" more than once" }
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /**
     * With every feature off most option rows are hidden. A result for one of them must name the switch that shows
     * it (the page highlights that instead), and that switch must be on the page in that state; otherwise the jump
     * would land on nothing.
     */
    @Test fun hiddenRowsNameTheSwitchThatShowsThem() {
        val off = sampleSettingsState(now).copy(
            globalFeatures = ContinoidFeature.entries.associateWith { false },
            autoClipboardEnabled = false,
            developerMenu = true,
        )
        val pages = linkedMapOf<String, List<Pair<String?, String>>>()
        SettingsGroup.entries.forEach { group ->
            val key = settingsRoute(group).key
            pages[key] = record(key, expanded = true) { SettingsScreen(state = off, actions = SettingsActions(), group = group) }
                .filter { it.searchable && it.route == key }.map { it.id() }
        }
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = true, sync = SyncUiState(), devices = emptyList())
        val problems = mutableListOf<String>()
        var hidden = 0
        entries.filter { it.rowTitle != null && it.route.key in pages }.forEach { entry ->
            val drawn = pages.getValue(entry.route.key)
            if (entry.id() in drawn) return@forEach
            hidden++
            val fallback = entry.fallbackTitle
            when {
                fallback == null -> problems += "${entry.route.key}: ${entry.id} (\"${entry.rowTitle}\") is hidden with its feature off and names no revealedBy switch"
                (entry.fallbackScope to fallback) !in drawn -> problems += "${entry.route.key}: ${entry.id} falls back to \"$fallback\" in ${entry.fallbackScope}, which is not on the page either"
            }
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
        // The off state really hides the option rows (Files, Calls, Text messages...).
        assertTrue("only $hidden rows hidden", hidden >= 30)
    }

    @Test fun statusLinesAreNotOffered() {
        val clipboard = drawAll().getValue(settingsRoute(SettingsSection.CLIPBOARD).key)
        assertEquals(settingsRoute(SettingsGroup.SHARING).key, settingsRoute(SettingsSection.CLIPBOARD).key)
        val waiting = context.getString(R.string.settings_sync_waiting_here)
        assertTrue(clipboard.any { it.title == waiting && !it.searchable })
    }

    @Test fun developerRowsOnlyWithTheMenu() {
        val off = SettingsSearchRegistry.resolve(context, developerMenu = false, sync = SyncUiState(), devices = emptyList())
        assertTrue(off.none { it.id.startsWith("developer.") })
        val on = SettingsSearchRegistry.resolve(context, developerMenu = true, sync = SyncUiState(), devices = emptyList())
        assertTrue(on.filter { it.id.startsWith("developer.") }.all { it.route == settingsRoute(SettingsGroup.APP) })
        assertTrue(on.any { it.id.startsWith("developer.") })
    }

    /** Feature results name the card that must open before locating the row. */
    @Test fun moreOptionsRowsOpenTheirCard() {
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = true, sync = SyncUiState(), devices = devices).associateBy { it.id }
        assertEquals("clipboard", entries.getValue("clipboard.eager").expand)
        assertEquals("logging", entries.getValue("privacy.logCalls").expand)
        assertEquals("clipboard", entries.getValue("device.work.1").expand)
        assertEquals("clipboard", entries.getValue("clipboard.auto").expand)
        assertEquals("clipboard", entries.getValue("device.work.0").expand)
        assertEquals("work", entries.getValue("device.work.0").scope)
    }

    @Test fun oneMacHidesOrdinaryDeviceRowsAndTheirSearchResults() {
        val single = fullState().let { state ->
            state.copy(devices = state.devices.take(1), smartRouting = state.smartRouting.copy(devices = state.smartRouting.devices.take(1)))
        }
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = true, sync = single.sync, devices = devices.filter { it.id != home.id })
        assertFalse(entries.any { it.id == "notifications.preferredMac" })
        DeviceChoices.forEachIndexed { index, choice ->
            val title = context.getString(choice.titleRes)
            val key = settingsRoute(choice.card.group).key
            val drawn = record(key, expanded = true) { SettingsScreen(state = single, actions = SettingsActions(), group = choice.card.group) }
            assertEquals(choice.showsFor(1), drawn.any { it.searchable && it.scope == work.id && it.title == title })
            assertEquals(choice.showsFor(1), entries.any { it.id == "device.work.$index" })
        }
    }

    private fun topIds(query: String, entries: List<SearchResultEntry>): List<String> =
        SettingsSearch.search(query, entries.map { it.doc }).map { entries[it.index].id }

    @Test fun synonymsReachTheirSettings() {
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = false, sync = SyncUiState(), devices = devices)
        assertTrue(topIds("otp", entries).first().startsWith("notifications.codes"))
        assertEquals("devices.tailscale", topIds("relay", entries).first())
        assertEquals("devices.tailscale", topIds("hotspot", entries).first())
        assertEquals("devices.tailscale", topIds("tailscale", entries).first())
        assertEquals(BuildGates.selfUpdate, topIds("update", entries).any { it.startsWith("updates.") })
        assertEquals("general.reduceMotion", topIds("animation", entries).first())
        // Russian synonyms work whatever the app's language.
        assertTrue(topIds("одноразовый код", entries).first().startsWith("notifications.codes"))
        assertEquals(BuildGates.selfUpdate, topIds("обновление", entries).any { it.startsWith("updates.") })
    }

    @Test fun devicesAreFoundByName() {
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = false, sync = SyncUiState(), devices = devices)
        val hits = topIds("build-server", entries)
        assertEquals("device.agent1", hits.first())
        // A Mac's name leads to its page, then to its chips and its row on Let Macs control this phone.
        val mac = topIds("work macbook", entries)
        assertEquals("device.work", mac.first())
        assertTrue("remote.mac.work" in mac && "device.work.0" in mac)
        // "May it start calls" was a row on Calls and a switch on its page: now one chip, one result.
        assertFalse(entries.any { it.id == "calls.mac.work" })
        val work = SettingsSearch.search("work clipboard", entries.map { it.doc }).map { entries[it.index] }
        assertEquals(Route.SettingsGroupPage(SettingsGroup.SHARING), work.first().route)
        assertEquals(context.getString(R.string.feature_clipboard), work.first().rowTitle)
        assertEquals("work", work.first().scope)
        assertTrue(work.first().breadcrumb, work.first().breadcrumb.endsWith(" › Work MacBook"))
    }

    @Test fun syncedRowsAreFoundAsSyncedAndByTheirStatus() {
        val sync = SyncUiState(
            switches = SyncSwitches(enabled = true),
            rows = mapOf(SyncKey.REDUCE_MOTION to SyncRowStatus(waitingOn = listOf("Mac mini"))),
        )
        val entries = SettingsSearchRegistry.resolve(context, developerMenu = false, sync = sync, devices = emptyList())
        assertTrue("general.reduceMotion" in topIds("synced", entries))
        assertEquals("general.reduceMotion", topIds("needs permission mac mini", entries).first())
        val off = SettingsSearchRegistry.resolve(context, developerMenu = false, sync = SyncUiState(switches = SyncSwitches(enabled = false)), devices = emptyList())
        assertTrue("general.reduceMotion" !in topIds("synced", off))
    }

    /** Every string search uses exists in English and Russian, and search's own strings have no em dash. */
    @Test fun stringsExistInEnglishAndRussian() {
        val res = File("src/main/res")
        fun names(dir: String): Set<String> = File(res, dir).listFiles { f -> f.name.endsWith(".xml") }.orEmpty()
            .flatMap { Regex("<(?:string|plurals) name=\"([a-z0-9_]+)\"").findAll(it.readText()).map { m -> m.groupValues[1] }.toList() }.toSet()
        val en = names("values")
        val ru = names("values-ru")
        val ids = SettingsSearchRegistry.entries.flatMap { listOfNotNull(it.title, it.subtitle, it.section) } +
            SearchPage.entries.map { it.titleRes }
        val missing = ids.toSet().map { context.resources.getResourceEntryName(it) }.filter { it !in en || it !in ru }
        assertTrue("missing: $missing", missing.isEmpty())
        listOf("values/strings_search.xml", "values-ru/strings_search.xml").forEach { path ->
            assertTrue("$path has an em dash", '\u2014' !in File(res, path).readText())
        }
    }
}
