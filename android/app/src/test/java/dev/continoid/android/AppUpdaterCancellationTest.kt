package dev.continoid.android

import android.app.Application
import android.content.Context
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowStatFs

@RunWith(AndroidJUnit4::class)
@Config(sdk = [35], application = Application::class)
class AppUpdaterCancellationTest {
    private val context: Context get() = ApplicationProvider.getApplicationContext()

    @Test
    fun switchingChannelsWaitsForTheOldDownloadBeforeStartingTheNewOne(): Unit = runBlocking {
        assumeTrue(BuildConfig.UPDATE_FEED_BASE_URL.startsWith("https://"))
        val preferences = context.getSharedPreferences("continoid.updates", Context.MODE_PRIVATE)
        preferences.edit().clear().putString("channel", UpdateChannel.BETA.key).commit()
        shadowOf(context.packageManager).setCanRequestPackageInstalls(true)

        // Give the simulated update cache enough space to reach the blocking download.
        ShadowStatFs.registerStats(context.cacheDir.resolve("updates"), 65_536, 32_768, 32_768)

        val betaStarted = CountDownLatch(1)
        val releaseBeta = CountDownLatch(1)
        val betaDisconnected = AtomicBoolean(false)
        val stableStarted = CountDownLatch(1)
        val downloadsOverlapped = AtomicBoolean(false)
        val scope = CoroutineScope(coroutineContext + SupervisorJob())
        val updater = AppUpdater(context, scope) { url ->
            when {
                url.endsWith("/stable.json") -> connection(url, ByteArrayInputStream(feed(UpdateChannel.STABLE)))
                url.endsWith("/beta.json") -> connection(url, ByteArrayInputStream(feed(UpdateChannel.BETA)))
                url == apkUrl(UpdateChannel.BETA) -> connection(url, object : InputStream() {
                    override fun read(): Int {
                        betaStarted.countDown()
                        check(releaseBeta.await(10, TimeUnit.SECONDS))
                        return -1
                    }
                }) { betaDisconnected.set(true) }
                url == apkUrl(UpdateChannel.STABLE) -> {
                    downloadsOverlapped.set(!betaDisconnected.get())
                    stableStarted.countDown()
                    connection(url, ByteArrayInputStream(byteArrayOf(1)))
                }
                else -> error("Unexpected URL")
            }
        }

        suspend fun waitFor(latch: CountDownLatch) {
            while (latch.count != 0L) delay(10)
        }

        try {
            updater.checkNow()
            withTimeout(5_000) { updater.state.first { it.available?.channel == UpdateChannel.BETA } }
            updater.install()
            withTimeout(5_000) { waitFor(betaStarted) }
            updater.setChannel(UpdateChannel.STABLE)
            withTimeout(5_000) { updater.state.first { it.available?.channel == UpdateChannel.STABLE } }
            updater.install()
            assertNull(withTimeoutOrNull(300) { waitFor(stableStarted) })

            releaseBeta.countDown()
            withTimeout(5_000) { waitFor(stableStarted) }
            val state = withTimeout(5_000) { updater.state.first { it.error == UpdateError.SAFETY } }
            assertFalse(downloadsOverlapped.get())
            assertTrue(betaDisconnected.get())
            assertNull(state.downloadProgress)
            assertFalse(state.installing)
            assertFalse(state.readyToInstall)
        } finally {
            releaseBeta.countDown()
            scope.coroutineContext[Job]!!.cancelAndJoin()
        }
    }

    @Test
    fun switchingChannelsKeepsTheInstallerConfirmationUntilItFinishes(): Unit = runBlocking {
        assumeTrue(BuildConfig.UPDATE_FEED_BASE_URL.startsWith("https://"))
        context.getSharedPreferences("continoid.updates", Context.MODE_PRIVATE).edit()
            .clear().putString("channel", UpdateChannel.BETA.key).commit()
        val scope = CoroutineScope(coroutineContext + SupervisorJob())
        val updater = AppUpdater(context, scope) { url ->
            val channel = if (url.endsWith("/beta.json")) UpdateChannel.BETA else UpdateChannel.STABLE
            connection(url, ByteArrayInputStream(feed(channel)))
        }
        updater.isForeground = { true }
        try {
            updater.checkNow()
            withTimeout(5_000) { updater.state.first { it.available?.channel == UpdateChannel.BETA } }
            updater.onInstallNeedsConfirmation(Intent())
            updater.setChannel(UpdateChannel.STABLE)
            updater.checkNow()
            delay(100)
            assertTrue(updater.state.value.awaitingConfirmation)
            assertEquals(UpdateChannel.BETA, updater.state.value.available?.channel)
            updater.onInstallFinished(UpdateError.CANCELLED)
            assertNull(updater.state.value.available)
            val selected = withTimeout(5_000) { updater.state.first { it.available?.channel == UpdateChannel.STABLE } }
            assertEquals(UpdateChannel.STABLE, selected.available?.channel)
        } finally {
            scope.coroutineContext[Job]!!.cancelAndJoin()
        }
    }

    private fun apkUrl(channel: UpdateChannel): String = "${BuildConfig.UPDATE_ASSET_URL_PREFIX}test/${channel.key}.apk"

    private fun feed(channel: UpdateChannel): ByteArray {
        val version = if (channel == UpdateChannel.BETA) "99.0.0-beta.1" else "99.0.0"
        val build = BuildConfig.VERSION_CODE.toLong() + channel.ordinal + 1
        return JSONObject().put("schema", 1).put("app", context.packageName).put("channel", channel.key)
            .put("android", JSONObject().put("versionName", version).put("versionCode", build)
                .put("url", apkUrl(channel)).put("sha256", "0".repeat(64)).put("size", 1))
            .toString().toByteArray()
    }

    private fun connection(url: String, input: InputStream, onDisconnect: () -> Unit = {}): HttpURLConnection =
        object : HttpURLConnection(URL(url)) {
            override fun connect() = Unit
            override fun disconnect() = onDisconnect()
            override fun usingProxy() = false
            override fun getResponseCode() = HTTP_OK
            override fun getInputStream() = input
        }
}
