package io.uaena.cliplink.engine

import io.uaena.cliplink.core.Ipv4
import io.uaena.cliplink.store.TrustedDevice

/**
 * Where a hidden device sends its beacon instead of broadcasting it: straight
 * to each paired device, at the LAN address its last beacon came from and at
 * the address saved with its trust record.
 *
 * Without this, two hidden devices would never hear each other - neither
 * broadcasts, so neither has a beacon to answer - and the only way back would
 * be the saved-address redial, which only the larger key makes and which a
 * DHCP lease change breaks. Only IPv4 text is used: a host name would need a
 * DNS lookup on every beacon.
 */
internal fun hiddenBeaconTargets(
    trusted: List<TrustedDevice>,
    ownId: String,
    isBlocked: (String) -> Boolean,
    lastHeardAt: (String) -> String?,
): List<String> {
    val targets = LinkedHashSet<String>()
    for (device in trusted) {
        if (device.publicKey == ownId || isBlocked(device.publicKey)) continue
        Ipv4.normalize(lastHeardAt(device.publicKey))?.let(targets::add)
        Ipv4.normalize(device.address)?.let(targets::add)
    }
    return targets.toList()
}
