package io.uaena.cliplink.engine

/**
 * The devices the pairing page offers to pair with: on the network now, and
 * neither paired nor blocked here. In the order [devices] has them (see
 * [DeviceRow.STABLE_ORDER]), so a beacon never moves a row.
 */
fun nearbyDevices(devices: List<DeviceRow>): List<DeviceRow> =
    devices.filter { it.online && !it.trusted && !it.blocked }

/**
 * The devices the Devices page lists: paired or blocked here. Nearby ones
 * that are neither live on the pairing page instead (see [nearbyDevices]).
 */
fun listedDevices(devices: List<DeviceRow>): List<DeviceRow> =
    devices.filter { it.trusted || it.blocked }
