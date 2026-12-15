package io.uaena.cliplink.engine

/**
 * Which devices the Synced page can be narrowed to (its device chips), and the
 * list narrowed to one of them. Plain code with nothing of Android in it, so a
 * JVM test can pin it - the same rules as HarmonyOS synced/DeviceSources.ets.
 *
 * The order never depends on anything that changes on its own (connection
 * state, the last beacon, arrival order): a device coming online or going
 * away never makes the chips jump.
 */
object DeviceSources {
    /** The filter id that means "every device". */
    const val ALL = ""

    /**
     * A device this one knows of, for the order of the list: whether it is
     * paired here, and the name it is known by.
     */
    data class Known(val id: String, val name: String?, val trusted: Boolean)

    private val ORDER: Comparator<Known> =
        compareByDescending<Known> { it.trusted }
            .thenBy { it.name == null }
            .thenBy { it.name?.lowercase().orEmpty() }
            .thenBy { it.id }

    /**
     * The ids to pick from, in order: [ALL], then this device when it made any
     * of the items, then every other device that made one or is paired here
     * (paired before unpaired, named before unnamed, then by name, then by id).
     * A device that is neither paired nor in the list is left out, and so is
     * this device when it made nothing.
     *
     * [itemDeviceIds]: the device that made each item (the entry's signer key).
     */
    fun sources(itemDeviceIds: Collection<String>, ownId: String, known: List<Known>): List<String> {
        val withItems = itemDeviceIds.toSet()
        val peers = LinkedHashMap<String, Known>()
        for (device in known) {
            if (device.id == ownId || device.id == ALL) continue
            if (!device.trusted && device.id !in withItems) continue
            val seen = peers[device.id]
            // A paired record wins over an unpaired one for the same key.
            if (seen == null || (!seen.trusted && device.trusted)) peers[device.id] = device
        }
        for (id in withItems) {
            if (id == ownId || id == ALL || id in peers) continue
            peers[id] = Known(id, null, trusted = false)
        }
        return buildList {
            add(ALL)
            if (ownId != ALL && ownId in withItems) add(ownId)
            peers.values.sortedWith(ORDER).forEach { add(it.id) }
        }
    }

    /** Whether there is anything to choose: two devices or more besides [ALL]. */
    fun offersChoice(sources: List<String>): Boolean = sources.count { it != ALL } >= 2

    /** The filter in effect: the one picked while its device is still a source, else [ALL]. */
    fun resolve(filterId: String, sources: List<String>): String =
        if (filterId != ALL && filterId in sources) filterId else ALL

    /**
     * The items one device made, in their order. [ALL] gives the list itself,
     * the same instance, so nothing keyed by it is worked out again.
     */
    fun <T> filter(items: List<T>, filterId: String, deviceOf: (T) -> String): List<T> =
        if (filterId == ALL) items else items.filter { deviceOf(it) == filterId }
}
