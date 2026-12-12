package io.uaena.cliplink.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.fingerprintOf
import io.uaena.cliplink.net.PairingLink

/**
 * This device's pairing card: its name, the QR code another device scans, and
 * the fingerprint a pairing prompt shows for comparing. The pairing info
 * itself is not printed: it holds the device id. [sideBySide] puts the name
 * and fingerprint beside the code rather than over and under it, for a
 * window too short for all three stacked (a phone on its side).
 */
@Composable
fun PairingQrPanel(
    payload: String,
    deviceName: String,
    ownDeviceId: String,
    modifier: Modifier = Modifier,
    sideBySide: Boolean = false,
) {
    // Always black on white regardless of theme. A dark-mode-tinted QR code
    // looks better and scans worse; contrast is the only thing that matters
    // to the camera on the other side.
    val qr = remember(payload) {
        if (payload.isEmpty()) {
            null
        } else {
            // A link to the website's /pair page with the pairing info in it: a
            // phone's own scanner opens its ClipLink app, or the website when
            // it has none (see PairingLink).
            Qr.encode(PairingLink.wrap(payload), 640, Color.Black.toArgb(), Color.White.toArgb())
        }
    }

    Surface(
        shape = RoundedCornerShape(28.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        modifier = modifier.fillMaxWidth(),
    ) {
        if (sideBySide) {
            Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                QrBox(qr, SIDE_BY_SIDE_QR_BOX)
                Spacer(Modifier.width(24.dp))
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    DeviceName(deviceName, TextAlign.Start)
                    Fingerprint(ownDeviceId)
                }
            }
        } else {
            Column(
                Modifier.padding(20.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                if (deviceName.isNotEmpty()) {
                    DeviceName(deviceName, TextAlign.Center)
                    Spacer(Modifier.height(16.dp))
                }
                QrBox(qr, QR_BOX)
                if (ownDeviceId.isNotEmpty()) {
                    Spacer(Modifier.height(14.dp))
                    Fingerprint(ownDeviceId)
                }
            }
        }
    }
}

/** The code on its white tile, [box] square with a 12dp quiet margin all round. */
@Composable
private fun QrBox(qr: ImageBitmap?, box: Dp) {
    Box(
        Modifier
            .size(box)
            .background(Color.White, RoundedCornerShape(20.dp)),
        contentAlignment = Alignment.Center,
    ) {
        // Nothing in the box while the identity is still being made: that is quick.
        if (qr != null) {
            Image(
                bitmap = qr,
                contentDescription = "Pairing QR code",
                modifier = Modifier.size(box - 24.dp),
            )
        }
    }
}

@Composable
private fun DeviceName(name: String, align: TextAlign) {
    if (name.isEmpty()) return
    Text(
        name,
        style = MaterialTheme.typography.titleLarge,
        fontWeight = FontWeight.SemiBold,
        color = MaterialTheme.colorScheme.onSurface,
        textAlign = align,
    )
}

@Composable
private fun Fingerprint(ownDeviceId: String) {
    if (ownDeviceId.isEmpty()) return
    Text(
        fingerprintOf(ownDeviceId),
        style = MaterialTheme.typography.bodyMedium,
        fontFamily = FontFamily.Monospace,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

private val QR_BOX = 240.dp

/** Small enough that the tile and its padding fit under the header of a phone on its side. */
private val SIDE_BY_SIDE_QR_BOX = 196.dp
