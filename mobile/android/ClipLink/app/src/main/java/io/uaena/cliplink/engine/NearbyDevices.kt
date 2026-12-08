package io.uaena.cliplink.engine

/**
 * The devices the pairing page offers to pair with: on the network now, and
 * neither paired nor blocked here. In the order [devices] has them (see
 * [DeviceRow.STABLE_ORDER]), so a beacon never moves a row.
 */
fun nearbyDevices(devices: List<DeviceRow>): List<DeviceRow> =
    devices.filter { it.online && !it.trusted && !it.blocked }
