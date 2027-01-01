package dev.continoid.android.sharing

import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlin.coroutines.coroutineContext

internal data class WaitingFileSend(
    val id: String,
    val deviceId: String,
    val name: String,
    val created: Long,
    val attempted: Boolean = false,
) {
    val expires: Long get() = created + 24 * 60 * 60 * 1000L
}

/** The share provider may withdraw its read grant when the share sheet closes, so retain private copies. */
internal class WaitingFileSends(private val context: Context) {
    private val root = File(context.filesDir, "waiting-file-sends")
    private val preferences = context.getSharedPreferences("continoid.waitingFiles", Context.MODE_PRIVATE)
    var entries: List<WaitingFileSend> = read().filter { file(it).isFile }
        private set

    private fun read(): List<WaitingFileSend> = runCatching {
        val list = JSONArray(preferences.getString("items", "[]"))
        (0 until list.length()).map { index ->
            val item = list.getJSONObject(index)
            WaitingFileSend(UUID.fromString(item.getString("id")).toString(), item.getString("device"),
                safeName(item.getString("name")), item.getLong("created"), item.getBoolean("attempted"))
        }
    }.getOrDefault(emptyList())

    fun replace(items: List<WaitingFileSend>): Boolean {
        val list = JSONArray()
        items.forEach { item ->
            list.put(JSONObject().put("id", item.id).put("device", item.deviceId).put("name", item.name)
                .put("created", item.created).put("attempted", item.attempted))
        }
        if (!preferences.edit().putString("items", list.toString()).commit()) return false
        entries = items
        return true
    }

    /** Retire a batch in one commit before cancellation callbacks can advance the live queue.
     * If writing fails, invalidate the private copies so the old ledger cannot replay them.
     */
    fun remove(ids: Set<String>, stopped: (WaitingFileSend) -> Unit): Boolean {
        val removed = entries.filter { it.id in ids }
        if (removed.isEmpty()) return true
        val retained = entries.filterNot { it.id in ids }
        val saved = replace(retained)
        if (!saved) {
            entries = retained
            removed.forEach(::delete)
        }
        removed.forEach(stopped)
        return saved
    }

    fun cleanup(knownIds: Set<String>) {
        root.listFiles()?.filterNot { it.name in knownIds }?.forEach { it.deleteRecursively() }
    }

    private fun file(item: WaitingFileSend) = File(File(root, item.id), item.name)

    fun uri(item: WaitingFileSend): Uri? = file(item).takeIf(File::isFile)?.let {
        FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", it)
    }

    fun delete(item: WaitingFileSend) {
        file(item).parentFile?.deleteRecursively()
    }

    /** Called on IO with only one staging operation in progress. All selected files are accepted together. */
    suspend fun stage(sources: List<Pair<Uri, String>>, deviceId: String): List<WaitingFileSend> {
        if (sources.isEmpty() || sources.size > MAX_FILES) return emptyList()
        val now = System.currentTimeMillis()
        val newItems = sources.map { (_, name) -> WaitingFileSend(UUID.randomUUID().toString(), deviceId, safeName(name), now) }
        val buffer = ByteArray(128 * 1024)
        var remaining = MAX_BYTES - root.walkTopDown().filter(File::isFile).sumOf(File::length)
        var complete = false
        try {
            sources.zip(newItems).forEach { (source, item) ->
                val target = file(item)
                if (target.parentFile?.mkdirs() != true) throw IOException("Cannot make waiting file directory")
                val input = context.contentResolver.openInputStream(source.first) ?: throw IOException("Cannot read waiting file")
                input.use {
                    target.outputStream().use { output ->
                        while (true) {
                            coroutineContext.ensureActive()
                            val count = input.read(buffer)
                            if (count < 0) break
                            remaining -= count
                            if (remaining < 0) throw IOException("Waiting file storage is full")
                            output.write(buffer, 0, count)
                        }
                        output.fd.sync()
                    }
                }
            }
            complete = true
            return newItems
        } catch (_: IOException) {
            return emptyList()
        } catch (_: IllegalArgumentException) {
            // A document provider may reject a URI after its backing item has disappeared.
            return emptyList()
        } catch (_: SecurityException) {
            return emptyList()
        } finally {
            if (!complete) newItems.forEach(::delete)
        }
    }

    companion object {
        const val MAX_FILES = 50
        private const val MAX_BYTES = 1024L * 1024 * 1024

        // FileProvider derives both the offered display name and MIME type from this leaf.
        // Android limits each path component by UTF-8 bytes, not UTF-16 code units.
        private fun safeName(value: String): String {
            val name = value.replace(Regex("[/\\\\\\p{Cntrl}]"), "_").trim()
            if (name.isEmpty() || name == "." || name == "..") return "File"
            val bytes = name.toByteArray()
            if (bytes.size <= 255) return name
            val dot = name.lastIndexOf('.')
            val suffix = if (dot > 0 && name.length - dot in 2..33) name.substring(dot) else ""
            val budget = 255 - suffix.toByteArray().size
            // Stop at a complete UTF-8 character, even if the last one uses four bytes.
            var end = budget
            while (end > 0 && (bytes[end].toInt() and 0xc0) == 0x80) end--
            val stem = String(bytes, 0, end, Charsets.UTF_8).trimEnd()
            return (stem.takeUnless { it.isEmpty() || it == "." || it == ".." } ?: "File") + suffix
        }
    }
}
