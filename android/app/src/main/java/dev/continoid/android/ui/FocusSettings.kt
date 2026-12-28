package dev.continoid.android.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import dev.continoid.android.R
import dev.continoid.android.focus.PhoneQuietStatus
import dev.continoid.android.focus.RingerMode

/** Settings > Notifications > Focus sync & Phone quiet controls. */
data class FocusSettingsState(
    /** Share Do Not Disturb with Macs: this phone's Do Not Disturb turns on the Mac's Focus. */
    val share: Boolean = false,
    /** Follow the Mac's Focus: the Mac's Focus turns on Do Not Disturb here. */
    val follow: Boolean = false,
    /** Android lets Continoid change Do Not Disturb (Do Not Disturb access). */
    val access: Boolean = false,
    /** Live DND / ringer silence state reported to Macs for phone_quiet_draft1. */
    val phoneQuietStatus: PhoneQuietStatus? = null,
)

class FocusSettingsActions(
    val setShare: (Boolean) -> Unit = {},
    /** Turning Follow on without access also opens Android's Do Not Disturb access page. */
    val setFollow: (Boolean) -> Unit = {},
    val openAccess: () -> Unit = {},
    val turnOffPhoneQuiet: () -> Unit = {},
)

/** Share, Follow, Quiet phone from Mac, live status, policy access, and per-Mac chips. */
internal fun GroupScope.focusRows(
    state: FocusSettingsState,
    actions: FocusSettingsActions,
    sync: dev.continoid.android.sync.SyncUiState = dev.continoid.android.sync.SyncUiState(),
    syncActions: SyncSettingsActions = SyncSettingsActions(),
    phoneQuietOn: Boolean = false,
    setPhoneQuiet: (Boolean) -> Unit = {},
    deviceChips: (GroupScope.() -> Unit)? = null,
) {
    row { shape ->
        SwitchRow(
            shape, stringResource(R.string.focus_follow_title), stringResource(R.string.focus_follow_detail),
            ContinoidIcons.Bedtime, if (state.follow) Tint.PURPLE else Tint.NEUTRAL, state.follow, actions.setFollow,
            synced = sync.syncs(dev.continoid.android.sync.SyncKey.FOCUS_FOLLOW),
        )
    }
    syncRows(dev.continoid.android.sync.SyncKey.FOCUS_FOLLOW, sync, syncActions)
    if (state.follow) {
        row { shape -> FocusAccessRow(shape, state, actions) }
        row { Note(stringResource(R.string.focus_follow_mac_setup), Modifier.padding(12.dp)) }
    }
    row { shape ->
        SwitchRow(
            shape, stringResource(R.string.focus_share_title), stringResource(R.string.focus_share_detail),
            ContinoidIcons.LaptopMac, if (state.share) Tint.PURPLE else Tint.NEUTRAL, state.share, actions.setShare,
            synced = sync.syncs(dev.continoid.android.sync.SyncKey.FOCUS_SHARE),
        )
    }
    syncRows(dev.continoid.android.sync.SyncKey.FOCUS_SHARE, sync, syncActions)
    if (state.share) {
        row { Note(stringResource(R.string.focus_share_mac_setup), Modifier.padding(12.dp)) }
    }
    row { shape ->
        SwitchRow(
            shape, stringResource(R.string.phone_quiet_title), stringResource(R.string.phone_quiet_detail),
            ContinoidIcons.Bedtime, if (phoneQuietOn) Tint.PURPLE else Tint.NEUTRAL, phoneQuietOn, setPhoneQuiet,
        )
    }
    val quietStatus = state.phoneQuietStatus
    if (phoneQuietOn && quietStatus != null) {
        row { shape -> PhoneQuietStatusRow(shape, quietStatus, actions.turnOffPhoneQuiet) }
    }
    if (phoneQuietOn && !state.follow) {
        row { shape -> FocusAccessRow(shape, state, actions) }
    }
    deviceChips?.invoke(this)
}

@Composable
private fun PhoneQuietStatusRow(
    shape: androidx.compose.ui.graphics.Shape,
    status: PhoneQuietStatus,
    onTurnOff: () -> Unit,
) {
    val active = status.dndActive || status.ringerMode != RingerMode.NORMAL
    val owned = status.dndOwned || status.silenceOwned
    ListRow(
        shape,
        stringResource(R.string.phone_quiet_status_title),
        phoneQuietSummary(status),
        ContinoidIcons.Notifications,
        if (active) Tint.PURPLE else Tint.NEUTRAL,
        searchable = false,
    ) {
        if (owned) {
            TonalPillButton(stringResource(R.string.phone_quiet_turn_off), onTurnOff)
        }
    }
}

@Composable
private fun phoneQuietSummary(status: PhoneQuietStatus): String = when {
    status.dndActive && status.dndOwned && status.dndRemainingMs != null ->
        stringResource(R.string.phone_quiet_dnd_timed, formatRemainingDuration(status.dndRemainingMs))
    status.dndActive && status.dndOwned -> stringResource(R.string.phone_quiet_dnd_owned)
    status.dndActive -> stringResource(R.string.phone_quiet_dnd_active)
    status.ringerMode != RingerMode.NORMAL && status.silenceOwned && status.silenceRemainingMs != null ->
        stringResource(R.string.phone_quiet_silence_timed, formatRemainingDuration(status.silenceRemainingMs))
    status.ringerMode == RingerMode.SILENT -> stringResource(R.string.phone_quiet_silence_silent)
    status.ringerMode == RingerMode.VIBRATE -> stringResource(R.string.phone_quiet_silence_vibrate)
    else -> stringResource(R.string.phone_quiet_status_normal)
}

@Composable
private fun formatRemainingDuration(remainingMs: Long): String {
    val totalSeconds = ((remainingMs + 999L) / 1000L).coerceAtLeast(1L)
    return if (totalSeconds >= 60L) {
        val minutes = (totalSeconds + 59L) / 60L
        stringResource(R.string.phone_quiet_remaining_minutes, minutes)
    } else {
        stringResource(R.string.phone_quiet_remaining_seconds, totalSeconds)
    }
}

@Composable
private fun FocusAccessRow(
    shape: androidx.compose.ui.graphics.Shape,
    state: FocusSettingsState,
    actions: FocusSettingsActions,
) {
    val detailRes = when {
        state.access -> R.string.focus_access_on
        state.follow -> R.string.focus_access_off
        else -> R.string.phone_quiet_access_off
    }
    ListRow(
        shape, stringResource(R.string.focus_access_title),
        stringResource(detailRes),
        ContinoidIcons.Shield, if (state.access) Tint.GREEN else Tint.NEUTRAL,
        detailWarning = !state.access,
        onClick = actions.openAccess,
        stackActionAtLargeText = true,
    ) {
        if (state.access) {
            androidx.compose.material3.Icon(ContinoidIcons.OpenInNew, null, tint = dev.continoid.android.ui.theme.ContinoidTheme.colors.onSurfaceVariant)
        } else {
            TonalPillButton(stringResource(R.string.action_enable), actions.openAccess)
        }
    }
}
