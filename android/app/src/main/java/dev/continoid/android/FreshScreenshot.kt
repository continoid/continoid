package dev.continoid.android

import android.Manifest
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import kotlin.math.abs

/** DATE_TAKEN is used (it has milliseconds) only when it agrees with DATE_ADDED this closely. */
private const val DATE_TAKEN_AGREEMENT_MILLIS = 5_000L

/** One MediaStore image row, only the columns the choice needs. */
internal data class ScreenshotRow(
    val id: Long,
    /** RELATIVE_PATH (Android 10+), for example "DCIM/Screenshots/". */
    val relativePath: String?,
    /** BUCKET_DISPLAY_NAME, for example "Screenshots". */
    val bucket: String?,
    /** DATA (Android 9 and older), the file path. */
    val dataPath: String?,
    val dateAddedSeconds: Long,
    val dateTakenMillis: Long,
    val size: Long,
    val pending: Boolean,
    val mime: String?,
    val name: String?,
) {
    val inScreenshotsFolder: Boolean get() = isScreenshotsFolder(relativePath, bucket, dataPath)

    /** When it was taken: DATE_TAKEN when it agrees with DATE_ADDED (EXIF can carry a wrong zone), else DATE_ADDED. */
    val timeMillis: Long
        get() {
            val added = dateAddedSeconds * 1000
            return when {
                added <= 0 -> dateTakenMillis
                dateTakenMillis > 0 && abs(dateTakenMillis - added) <= DATE_TAKEN_AGREEMENT_MILLIS -> dateTakenMillis
                else -> added
            }
        }

    /** Written: not pending and has bytes. */
    val ready: Boolean get() = !pending && size > 0
}

/**
 * Screenshots folders: DCIM/Screenshots, Pictures/Screenshots (OxygenOS uses either), any path
 * segment or bucket named "Screenshots", matched case-insensitively.
 */
internal fun isScreenshotsFolder(relativePath: String?, bucket: String?, dataPath: String?): Boolean {
    fun segments(path: String?) = path.orEmpty().split('/', '\\').filter(String::isNotEmpty)
    if (bucket?.trim()?.equals(SCREENSHOTS, ignoreCase = true) == true) return true
    if (segments(relativePath).any { it.equals(SCREENSHOTS, ignoreCase = true) }) return true
    // DATA ends with the file name: only its folders count.
    return segments(dataPath).dropLast(1).any { it.equals(SCREENSHOTS, ignoreCase = true) }
}

private const val SCREENSHOTS = "Screenshots"

/** Recent screenshot candidates for automatic sending. */
internal fun interface ScreenshotSource {
    fun recentImages(sinceMillis: Long): List<ScreenshotRow>
}

internal fun screenshotImageUri(id: Long): Uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)

/** Photo access for Show Send last screen capture: Android 14+ can grant selected photos only. */
enum class PhotoAccess { FULL, PARTIAL, NONE }

internal object PhotoPermissions {
    /** What to ask for. On 14+ the selected-photos permission is declared too, so partial access is reported, not hidden. */
    val request: Array<String>
        get() = when {
            Build.VERSION.SDK_INT >= 34 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES)
            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }

    /** The permission whose rationale flag tells a first "Don't allow" from "don't ask again". */
    val main: String
        get() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES else Manifest.permission.READ_EXTERNAL_STORAGE

    fun access(context: Context): PhotoAccess {
        fun granted(permission: String) = context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        return when {
            granted(main) -> PhotoAccess.FULL
            Build.VERSION.SDK_INT >= 34 && granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) -> PhotoAccess.PARTIAL
            else -> PhotoAccess.NONE
        }
    }
}

/** MediaStore images, newest first; pending rows included on Android 11+ where the provider shows them. */
internal class MediaStoreScreenshotSource(private val resolver: ContentResolver) : ScreenshotSource {
    private val collection: Uri = MediaStore.Images.Media.EXTERNAL_CONTENT_URI

    private val projection: Array<String> = buildList {
        add(MediaStore.Images.Media._ID)
        add(MediaStore.Images.Media.DATE_ADDED)
        add(MediaStore.Images.Media.DATE_TAKEN)
        add(MediaStore.Images.Media.SIZE)
        add(MediaStore.Images.Media.MIME_TYPE)
        add(MediaStore.Images.Media.DISPLAY_NAME)
        add(MediaStore.Images.Media.BUCKET_DISPLAY_NAME)
        if (Build.VERSION.SDK_INT >= 29) {
            add(MediaStore.Images.Media.RELATIVE_PATH)
            add(MediaStore.Images.Media.IS_PENDING)
        } else {
            @Suppress("DEPRECATION")
            add(MediaStore.Images.Media.DATA)
        }
    }.toTypedArray()

    override fun recentImages(sinceMillis: Long): List<ScreenshotRow> =
        query("${MediaStore.Images.Media.DATE_ADDED} >= ?", arrayOf((sinceMillis / 1000).toString()), limit = 20)

    private fun query(selection: String, args: Array<String>, limit: Int): List<ScreenshotRow> {
        val order = "${MediaStore.Images.Media.DATE_ADDED} DESC, ${MediaStore.Images.Media._ID} DESC"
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
        return cursor?.use { c -> buildList { while (c.moveToNext() && size < limit) add(c.row()) } }.orEmpty()
    }

    private fun Cursor.row(): ScreenshotRow {
        fun long(column: String): Long = getColumnIndex(column).takeIf { it >= 0 && !isNull(it) }?.let { getLong(it) } ?: 0L
        fun string(column: String): String? = getColumnIndex(column).takeIf { it >= 0 && !isNull(it) }?.let { getString(it) }
        @Suppress("DEPRECATION")
        val data = if (Build.VERSION.SDK_INT < 29) string(MediaStore.Images.Media.DATA) else null
        return ScreenshotRow(
            id = long(MediaStore.Images.Media._ID),
            relativePath = if (Build.VERSION.SDK_INT >= 29) string(MediaStore.Images.Media.RELATIVE_PATH) else null,
            bucket = string(MediaStore.Images.Media.BUCKET_DISPLAY_NAME),
            dataPath = data,
            dateAddedSeconds = long(MediaStore.Images.Media.DATE_ADDED),
            dateTakenMillis = long(MediaStore.Images.Media.DATE_TAKEN),
            size = long(MediaStore.Images.Media.SIZE),
            pending = Build.VERSION.SDK_INT >= 29 && long(MediaStore.Images.Media.IS_PENDING) != 0L,
            mime = string(MediaStore.Images.Media.MIME_TYPE),
            name = string(MediaStore.Images.Media.DISPLAY_NAME),
        )
    }
}
