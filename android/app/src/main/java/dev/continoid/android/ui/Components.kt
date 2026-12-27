package dev.continoid.android.ui

import androidx.compose.animation.Crossfade
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextFieldColors
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.continoid.android.R
import dev.continoid.android.ui.motion.LocalMotion
import dev.continoid.android.ui.search.settingsSearchHighlight
import dev.continoid.android.ui.theme.ContinoidColors
import dev.continoid.android.ui.theme.ContinoidTheme
import dev.continoid.android.ui.theme.ContinoidType

/** Container and content colors for feature icons. */
enum class Tint { PURPLE, BLUE, GREEN, NEUTRAL }

fun ContinoidColors.tint(tint: Tint): Pair<Color, Color> = when (tint) {
    Tint.PURPLE -> tintPurple to onTintPurple
    Tint.BLUE -> tintBlue to onTintBlue
    Tint.GREEN -> tintGreen to onTintGreen
    Tint.NEUTRAL -> surface3 to onSurfaceVariant
}

/** Square-ish icon tile in front of rows and stream items. */
@Composable
fun IconTile(icon: ImageVector, tint: Tint, size: Dp = 40.dp, corner: Dp = 14.dp, iconSize: Dp = 24.dp) {
    val (bg, fg) = ContinoidTheme.colors.tint(tint)
    Box(
        Modifier.size(size).clip(RoundedCornerShape(corner)).background(bg),
        contentAlignment = Alignment.Center,
    ) { Icon(icon, contentDescription = null, tint = fg, modifier = Modifier.size(iconSize)) }
}

/** Ring styles. Private network and relay are not offered yet; their styles are kept for when they are. */
enum class RingStyle { SAME_WIFI, PRIVATE_NETWORK, RELAY, NEARBY, OFFLINE, ADD }

fun RingState.style(): RingStyle = when (this) {
    RingState.CONNECTED -> RingStyle.SAME_WIFI
    RingState.CONNECTING, RingState.NEARBY -> RingStyle.NEARBY
    RingState.OFFLINE -> RingStyle.OFFLINE
}

fun deviceIcon(platform: String?): ImageVector = when (platform) {
    "android" -> ContinoidIcons.Smartphone
    dev.continoid.android.agents.AGENT_PLATFORM -> ContinoidIcons.Terminal
    else -> ContinoidIcons.LaptopMac
}

/** Device shape and status labels remain legible without relying on color alone. */
@Composable
fun DeviceGlyph(
    style: RingStyle,
    icon: ImageVector,
    size: Dp,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    iconSize: Dp = if (size >= 56.dp) 28.dp else 20.dp,
) {
    val colors = ContinoidTheme.colors
    val (background, foreground) = when (style) {
        RingStyle.SAME_WIFI, RingStyle.PRIVATE_NETWORK -> colors.tintBlue to colors.onTintBlue
        RingStyle.RELAY -> colors.tintPurple to colors.scheme.tertiary
        RingStyle.NEARBY -> colors.tintGreen to colors.onTintGreen
        RingStyle.OFFLINE -> colors.surface3 to colors.onSurfaceVariant
        RingStyle.ADD -> colors.surface2 to colors.primary
    }
    Box(
        modifier.size(size).background(background, CircleShape)
            .then(if (selected) Modifier.border(2.dp, colors.primary, CircleShape) else Modifier),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = foreground, modifier = Modifier.size(iconSize))
    }
}

/** Section heading shared by settings, devices and activity. */
@Composable
fun SectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = ContinoidType.listHeader,
        color = ContinoidTheme.colors.primary,
        modifier = modifier.padding(horizontal = 24.dp).semantics { heading() },
    )
}

/** Expressive segmented surfaces with generous outer corners and tight inner corners. */
fun groupShape(index: Int, count: Int, outer: Dp = 24.dp, inner: Dp = 6.dp): Shape = when {
    count == 1 -> RoundedCornerShape(outer)
    index == 0 -> RoundedCornerShape(topStart = outer, topEnd = outer, bottomStart = inner, bottomEnd = inner)
    index == count - 1 -> RoundedCornerShape(topStart = inner, topEnd = inner, bottomStart = outer, bottomEnd = outer)
    else -> RoundedCornerShape(inner)
}

/**
 * Rows drawn as one group. [content] only lists the rows (a plain lambda, not composable), so the list is built in
 * the same recomposition that draws it: a row that appears or goes while the page is open (a feature turned on, a
 * sync status line) shows at once. With a composable content lambda the list could change in the lambda's own
 * recomposition without the group drawing it again.
 */
@Composable
fun RowGroup(modifier: Modifier = Modifier, content: GroupScope.() -> Unit) {
    val rows = GroupScope().apply(content).rows
    Column(modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        rows.forEachIndexed { index, row -> row(groupShape(index, rows.size)) }
    }
}

class GroupScope {
    internal val rows = mutableListOf<@Composable (Shape) -> Unit>()
    fun row(content: @Composable (Shape) -> Unit) {
        rows += content
    }
}

/**
 * A settings or permission row: tile, title and detail, then a trailing control. [compact] is the
 * device page's 56 dp row with a 36 dp tile; the default is 64 dp with a 40 dp tile.
 */
@Composable
fun ListRow(
    shape: Shape,
    title: String,
    detail: String?,
    icon: ImageVector?,
    tint: Tint,
    modifier: Modifier = Modifier,
    compact: Boolean = false,
    detailWarning: Boolean = false,
    onClick: (() -> Unit)? = null,
    onClickLabel: String? = null,
    role: Role? = null,
    leading: (@Composable () -> Unit)? = null,
    /** Settings sync: a small mark after the title says the setting is the same on paired devices. */
    synced: Boolean = false,
    /** Settings search: false for status lines that are not settings (search never offers them). */
    searchable: Boolean = true,
    /** Settings search: the row's name when its [title] changes with state ("Link to Work Mac"). */
    searchTitle: String? = null,
    /** A card header's larger title; rows use the standard one. */
    titleStyle: androidx.compose.ui.text.TextStyle? = null,
    containerColor: Color? = null,
    /** Text actions need their own line at large font sizes. Icons and switches stay beside the title. */
    stackActionAtLargeText: Boolean = false,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    val colors = ContinoidTheme.colors
    val expanded = largeText() && detail != null
    val rowModifier = modifier
        .fillMaxWidth()
        .heightIn(min = if (compact) 56.dp else 64.dp)
        .clip(shape)
        .background(containerColor ?: colors.surface1)
        .settingsSearchHighlight(searchTitle ?: title, shape, searchable)
        .then(
            if (onClick != null) {
                Modifier.clickable(onClickLabel = onClickLabel, role = role, onClick = onClick)
            } else {
                Modifier
            },
        )
        .padding(horizontal = 16.dp, vertical = if (compact) 8.dp else 10.dp)
    val description: @Composable () -> Unit = {
        if (detail != null) {
            Text(
                detail,
                style = ContinoidType.itemBody,
                color = if (detailWarning) colors.warn else colors.onSurfaceVariant,
                modifier = Modifier.padding(top = if (expanded) 4.dp else 1.dp),
            )
        }
    }
    val content: @Composable RowScope.() -> Unit = {
        when {
            leading != null -> leading()
            icon != null -> if (compact) {
                IconTile(icon, tint, size = 36.dp, corner = 12.dp, iconSize = 20.dp)
            } else {
                IconTile(icon, tint)
            }
        }
        Column(Modifier.weight(1f)) {
            val style = titleStyle ?: if (compact) ContinoidType.itemTitle else ContinoidType.rowTitle
            if (synced) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(title, style = style, color = colors.onSurface, modifier = Modifier.weight(1f, fill = false))
                    SyncedMark()
                }
            } else {
                Text(title, style = style, color = colors.onSurface)
            }
            if (!expanded) description()
        }
        if (!expanded || !stackActionAtLargeText) trailing?.invoke(this)
    }
    val spacing = Arrangement.spacedBy(14.dp)
    if (expanded) {
        Column(rowModifier, verticalArrangement = Arrangement.Center) {
            Row(Modifier.fillMaxWidth(), spacing, Alignment.CenterVertically, content)
            description()
            if (stackActionAtLargeText && trailing != null) {
                Row(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.End, content = trailing)
            }
        }
    } else {
        Row(rowModifier, spacing, Alignment.CenterVertically, content)
    }
}

@Composable
fun ContinoidSwitch(checked: Boolean, onCheckedChange: ((Boolean) -> Unit)?, modifier: Modifier = Modifier, enabled: Boolean = true) {
    Switch(checked = checked, onCheckedChange = onCheckedChange, enabled = enabled, modifier = modifier)
}

/** A row whose whole surface toggles its switch, so the touch target is the row. */
@Composable
fun SwitchRow(
    shape: Shape,
    title: String,
    detail: String?,
    icon: ImageVector?,
    tint: Tint,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    enabled: Boolean = true,
    compact: Boolean = false,
    detailWarning: Boolean = false,
    synced: Boolean = false,
) {
    ListRow(
        shape = shape,
        title = title,
        detail = detail,
        icon = icon,
        tint = tint,
        compact = compact,
        detailWarning = detailWarning,
        synced = synced,
        modifier = Modifier.semantics(mergeDescendants = true) {
            toggleableState = ToggleableState(checked)
            role = Role.Switch
            if (!enabled) disabled()
        },
        onClick = if (enabled) ({ onCheckedChange(!checked) }) else null,
        role = Role.Switch,
    ) {
        ContinoidSwitch(checked = checked, onCheckedChange = null, enabled = enabled)
    }
}

@Composable
fun PrimaryButton(
    text: String,
    icon: ImageVector?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    height: Dp = 56.dp,
    textStyle: TextStyle = ContinoidType.button,
    contentPadding: PaddingValues = PaddingValues(horizontal = 20.dp),
) {
    Button(
        onClick = onClick, enabled = enabled, modifier = modifier.heightIn(min = height),
        contentPadding = contentPadding,
    ) {
        if (icon != null) {
            Icon(icon, null, modifier = Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
        }
        Text(text, style = textStyle, textAlign = TextAlign.Center)
    }
}

@Composable
fun PrimaryIconButton(icon: ImageVector, contentDescription: String, onClick: () -> Unit, enabled: Boolean = true, size: Dp = 48.dp) {
    FilledIconButton(onClick = onClick, enabled = enabled, modifier = Modifier.size(size)) {
        Icon(icon, contentDescription, modifier = Modifier.size(24.dp))
    }
}

@Composable
fun BarIconButton(icon: ImageVector, contentDescription: String, onClick: () -> Unit, modifier: Modifier = Modifier, size: Dp = 48.dp, enabled: Boolean = true) {
    IconButton(onClick = onClick, enabled = enabled, modifier = modifier.size(size)) {
        Icon(icon, contentDescription, modifier = Modifier.size(24.dp))
    }
}

/**
 * Outlined pill button (Check now, Clear). At least 48 dp tall to touch, 40 dp drawn. [label] is what TalkBack says
 * instead of [text] when the word alone repeats on a page ("Clear activity", "Clear logs" for two Clear buttons).
 */
@Composable
fun OutlinePillButton(
    text: String,
    icon: ImageVector?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    contentColor: Color = ContinoidTheme.colors.primary,
    label: String? = null,
) {
    OutlinedButton(
        onClick = onClick, enabled = enabled, modifier = modifier.spokenLabel(label),
        colors = ButtonDefaults.outlinedButtonColors(contentColor = contentColor),
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
    ) {
        if (icon != null) {
            Icon(icon, null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(text, style = ContinoidType.label, modifier = Modifier.hiddenWhenLabelled(label), textAlign = TextAlign.Center)
    }
}

/** Tonal pill used for small inline actions on cards (Cancel, Retry, Open, Stop). [label] as for [OutlinePillButton]. */
@Composable
fun TonalPillButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, tint: Tint = Tint.BLUE, label: String? = null, enabled: Boolean = true) {
    val (bg, fg) = ContinoidTheme.colors.tint(tint)
    FilledTonalButton(
        onClick = onClick, enabled = enabled, modifier = modifier.spokenLabel(label),
        colors = ButtonDefaults.filledTonalButtonColors(containerColor = bg, contentColor = fg),
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
    ) {
        Text(text, style = ContinoidType.label, textAlign = TextAlign.Center, modifier = Modifier.hiddenWhenLabelled(label))
    }
}

/** A button's spoken name when it differs from the word on it. */
private fun Modifier.spokenLabel(label: String?): Modifier = if (label == null) this else semantics { contentDescription = label }

/** The word on a labelled button is not read as well (the label already says it, and more). */
private fun Modifier.hiddenWhenLabelled(label: String?): Modifier = if (label == null) this else clearAndSetSemantics {}

/**
 * Use a high-contrast border on idle fields and the primary color when focused.
 */
@Composable
fun continoidTextFieldColors(container: Color = Color.Transparent): TextFieldColors {
    val colors = ContinoidTheme.colors
    return OutlinedTextFieldDefaults.colors(
        focusedBorderColor = colors.primary,
        unfocusedBorderColor = colors.onSurfaceVariant,
        focusedContainerColor = container,
        unfocusedContainerColor = container,
        cursorColor = colors.primary,
        focusedLabelColor = colors.primary,
        unfocusedLabelColor = colors.onSurfaceVariant,
        focusedPlaceholderColor = colors.onSurfaceVariant,
        unfocusedPlaceholderColor = colors.onSurfaceVariant,
    )
}

/** The edge of a pill-shaped text field (search, the composers): the same 3:1 colour as [continoidTextFieldColors]. */
val fieldBorderColor: Color
    @Composable get() = ContinoidTheme.colors.onSurfaceVariant

/** Status pill (Up to date, Update available). */
@Composable
fun StatusPill(text: String, icon: ImageVector?, tint: Tint) {
    val (bg, fg) = ContinoidTheme.colors.tint(tint)
    Row(
        Modifier.heightIn(min = 24.dp).clip(RoundedCornerShape(12.dp)).background(bg).padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (icon != null) Icon(icon, null, tint = fg, modifier = Modifier.size(14.dp))
        Text(text, style = ContinoidType.smallStrong, color = fg, maxLines = 1)
    }
}

/** Route pill under a device name. */
@Composable
fun RoutePill(state: RingState, label: String? = null, route: dev.continoid.android.connect.ConnectRoute? = null) {
    val colors = ContinoidTheme.colors
    val (bg, fg) = when (state) {
        RingState.CONNECTED -> colors.tintGreen to colors.onTintGreen
        RingState.NEARBY, RingState.CONNECTING -> colors.tintBlue to colors.onTintBlue
        RingState.OFFLINE -> colors.surface3 to colors.onSurfaceVariant
    }
    val icon = when {
        state == RingState.OFFLINE -> ContinoidIcons.WifiOff
        state != RingState.CONNECTED || route == null || route.route == "lan" -> ContinoidIcons.Wifi
        route.route == "vpn" -> ContinoidIcons.VpnLock
        route.route == "direct" -> ContinoidIcons.Public
        else -> ContinoidIcons.Cloud
    }
    Crossfade(state, animationSpec = LocalMotion.current.fadeSpec(), label = "route") { shown ->
        Row(
            Modifier.heightIn(min = 26.dp).clip(RoundedCornerShape(13.dp)).background(bg).padding(start = 8.dp, end = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Icon(icon, null, tint = fg, modifier = Modifier.size(15.dp))
            Text(label ?: ringStateLabel(shown), style = ContinoidType.smallStrong, color = fg, maxLines = 1)
        }
    }
}

@Composable
fun ringStateLabel(state: RingState): String = stringResource(
    when (state) {
        RingState.CONNECTED -> R.string.ring_same_wifi
        RingState.CONNECTING -> R.string.ring_connecting
        RingState.NEARBY -> R.string.ring_nearby
        RingState.OFFLINE -> R.string.ring_offline
    },
)

/** A ring's one-line status: "Reconnecting…" or "Retrying…" while a dropped device is retried, else its route. */
@Composable
fun ringStatusLabel(ring: DeviceRing): String = when {
    ring.state == RingState.CONNECTED && ring.route != null -> connectRouteLabel(ring.route)
    !ring.canRetry -> ringStateLabel(ring.state)
    ring.reconnect?.disconnectedByUser == true -> stringResource(R.string.ring_disconnected_by_you)
    ring.reconnect?.struggling == true -> stringResource(R.string.ring_retrying)
    else -> stringResource(R.string.ring_reconnecting)
}

@Composable
fun ringStateColor(state: RingState): Color {
    val colors = ContinoidTheme.colors
    return when (state) {
        RingState.CONNECTED -> colors.onTintGreen
        RingState.CONNECTING, RingState.NEARBY -> colors.primary
        RingState.OFFLINE -> colors.onSurfaceVariant
    }
}

/** A page's top bar: back, a title, and optional actions. 56 dp tall. */
@Composable
fun PageBar(title: String?, onBack: () -> Unit, actions: @Composable RowScope.() -> Unit = {}) {
    Row(
        Modifier.fillMaxWidth().statusBarsPadding().heightIn(min = 56.dp).padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BarIconButton(ContinoidIcons.ArrowBack, stringResource(R.string.action_back), onBack)
        if (title != null) {
            Text(
                title,
                style = ContinoidType.pageTitle,
                modifier = Modifier.weight(1f).padding(start = 4.dp).semantics { heading() },
                maxLines = if (largeText()) 2 else 1,
                overflow = TextOverflow.Ellipsis,
            )
        } else {
            Spacer(Modifier.weight(1f))
        }
        actions()
    }
}

/** Centered muted note. */
@Composable
fun Note(text: String, modifier: Modifier = Modifier, center: Boolean = false) {
    Text(
        text,
        style = ContinoidType.itemBody,
        color = ContinoidTheme.colors.onSurfaceVariant,
        textAlign = if (center) TextAlign.Center else TextAlign.Start,
        modifier = modifier,
    )
}

/** Gives a composable the content colour of its surrounding surface. */
@Composable
fun WithContentColor(color: Color, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalContentColor provides color, content = content)
}

/** Hides decorative children from accessibility and gives the group one description. */
fun Modifier.describedAs(description: String): Modifier = clearAndSetSemantics { contentDescription = description }

val ScreenWidthCap = 600.dp

fun Modifier.capWidth(): Modifier = widthIn(max = ScreenWidthCap)

/** Large text (font scale 130% or more): rows let titles and details wrap instead of cutting them short. */
@Composable
fun largeText(): Boolean = LocalDensity.current.fontScale >= 1.3f

/**
 * A screen's or card's buttons, end-aligned on one line when they fit ([horizontalArrangement] SpaceBetween puts a
 * link at the start and the main button at the end). When they do not (large text, a long translation) the last ones
 * move to the next line instead of squeezing a button's label away.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ButtonRow(
    modifier: Modifier = Modifier,
    horizontalArrangement: Arrangement.Horizontal = Arrangement.spacedBy(8.dp, Alignment.End),
    content: @Composable () -> Unit,
) {
    FlowRow(
        modifier.fillMaxWidth(),
        horizontalArrangement = horizontalArrangement,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) { content() }
}
