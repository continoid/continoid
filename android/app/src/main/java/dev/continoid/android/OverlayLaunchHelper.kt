package dev.continoid.android

import android.app.ActivityOptions
import android.app.KeyguardManager
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.TextView

/**
 * Brief visible overlay pill for Android 16 (API 36) background activity launch (BAL) exemption
 * (`callingUidHasNonAppVisibleWindow`). Android 16 ignores invisible 1x1 0-alpha overlays, so
 * VoIP Answer buttons and auto-opened links show a compact translucent pill for ~120 ms before
 * launching, then auto-remove it.
 */
internal object OverlayLaunchHelper {
    private const val FRAME_COMMIT_DELAY_MS = 120L
    private const val AUTO_REMOVE_DELAY_MS = 1_400L

    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile private var activePill: View? = null
    private var removeRunnable: Runnable? = null

    /** True when the screen is interactive and unlocked. */
    fun isUnlocked(context: Context): Boolean {
        val power = context.getSystemService(PowerManager::class.java)
        val keyguard = context.getSystemService(KeyguardManager::class.java)
        return (power?.isInteractive == true) && (keyguard?.isKeyguardLocked == false)
    }

    /** True when drawing a visible overlay pill is permitted and the phone is unlocked. */
    fun canShowOverlayPill(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            Settings.canDrawOverlays(context) &&
            isUnlocked(context)

    /** ActivityOptions bundle granting background activity start permission on API 34+. */
    fun backgroundActivityStartOptions(): Bundle? = when {
        Build.VERSION.SDK_INT >= 36 -> ActivityOptions.makeBasic()
            .setPendingIntentBackgroundActivityStartMode(ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOW_ALWAYS)
            .toBundle()
        Build.VERSION.SDK_INT >= 34 -> ActivityOptions.makeBasic()
            .setPendingIntentBackgroundActivityStartMode(ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
            .toBundle()
        else -> null
    }

    /**
     * Shows a brief visible pill on the main thread when unlocked and overlay access is granted,
     * waits for a committed frame, then calls [onLaunch] with [backgroundActivityStartOptions].
     * Otherwise calls [onLaunch] right away. Never logs [label] contents.
     */
    fun launchWithPill(context: Context, label: String, onLaunch: (Bundle?) -> Unit) {
        val appContext = context.applicationContext
        val options = backgroundActivityStartOptions()
        if (!canShowOverlayPill(appContext)) {
            mainHandler.post { onLaunch(options) }
            return
        }
        mainHandler.post {
            val wm = appContext.getSystemService(WindowManager::class.java)
            removeRunnable?.let { mainHandler.removeCallbacks(it) }
            activePill?.let { previous -> runCatching { wm?.removeViewImmediate(previous) } }
            activePill = null

            val density = appContext.resources.displayMetrics.density
            val pill = TextView(appContext).apply {
                text = label.take(64)
                setTextColor(Color.WHITE)
                textSize = 13f
                setPadding(
                    (16 * density).toInt(),
                    (9 * density).toInt(),
                    (16 * density).toInt(),
                    (9 * density).toInt(),
                )
                background = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = 24 * density
                    setColor(0xE81C222B.toInt())
                    setStroke((1 * density).toInt(), 0x44FFFFFF)
                }
                alpha = 0.94f
                elevation = 8 * density
                setOnClickListener {
                    removeRunnable?.let { mainHandler.removeCallbacks(it) }
                    runCatching { wm?.removeViewImmediate(this) }
                    if (activePill === this) activePill = null
                }
            }

            if (wm != null) {
                runCatching {
                    val params = WindowManager.LayoutParams(
                        WindowManager.LayoutParams.WRAP_CONTENT,
                        WindowManager.LayoutParams.WRAP_CONTENT,
                        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
                        PixelFormat.TRANSLUCENT,
                    ).apply {
                        gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                        y = (48 * density).toInt()
                    }
                    wm.addView(pill, params)
                    activePill = pill
                }.onFailure {
                    ContinoidLogging.i(LogCategory.NOTIFICATIONS, "overlay pill not shown (${it.javaClass.simpleName})")
                }
            }

            val remover = Runnable {
                runCatching { wm?.removeViewImmediate(pill) }
                if (activePill === pill) activePill = null
            }
            removeRunnable = remover

            mainHandler.postDelayed({
                onLaunch(options)
                mainHandler.postDelayed(remover, AUTO_REMOVE_DELAY_MS)
            }, FRAME_COMMIT_DELAY_MS)
        }
    }
}
