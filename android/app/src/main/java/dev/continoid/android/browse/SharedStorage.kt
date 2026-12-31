package dev.continoid.android.browse

import android.net.Uri
import android.os.Build
import android.os.Environment
import android.webkit.MimeTypeMap
import dev.continoid.android.folders.*
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.attribute.BasicFileAttributes

const val SHARED_STORAGE_ID = "shared_internal_root01"

fun hasSharedStorageAccess() = Build.VERSION.SDK_INT >= 30 && try {
    Environment.isExternalStorageManager()
} catch (_: RuntimeException) {
    // Android may have no primary volume available during a storage transition.
    false
}

// Only BrowseServer sees this root. Never register it as a receive destination.
@Suppress("DEPRECATION")
fun sharedStoragePlace(label: String): PlaceRef? {
    if (!hasSharedStorageAccess()) return null
    return PlaceRef(SHARED_STORAGE_ID, label, true, {
        SharedStorage(Environment.getExternalStorageDirectory(), ::hasSharedStorageAccess)
    })
}

/** Revalidate a local download journal after process death, including permission revocation. */
@Suppress("DEPRECATION")
fun reopenSharedFile(uri: Uri): java.io.InputStream {
    val root = Environment.getExternalStorageDirectory()
    val path = uri.path ?: throw PlaceUnavailableException()
    if (!path.startsWith(root.path + "/")) throw PlaceUnavailableException()
    return SharedStorage(root, ::hasSharedStorageAccess).openInput(path.substring(root.path.length + 1))
}

internal class SharedStorage(root: File, private val allowed: () -> Boolean) : TreeStore {
    private val base = root.canonicalFile
    override val rootId = ""
    override val supportsCreateFolder = false

    private fun checked(id: String): File {
        if (!allowed()) throw PlaceUnavailableException()
        if (id.isEmpty()) return base
        val file = File(base, id)
        if (id.startsWith('/') || id.split('/').any { it.isEmpty() || it == "." || it == ".." } ||
            file.canonicalFile != file || !file.toPath().startsWith(base.toPath())) throw PlaceUnavailableException()
        return file
    }

    override fun freeBytes() = checked(rootId).usableSpace

    override fun entries(dirId: String): List<TreeEntry> {
        val files = checked(dirId).listFiles() ?: throw PlaceUnavailableException()
        return files.mapNotNull { file ->
            val attrs = try {
                Files.readAttributes(file.toPath(), BasicFileAttributes::class.java, NOFOLLOW_LINKS)
            } catch (_: IOException) { return@mapNotNull null }
            if ((!attrs.isDirectory && !attrs.isRegularFile) || !file.canRead()) return@mapNotNull null
            val id = if (dirId.isEmpty()) file.name else "$dirId/${file.name}"
            TreeEntry(id, file.name, attrs.isDirectory, attrs.size().takeUnless { attrs.isDirectory },
                attrs.lastModifiedTime().toMillis(),
                if (attrs.isDirectory) null else MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()),
                uri = Uri.fromFile(file).toString())
        }
    }

    override fun children(dirId: String) = entries(dirId).map { TreeNode(it.id, it.name, it.isDirectory) }
    override fun openInput(fileId: String) = Files.newInputStream(checked(fileId).toPath(), NOFOLLOW_LINKS)

    private fun readOnly(): Nothing = throw IOException("Read-only storage")
    override fun createDirectory(parentId: String, name: String) = readOnly()
    override fun createFile(parentId: String, name: String) = readOnly()
    override fun openOutput(fileId: String) = readOnly()
    override fun rename(id: String, name: String) = readOnly()
    override fun delete(id: String) = readOnly()
}
