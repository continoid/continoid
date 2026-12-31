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
 * Photo access for Settings > Clipboard > Send a fresh screenshot, asked from the app: when the switch
 * is turned on. Denied turns the
 * setting off and says why; selected photos only (Android 14+) cannot see new screenshots, so the
 * setting goes off and a dialog offers the system Settings. Create it before the activity starts.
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

    /** Which switch asked for access last: auto-sync screenshots, auto-sync camera media, or Send a fresh screenshot. */
    private var enablingAutoSync = false
    private var enablingCameraAutoSync = false
    private var promptForAutoSync = false
    private var promptForCameraAutoSync = false
    private var returnAutoSync = false
    private var returnCameraAutoSync = false

    private val launcher = activity.registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { onAnswer() }

    private fun access() = PhotoPermissions.access(activity)

    /** The Settings switch. */
    fun setEnabled(on: Boolean) {
        if (!on) {
            settings().setScreenshotSendEnabled(false)
            return
        }
        when (access()) {
            PhotoAccess.FULL -> settings().setScreenshotSendEnabled(true)
            PhotoAccess.PARTIAL -> prompt = Prompt.PARTIAL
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

    /** Files > Send camera photos and videos automatically: asks for full photo and video access. */
    fun setCameraAutoSync(on: Boolean) {
        if (!on) {
            settings().setCameraMediaAutoSyncEnabled(false)
            return
        }
        val videoGranted = if (android.os.Build.VERSION.SDK_INT >= 33) {
            activity.checkSelfPermission(android.Manifest.permission.READ_MEDIA_VIDEO) == android.content.pm.PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        when {
            access() == PhotoAccess.FULL && videoGranted -> settings().setCameraMediaAutoSyncEnabled(true)
            access() == PhotoAccess.PARTIAL -> {
                promptForCameraAutoSync = true
                prompt = Prompt.PARTIAL
            }
            else -> {
                enablingCameraAutoSync = true
                val perms = if (android.os.Build.VERSION.SDK_INT >= 33) {
                    PhotoPermissions.request + android.Manifest.permission.READ_MEDIA_VIDEO
                } else {
                    PhotoPermissions.request
                }
                launcher.launch(perms)
            }
        }
    }

    private fun onAnswer() {
        val fromSwitch = enabling || enablingAutoSync || enablingCameraAutoSync
        val autoSync = enablingAutoSync
        val cameraAutoSync = enablingCameraAutoSync
        enabling = false
        enablingAutoSync = false
        enablingCameraAutoSync = false
        when (access()) {
            PhotoAccess.FULL -> if (fromSwitch) {
                when {
                    cameraAutoSync -> settings().setCameraMediaAutoSyncEnabled(true)
                    autoSync -> settings().setScreenshotAutoSyncEnabled(true)
                    else -> settings().setScreenshotSendEnabled(true)
                }
            }
            PhotoAccess.PARTIAL -> {
                when {
                    cameraAutoSync -> settings().setCameraMediaAutoSyncEnabled(false)
                    autoSync -> settings().setScreenshotAutoSyncEnabled(false)
                    else -> settings().setScreenshotSendEnabled(false)
                }
                promptForAutoSync = autoSync
                promptForCameraAutoSync = cameraAutoSync
                prompt = Prompt.PARTIAL
            }
            PhotoAccess.NONE -> {
                when {
                    cameraAutoSync -> settings().setCameraMediaAutoSyncEnabled(false)
                    autoSync -> settings().setScreenshotAutoSyncEnabled(false)
                    else -> settings().setScreenshotSendEnabled(false)
                }
                // Turned on again after "Don't ask again": Android shows nothing, so offer its Settings.
                if (fromSwitch && !activity.shouldShowRequestPermissionRationale(PhotoPermissions.main)) {
                    promptForAutoSync = autoSync
                    promptForCameraAutoSync = cameraAutoSync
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
        returnCameraAutoSync = promptForCameraAutoSync
        promptForAutoSync = false
        promptForCameraAutoSync = false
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
        if (access() == PhotoAccess.FULL) {
            when {
                returnCameraAutoSync -> settings().setCameraMediaAutoSyncEnabled(true)
                returnAutoSync -> settings().setScreenshotAutoSyncEnabled(true)
                else -> settings().setScreenshotSendEnabled(true)
            }
        }
        returnAutoSync = false
        returnCameraAutoSync = false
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
