package io.uaena.cliplink.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.fingerprintOf
import io.uaena.cliplink.net.PairingLink

/**
 * This device's pairing card: its name, the QR code another device scans, and
 * the fingerprint a pairing prompt shows for comparing. The pairing info
 * itself is not printed: it holds the device id.
 */
@Composable
fun PairingQrPanel(payload: String, deviceName: String, ownDeviceId: String, modifier: Modifier = Modifier) {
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
        Column(
            Modifier.padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (deviceName.isNotEmpty()) {
                Text(
                    deviceName,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface,
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.height(16.dp))
            }
            Box(
                Modifier
                    .size(240.dp)
                    .background(Color.White, RoundedCornerShape(20.dp)),
                contentAlignment = Alignment.Center,
            ) {
                // Nothing in the box while the identity is still being made: that is quick.
                if (qr != null) {
                    Image(
                        bitmap = qr,
                        contentDescription = "Pairing QR code",
                        modifier = Modifier.size(216.dp),
                    )
                }
            }
            if (ownDeviceId.isNotEmpty()) {
                Spacer(Modifier.height(14.dp))
                Text(
                    fingerprintOf(ownDeviceId),
                    style = MaterialTheme.typography.bodyMedium,
                    fontFamily = FontFamily.Monospace,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}
