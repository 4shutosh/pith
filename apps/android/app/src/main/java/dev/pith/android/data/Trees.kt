package dev.pith.android.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.UUID

data class TreeEntry(
    val id: String,
    val name: String,
    val fileName: String
)

data class TreeList(
    val entries: List<TreeEntry>,
    val activeId: String
) {
    val active: TreeEntry
        get() = entries.firstOrNull { it.id == activeId } ?: entries.first()
}

object Trees {
    const val DEFAULT_ID = "default"
    const val DEFAULT_NAME = "My notes"
    const val DEFAULT_FILE = "pith.db"
    private const val SCOPE_SEPARATOR = "@"
    private const val FILE_PREFIX = "tree-"
    private const val FILE_SUFFIX = ".db"

    val initial: TreeList = TreeList(listOf(TreeEntry(DEFAULT_ID, DEFAULT_NAME, DEFAULT_FILE)), DEFAULT_ID)

    fun scopedKey(key: String, treeId: String): String =
        if (treeId == DEFAULT_ID) key else "$key$SCOPE_SEPARATOR$treeId"

    fun fileName(treeId: String): String = "$FILE_PREFIX$treeId$FILE_SUFFIX"

    fun uniqueName(wanted: String, taken: List<String>): String {
        val base = wanted.trim().ifEmpty { DEFAULT_NAME }
        val lower = taken.map { it.trim().lowercase(Locale.ROOT) }.toSet()
        if (base.lowercase(Locale.ROOT) !in lower) return base
        return generateSequence(2) { it + 1 }
            .map { "$base $it" }
            .first { it.lowercase(Locale.ROOT) !in lower }
    }

    fun next(list: TreeList): TreeEntry {
        val index = list.entries.indexOfFirst { it.id == list.activeId }
        return list.entries[(index + 1).mod(list.entries.size)]
    }

    fun initialOf(name: String): String =
        name.trim().firstOrNull { it.isLetterOrDigit() }?.uppercaseChar()?.toString() ?: "#"

    fun add(list: TreeList, name: String, id: String): TreeList {
        val entry = TreeEntry(id, uniqueName(name, list.entries.map { it.name }), fileName(id))
        return TreeList(list.entries + entry, entry.id)
    }

    fun rename(list: TreeList, id: String, name: String): TreeList {
        val others = list.entries.filter { it.id != id }.map { it.name }
        return list.copy(entries = list.entries.map { if (it.id == id) it.copy(name = uniqueName(name, others)) else it })
    }

    fun remove(list: TreeList, id: String): TreeList? {
        if (id == list.activeId || list.entries.none { it.id == id }) return null
        return list.copy(entries = list.entries.filter { it.id != id })
    }
}

class TreeStore(private val context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun load(): TreeList {
        val raw = prefs.getString(KEY_TREES, null) ?: return Trees.initial
        return runCatching {
            val array = JSONArray(raw)
            val entries = (0 until array.length()).map { index ->
                val item = array.getJSONObject(index)
                TreeEntry(item.getString("id"), item.getString("name"), item.getString("file"))
            }
            val active = prefs.getString(KEY_ACTIVE, null)?.takeIf { id -> entries.any { it.id == id } } ?: entries.first().id
            TreeList(entries, active)
        }.getOrNull()?.takeIf { it.entries.isNotEmpty() } ?: Trees.initial
    }

    fun save(list: TreeList) {
        val array = JSONArray()
        list.entries.forEach { entry ->
            array.put(JSONObject().put("id", entry.id).put("name", entry.name).put("file", entry.fileName))
        }
        prefs.edit().putString(KEY_TREES, array.toString()).putString(KEY_ACTIVE, list.activeId).apply()
    }

    fun databaseFile(entry: TreeEntry): File = File(context.filesDir, entry.fileName)

    fun deleteFiles(entry: TreeEntry) {
        val base = databaseFile(entry)
        listOf("", "-wal", "-shm", "-journal").forEach { suffix -> File(base.path + suffix).delete() }
    }

    fun newId(): String = UUID.randomUUID().toString()

    private companion object {
        const val PREFS_NAME = "pith_trees"
        const val KEY_TREES = "trees"
        const val KEY_ACTIVE = "active_tree"
    }
}
