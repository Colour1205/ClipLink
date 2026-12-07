package io.uaena.cliplink.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.net.PairingLink
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.automirrored.filled.ArrowBack
import io.uaena.cliplink.ui.icons.outlined.Link
import io.uaena.cliplink.ui.icons.outlined.QrCodeScanner

@Composable
fun PairScreen(
    payload: String,
    status: String,
    contentPadding: PaddingValues,
    onBack: () -> Unit,
    onPair: (String) -> Unit,
    onScan: () -> Unit,
    modifier: Modifier = Modifier,
) {
    // Saved: a rotation, or a detour through the scanner, keeps what was typed.
    var typed by rememberSaveable { mutableStateOf("") }
    val connecting = status == PairViewModel.CONNECTING

    Column(
        modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(
                start = 16.dp,
                end = 16.dp,
                top = contentPadding.calculateTopPadding(),
                bottom = contentPadding.calculateBottomPadding() + 32.dp,
            ),
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(top = 8.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
            }
            Spacer(Modifier.width(4.dp))
            Text(
                "Pair a device",
                style = MaterialTheme.typography.headlineMedium,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onSurface,
            )
        }

        Spacer(Modifier.height(16.dp))
        QrPanel(payload)

        Spacer(Modifier.height(16.dp))
        Button(
            onClick = onScan,
            modifier = Modifier.fillMaxWidth(),
        ) {
            IconLabel(Icons.Outlined.QrCodeScanner, "Scan QR code")
        }

        SectionHeader("Pair by address")
        OutlinedTextField(
            value = typed,
            onValueChange = { typed = it },
            placeholder = { Text("Address or pairing info") },
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(12.dp))
        Button(
            onClick = { onPair(typed) },
            enabled = typed.isNotBlank(),
        ) {
            IconLabel(Icons.Outlined.Link, if (connecting) "Connecting…" else "Connect")
        }

        // While connecting, the button says so; the card is for the answer.
        if (status.isNotEmpty() && !connecting) {
            Spacer(Modifier.height(16.dp))
            Surface(
                shape = RoundedCornerShape(18.dp),
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(
                    status,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.padding(16.dp),
                )
            }
        }

        Spacer(Modifier.height(24.dp))
        GetClipLinkRow()
    }
}

@Composable
private fun QrPanel(payload: String) {
    // Always black on white regardless of theme. A dark-mode-tinted QR code
    // looks better and scans worse; contrast is the only thing that matters
    // to the camera on the other side.
    val qr = remember(payload) {
        if (payload.isEmpty()) {
            null
        } else {
            // A link to the website's /pair page with the pairing info in it: a
            // phone's own scanner opens its ClipLink app, or the website when
            // it has none (see PairingLink). The text below still shows the
            // bare info.
            Qr.encode(PairingLink.wrap(payload), 640, Color.Black.toArgb(), Color.White.toArgb())
        }
    }

    Surface(
        shape = RoundedCornerShape(28.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(
            Modifier.padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                "This device's pairing info",
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurface,
            )
            Spacer(Modifier.height(16.dp))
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
            Spacer(Modifier.height(14.dp))
            Text(
                payload,
                style = MaterialTheme.typography.labelSmall,
                fontFamily = FontFamily.Monospace,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 8.dp),
            )
        }
    }
}
