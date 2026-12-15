package app.fword.android

import android.content.Context
import app.fword.core.Composition
import kotlinx.serialization.Serializable
import java.io.File

/** A saved song in My Library. The composition is stored as JSON (the same model the editor uses). */
data class SongRecord(val id: String, val title: String, val updatedAt: Long, val composition: Composition)

@Serializable
private data class StoredSong(val updatedAt: Long, val compositionJson: String)

/** On-device library: one JSON file per song in the app's private storage. */
class SongStore(private val dir: File) {
    constructor(context: Context) : this(File(context.filesDir, "songs"))
    init { dir.mkdirs() }
    private val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }

    /** Unreadable files are skipped and counted, never silently deleted. */
    var unreadable = 0
        private set

    fun all(): List<SongRecord> {
        var bad = 0
        val out = dir.listFiles { f -> f.extension == "json" }.orEmpty().mapNotNull { f ->
            try {
                val s = json.decodeFromString(StoredSong.serializer(), f.readText())
                val c = Composition.fromJson(s.compositionJson)
                SongRecord(c.id, c.title, s.updatedAt, c)
            } catch (_: Exception) { bad++; null }
        }.sortedByDescending { it.updatedAt }
        unreadable = bad
        return out
    }

    fun save(c: Composition): SongRecord {
        val now = System.currentTimeMillis()
        val tmp = File(dir, "${c.id}.json.tmp")
        tmp.writeText(json.encodeToString(StoredSong.serializer(), StoredSong(now, c.toJson())))
        tmp.renameTo(File(dir, "${c.id}.json"))
        return SongRecord(c.id, c.title, now, c)
    }

    fun delete(id: String) { File(dir, "$id.json").delete() }
    fun exists(id: String) = File(dir, "$id.json").exists()
}
