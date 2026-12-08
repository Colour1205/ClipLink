package io.uaena.cliplink

import io.uaena.cliplink.net.BeaconReplies
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The unicast answer to a heard beacon: once per sender per gap. */
class BeaconRepliesTest {
    @Test
    fun answersOncePerGap() {
        val replies = BeaconReplies()
        assertTrue(replies.shouldReply("192.168.2.25", 1000))
        assertFalse(replies.shouldReply("192.168.2.25", 1000 + BeaconReplies.REPLY_GAP_MS - 1))
        assertTrue(replies.shouldReply("192.168.2.25", 1000 + BeaconReplies.REPLY_GAP_MS))
    }

    @Test
    fun sendersAreSeparateAndEmptyIsIgnored() {
        val replies = BeaconReplies()
        assertTrue(replies.shouldReply("10.0.0.1", 0))
        assertTrue(replies.shouldReply("10.0.0.2", 0))
        assertFalse(replies.shouldReply("10.0.0.1", 5))
        assertFalse(replies.shouldReply("", 0))
    }

    @Test
    fun staysBoundedAndStillAnswersNewSenders() {
        val replies = BeaconReplies()
        repeat(64) { assertTrue(replies.shouldReply("10.0.1.$it", 0)) }
        assertTrue(replies.shouldReply("10.0.2.1", 0))
    }
}
