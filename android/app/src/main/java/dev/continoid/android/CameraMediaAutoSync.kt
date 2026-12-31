package dev.continoid.android

import android.Manifest
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import kotlin.math.abs

private const val CAMERA_FOLDER_PREFIX = "dcim/camera"
private const val CAMERA_DATE_TAKEN_AGREEMENT_MILLIS = 5_000L

/** One camera photo or video row from MediaStore. */
internal data class CameraMediaRow(
    val id: Long,
    val isVideo: Boolean,
    val relativePath: String?,
    val bucket: String?,
    val dataPath: String?,
    val dateAddedSeconds: Long,
    val dateTakenMillis: Long,
    val size: Long,
    val pending: Boolean,
) {
    val inCameraFolder: Boolean get() = isCameraMediaFolder(relativePath, bucket, dataPath)
    val ready: Boolean get() = !pending && size > 0
    val uri: Uri
        get() = ContentUris.withAppendedId(
            if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            id,
        )

    val timeMillis: Long
        get() {
            val added = dateAddedSeconds * 1000
            return when {
                added <= 0 -> dateTakenMillis
                dateTakenMillis > 0 && abs(dateTakenMillis - added) <= CAMERA_DATE_TAKEN_AGREEMENT_MILLIS -> dateTakenMillis
                else -> added
            }
        }
}

/** Matches `DCIM/Camera` (and subfolders) case-insensitively across Android 8–16 path columns. */
internal fun isCameraMediaFolder(relativePath: String?, bucket: String?, dataPath: String?): Boolean {
    fun normalize(path: String?) = path.orEmpty().replace('\\', '/').trim('/').lowercase()
    val rel = normalize(relativePath)
    if (rel == CAMERA_FOLDER_PREFIX || rel.startsWith("$CAMERA_FOLDER_PREFIX/")) return true
    if (bucket?.trim()?.equals("Camera", ignoreCase = true) == true) {
        if (rel.isEmpty() && dataPath.isNullOrBlank()) return true
    }
    val data = normalize(dataPath)
    if (data.contains("/$CAMERA_FOLDER_PREFIX/")) return true
    return false
}

/** Camera media added since [sinceMillis] that were not seen yet, oldest first, capped at [maxItems]. */
internal fun newCameraMedia(
    rows: List<CameraMediaRow>,
    seen: Set<Pair<Boolean, Long>>,
    sinceMillis: Long,
    maxItems: Int = 20,
): List<CameraMediaRow> = rows
    .filter { it.inCameraFolder && it.ready && (it.isVideo to it.id) !in seen && it.timeMillis >= sinceMillis }
    .sortedWith(compareBy({ it.timeMillis }, { it.isVideo }, { it.id }))
    .take(maxItems)

internal fun interface CameraMediaSource {
    fun recentMedia(sinceMillis: Long, includeVideos: Boolean): List<CameraMediaRow>
}

internal class MediaStoreCameraMediaSource(private val resolver: ContentResolver) : CameraMediaSource {
    override fun recentMedia(sinceMillis: Long, includeVideos: Boolean): List<CameraMediaRow> {
        val images = queryCollection(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, isVideo = false, sinceMillis = sinceMillis)
        val videos = if (includeVideos) {
            queryCollection(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, isVideo = true, sinceMillis = sinceMillis)
        } else {
            emptyList()
        }
        return images + videos
    }

    private fun queryCollection(collection: Uri, isVideo: Boolean, sinceMillis: Long): List<CameraMediaRow> {
        val projection = buildList {
            add(MediaStore.MediaColumns._ID)
            add(MediaStore.MediaColumns.DATE_ADDED)
            add(MediaStore.MediaColumns.DATE_TAKEN)
            add(MediaStore.MediaColumns.SIZE)
            add(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
            if (Build.VERSION.SDK_INT >= 29) {
                add(MediaStore.MediaColumns.RELATIVE_PATH)
                add(MediaStore.MediaColumns.IS_PENDING)
            } else {
                @Suppress("DEPRECATION")
                add(MediaStore.MediaColumns.DATA)
            }
        }.toTypedArray()
        val selection = "${MediaStore.MediaColumns.DATE_ADDED} >= ?"
        val args = arrayOf((sinceMillis / 1000).toString())
        val order = "${MediaStore.MediaColumns.DATE_ADDED} DESC, ${MediaStore.MediaColumns._ID} DESC"
        val limit = 25
        val cursor = if (Build.VERSION.SDK_INT >= 30) {
            resolver.query(
                collection,
                projection,
                Bundle().apply {
                    putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
                    putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
                    putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, order)
                    putInt(ContentResolver.QUERY_ARG_LIMIT, limit)
                    putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE)
                },
                null,
            )
        } else {
            @Suppress("DEPRECATION")
            val uri = if (Build.VERSION.SDK_INT == 29) MediaStore.setIncludePending(collection) else collection
            resolver.query(uri, projection, selection, args, order)
        }
        return cursor?.use { c ->
            buildList { while (c.moveToNext() && size < limit) add(c.toCameraMediaRow(isVideo)) }
        }.orEmpty()
    }

    private fun Cursor.toCameraMediaRow(isVideo: Boolean): CameraMediaRow {
        fun long(column: String): Long = getColumnIndex(column).takeIf { it >= 0 && !isNull(it) }?.let(::getLong) ?: 0L
        fun string(column: String): String? = getColumnIndex(column).takeIf { it >= 0 && !isNull(it) }?.let(::getString)
        @Suppress("DEPRECATION")
        val data = if (Build.VERSION.SDK_INT < 29) string(MediaStore.MediaColumns.DATA) else null
        return CameraMediaRow(
            id = long(MediaStore.MediaColumns._ID),
            isVideo = isVideo,
            relativePath = if (Build.VERSION.SDK_INT >= 29) string(MediaStore.MediaColumns.RELATIVE_PATH) else null,
            bucket = string(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME),
            dataPath = data,
            dateAddedSeconds = long(MediaStore.MediaColumns.DATE_ADDED),
            dateTakenMillis = long(MediaStore.MediaColumns.DATE_TAKEN),
            size = long(MediaStore.MediaColumns.SIZE),
            pending = Build.VERSION.SDK_INT >= 29 && long(MediaStore.MediaColumns.IS_PENDING) != 0L,
        )
    }
}

/**
 * Watches `DCIM/Camera` for new photos and videos while `cameraMediaAutoSyncEnabled` is on and
 * forwards each one through the selected Mac's normal file transfer queue. Local-only, never synced.
 */
internal class CameraMediaAutoSyncWatcher(
    private val context: Context,
    private val enabled: () -> Boolean,
    private val onMedia: (CameraMediaRow) -> Unit,
    private val source: CameraMediaSource = MediaStoreCameraMediaSource(context.contentResolver),
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val resolver = context.contentResolver
    private val handler = Handler(Looper.getMainLooper())
    private var observing = false
    private var active = false
    private var baselineMillis = 0L
    private val seen = mutableMapOf<Pair<Boolean, Long>, Long>()

    private val observer = object : ContentObserver(handler) {
        override fun onChange(selfChange: Boolean, uri: Uri?) {
            handler.removeCallbacks(checkRunnable)
            handler.postDelayed(checkRunnable, DEBOUNCE_MILLIS)
        }
    }
    private val checkRunnable = Runnable { check() }

    fun start() {
        if (observing) return
        observing = true
        resolver.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, observer)
        resolver.registerContentObserver(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, observer)
        if (enabled()) reset() else active = false
    }

    fun stop() {
        if (!observing) return
        observing = false
        active = false
        handler.removeCallbacks(checkRunnable)
        resolver.unregisterContentObserver(observer)
        seen.clear()
    }

    fun refresh() {
        if (enabled() && !active) reset() else if (!enabled()) {
            active = false
            seen.clear()
        }
    }

    private fun hasVideoAccess(): Boolean = when {
        Build.VERSION.SDK_INT >= 33 ->
            context.checkSelfPermission(Manifest.permission.READ_MEDIA_VIDEO) == PackageManager.PERMISSION_GRANTED
        else ->
            context.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
    }

    private fun reset() {
        active = enabled()
        baselineMillis = now()
        seen.clear()
        runCatching { source.recentMedia(baselineMillis - CLOCK_SKEW_MILLIS, includeVideos = hasVideoAccess()) }
            .getOrDefault(emptyList())
            .forEach { seen[it.isVideo to it.id] = it.timeMillis }
    }

    private fun check() {
        if (!observing || !enabled()) {
            active = false
            return
        }
        val photosOk = PhotoPermissions.access(context) == PhotoAccess.FULL
        val videosOk = hasVideoAccess()
        if (!photosOk && !videosOk) return
        if (!active) {
            reset()
            return
        }
        val since = maxOf(baselineMillis, now() - RECENT_WINDOW_MILLIS)
        val rows = runCatching { source.recentMedia(since - CLOCK_SKEW_MILLIS, includeVideos = videosOk) }
            .getOrElse { return }
            .filter { if (it.isVideo) videosOk else photosOk }
        seen.values.removeAll { it < since }
        for (row in newCameraMedia(rows, seen.keys, since, maxItems = MAX_PER_SCAN)) {
            seen[row.isVideo to row.id] = row.timeMillis
            onMedia(row)
        }
    }

    private companion object {
        const val CLOCK_SKEW_MILLIS = 5_000L
        const val RECENT_WINDOW_MILLIS = 120_000L
        const val DEBOUNCE_MILLIS = 1_500L
        const val MAX_PER_SCAN = 20
    }
}
