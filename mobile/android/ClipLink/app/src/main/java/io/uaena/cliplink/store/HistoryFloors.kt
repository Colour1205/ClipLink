package io.uaena.cliplink.store

import android.content.Context
import android.content.SharedPreferences

/**
 * For each peer that keeps 25 items, the newest time (Unix milliseconds) among the entries removed here
 * because it deleted them: what is at or below it is never listed to that peer again - see
 * net/LegacyPeers. A seam, so sync can be tested without SharedPreferences.
 */
interface HistoryFloors {
    fun floorOf(deviceId: String): Long?

    /** Raises [deviceId]'s floor to [time]; a lower time leaves it as it is. */
    fun raise(deviceId: String, time: Long)

    /** Forgets [deviceId]'s floor: it keeps 100 items now, or is no longer paired. */
    fun drop(deviceId: String)
}

/** [HistoryFloors] held in memory only. */
class MemoryHistoryFloors : HistoryFloors {
    private val floors = HashMap<String, Long>()

    @Synchronized
    override fun floorOf(deviceId: String): Long? = floors[deviceId]

    @Synchronized
    override fun raise(deviceId: String, time: Long) {
        floors[deviceId] = maxOf(floors[deviceId] ?: Long.MIN_VALUE, time)
    }

    @Synchronized
    override fun drop(deviceId: String) {
        floors.remove(deviceId)
    }
}

/** [HistoryFloors] kept in SharedPreferences, next to the trust store: one long per device id. */
class PrefsHistoryFloors(context: Context) : HistoryFloors {
    private val prefs: SharedPreferences = context.applicationContext
        .getSharedPreferences("cliplink_history_floors", Context.MODE_PRIVATE)

    @Synchronized
    override fun floorOf(deviceId: String): Long? =
        if (prefs.contains(deviceId)) runCatching { prefs.getLong(deviceId, 0L) }.getOrNull() else null

    @Synchronized
    override fun raise(deviceId: String, time: Long) {
        val current = floorOf(deviceId)
        if (current != null && current >= time) return
        prefs.edit().putLong(deviceId, time).commit()
    }

    @Synchronized
    override fun drop(deviceId: String) {
        if (prefs.contains(deviceId)) prefs.edit().remove(deviceId).commit()
    }
}
