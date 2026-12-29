package dev.continoid.android

import android.content.ContentResolver
import android.content.ContentUris
import android.net.Uri
import android.os.Build
import android.provider.MediaStore

/** A notification click is bound to its displayed recipient, even across an asynchronous lookup. */
internal suspend fun sendCurrentCapture(
    recipient: String,
    current: () -> String?,
    lookup: suspend () -> Uri?,
    enqueue: (Uri, String) -> Boolean,
): Int? {
    if (current() != recipient) return R.string.destination_unavailable
    val capture = lookup() ?: return R.string.screen_capture_missing
    if (current() != recipient || !enqueue(capture, recipient)) return R.string.destination_unavailable
    return null
}

/** Looks only in capture folders or at recording filenames used by Android vendors. */
internal fun latestScreenCapture(resolver: ContentResolver): Uri? {
    val modern = Build.VERSION.SDK_INT >= 29
    @Suppress("DEPRECATION")
    val path = if (modern) MediaStore.MediaColumns.RELATIVE_PATH else MediaStore.MediaColumns.DATA
    val name = MediaStore.MediaColumns.DISPLAY_NAME
    val date = MediaStore.MediaColumns.DATE_ADDED
    val id = MediaStore.MediaColumns._ID
    val ready = "${MediaStore.MediaColumns.SIZE} > 0" +
        if (modern) " AND ${MediaStore.MediaColumns.IS_PENDING} = 0" else ""

    fun newest(collection: Uri, filter: String, patterns: Array<String>): Pair<Long, Uri>? = runCatching {
        resolver.query(collection, arrayOf(id, date), "$ready AND ($filter)", patterns, "$date DESC, $id DESC")
            ?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getLong(1) to ContentUris.withAppendedId(collection, cursor.getLong(0))
                else null
            }
    }.getOrNull()

    val photo = newest(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "$path LIKE ? OR $path LIKE ?", arrayOf("%/Screenshots/%", "Screenshots/%"))
    val video = newest(
        MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
        "$path LIKE ? OR $path LIKE ? OR $name LIKE ? OR $name LIKE ? OR $name LIKE ?",
        arrayOf("%/screenrecordings/%", "%/screen recordings/%", "screenrecord%", "screen_record%", "screen recording%"),
    )
    return if (video != null && (photo == null || video.first > photo.first)) video.second else photo?.second
}
