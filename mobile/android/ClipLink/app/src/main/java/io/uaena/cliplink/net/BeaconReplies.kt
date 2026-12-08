package io.uaena.cliplink.net

/**
 * Who gets a beacon sent straight back, and when.
 *
 * Broadcast reaches some devices one way only: a Wi-Fi access point or a
 * phone in power save can drop the broadcasts one side sends while the other
 * side's get through. So a device that hears a beacon answers its sender with
 * its own beacon by unicast, which those filters leave alone; then hearing in
 * one direction is enough for both to see each other. At most once per sender
 * per [REPLY_GAP_MS], so two devices answering each other cost one datagram
 * each way per gap. Same rule as Windows' BeaconReplies.cs.
 */
class BeaconReplies {
    private val lastReply = HashMap<String, Long>()

    /** Whether to answer the beacon from [senderIp] now; true also counts as answering it. */
    @Synchronized
    fun shouldReply(senderIp: String, nowMs: Long): Boolean {
        if (senderIp.isEmpty()) return false
        val last = lastReply[senderIp]
        if (last != null && nowMs - last < REPLY_GAP_MS) return false
        if (last == null && lastReply.size >= MAX_SENDERS) lastReply.clear()
        lastReply[senderIp] = nowMs
        return true
    }

    companion object {
        const val REPLY_GAP_MS = 10_000L
        /** Senders remembered before the list starts over. */
        private const val MAX_SENDERS = 64
    }
}
