package dev.continoid.android

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.res.stringResource
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow

/**
 * Photo access for Settings > Clipboard > Show Send last screen capture, asked from the app: when the switch
 * is turned on. Selected photos work for the manual action. Automatic sharing needs full access.
 * Create it before the activity starts.
 */
internal class ScreenshotAccessController(
    private val activity: ComponentActivity,
    private val settings: () -> ContinoidSettings,
) {
    enum class Prompt { PARTIAL, BLOCKED }

    /** The dialog to show, if any. */
    var prompt by mutableStateOf<Prompt?>(null)
        private set

    private val mutableMessages = MutableSharedFlow<String>(extraBufferCapacity = 4)

    /** One-off explanations for the snackbar. */
    val messages: Flow<String> = mutableMessages.asSharedFlow()

    private var enabling = false

    /** The person went to the system Settings from the dialog: full access on return turns the setting on. */
    private var enableOnReturn = false

    /** Which switch asked for access last: the auto-sync switch rather than Show Send last screen capture. */
    private var enablingAutoSync = false
    private var promptForAutoSync = false
    private var returnAutoSync = false

    private val launcher = activity.registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { onAnswer() }

    private fun access() = PhotoPermissions.access(activity)

    /** The Settings switch. */
    fun setEnabled(on: Boolean) {
        if (!on) {
            settings().setScreenshotSendEnabled(false)
            return
        }
        when (access()) {
            PhotoAccess.FULL, PhotoAccess.PARTIAL -> settings().setScreenshotSendEnabled(true)
            PhotoAccess.NONE -> {
                enabling = true
                launcher.launch(PhotoPermissions.request)
            }
        }
    }

    /** Clipboard > Send screenshots automatically: the same photo access, its own switch. */
    fun setAutoSync(on: Boolean) {
        if (!on) {
            settings().setScreenshotAutoSyncEnabled(false)
            return
        }
        when (access()) {
            PhotoAccess.FULL -> settings().setScreenshotAutoSyncEnabled(true)
            PhotoAccess.PARTIAL -> {
                promptForAutoSync = true
                prompt = Prompt.PARTIAL
            }
            PhotoAccess.NONE -> {
                enablingAutoSync = true
                launcher.launch(PhotoPermissions.request)
            }
        }
    }

    private fun onAnswer() {
        val fromSwitch = enabling || enablingAutoSync
        val autoSync = enablingAutoSync
        enabling = false
        enablingAutoSync = false
        when (access()) {
            PhotoAccess.FULL -> if (fromSwitch) {
                if (autoSync) settings().setScreenshotAutoSyncEnabled(true) else settings().setScreenshotSendEnabled(true)
            }
            PhotoAccess.PARTIAL -> {
                if (autoSync) {
                    settings().setScreenshotAutoSyncEnabled(false)
                    promptForAutoSync = true
                    prompt = Prompt.PARTIAL
                } else if (fromSwitch) {
                    settings().setScreenshotSendEnabled(true)
                }
            }
            PhotoAccess.NONE -> {
                if (autoSync) settings().setScreenshotAutoSyncEnabled(false) else settings().setScreenshotSendEnabled(false)
                // Turned on again after "Don't ask again": Android shows nothing, so offer its Settings.
                if (fromSwitch && !activity.shouldShowRequestPermissionRationale(PhotoPermissions.main)) {
                    promptForAutoSync = autoSync
                    prompt = Prompt.BLOCKED
                } else {
                    mutableMessages.tryEmit(activity.getString(R.string.screenshot_off_denied))
                }
            }
        }
    }

    fun openSettings() {
        prompt = null
        enableOnReturn = true
        returnAutoSync = promptForAutoSync
        promptForAutoSync = false
        activity.startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null)),
        )
    }

    fun dismiss() {
        prompt = null
    }

    /** From the activity's onResume. */
    fun onResume() {
        if (!enableOnReturn) return
        enableOnReturn = false
        val access = access()
        if (returnAutoSync) {
            if (access == PhotoAccess.FULL) settings().setScreenshotAutoSyncEnabled(true)
        } else if (access != PhotoAccess.NONE) {
            settings().setScreenshotSendEnabled(true)
        }
        returnAutoSync = false
    }


}

@Composable
internal fun ScreenshotAccessDialog(controller: ScreenshotAccessController) {
    val prompt = controller.prompt ?: return
    AlertDialog(
        onDismissRequest = controller::dismiss,
        title = { Text(stringResource(R.string.screenshot_access_title)) },
        text = {
            Text(
                stringResource(
                    if (prompt == ScreenshotAccessController.Prompt.PARTIAL) R.string.screenshot_access_partial else R.string.screenshot_access_blocked,
                ),
            )
        },
        confirmButton = { Button(onClick = controller::openSettings) { Text(stringResource(R.string.screenshot_access_open_settings)) } },
        dismissButton = { TextButton(onClick = controller::dismiss) { Text(stringResource(R.string.screenshot_access_not_now)) } },
    )
}
