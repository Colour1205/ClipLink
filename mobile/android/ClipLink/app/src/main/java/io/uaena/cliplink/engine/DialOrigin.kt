package io.uaena.cliplink.engine

import io.uaena.cliplink.core.B64
import io.uaena.cliplink.core.Base64Codec
import io.uaena.cliplink.store.sameDeviceId

/**
 * Who started a dial, and so what its answer may turn into. Passed down the
 * dial path from the caller, which is the only place that knows.
 */
internal sealed interface DialOrigin {
    /**
     * The user asked: an address or pairing code, or Pair on a nearby
     * device. Whoever answers may become a pairing request.
     */
    data object User : DialOrigin

    /**
     * The app on its own, toward the trusted [expectedId]: a beacon, the
     * off-LAN reconnect, a fallback. The address may be stale, handed by
     * DHCP to another device since, and that device never asked to pair.
     */
    data class Automatic(val expectedId: String) : DialOrigin
}

internal enum class DialAnswer {
    /** Carry on as for any new connection. */
    Keep,

    /** A stranger answered a dial it never asked for: closed without a prompt. */
    Drop,
}

/** What becomes of the device that answered: [answeredId], [answererTrusted] by this one. */
internal fun DialOrigin.judge(
    answeredId: String,
    answererTrusted: Boolean,
    codec: Base64Codec = B64,
): DialAnswer = when {
    !wrongAnswer(answeredId, codec) -> DialAnswer.Keep
    // Another device this one already trusts: just that device, no prompt either way.
    answererTrusted -> DialAnswer.Keep
    else -> DialAnswer.Drop
}

/** Whether the answer came from a device other than the one this dial was for. */
internal fun DialOrigin.wrongAnswer(answeredId: String, codec: Base64Codec = B64): Boolean =
    this is DialOrigin.Automatic && !sameDeviceId(answeredId, expectedId, codec)
