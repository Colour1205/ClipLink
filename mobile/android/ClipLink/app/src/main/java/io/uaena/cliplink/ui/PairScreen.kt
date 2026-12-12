package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.HorizontalFloatingToolbar
import androidx.compose.material3.VerticalFloatingToolbar
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.DeviceRow
import io.uaena.cliplink.engine.Discoverability
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.automirrored.filled.ArrowBack
import io.uaena.cliplink.ui.icons.outlined.Autorenew
import io.uaena.cliplink.ui.icons.outlined.Keyboard
import io.uaena.cliplink.ui.icons.outlined.QrCode2
import io.uaena.cliplink.ui.icons.outlined.QrCodeScanner
import io.uaena.cliplink.ui.icons.outlined.Radar

/** The pairing page's two sides. */
enum class PairSide(val label: String, val icon: ImageVector) {
    Nearby("Nearby", Icons.Outlined.Radar),
    ThisDevice("This device", Icons.Outlined.QrCode2),
}

/** What the pairing page shows of this device. */
data class PairOwnDevice(val payload: String, val name: String, val deviceId: String)

/**
 * Pair a device: Nearby (the devices on the network that are not paired here)
 * or This device (its QR code), switched at the top; Scan, Enter address and
 * Auto connect float at the bottom, or at the end edge of a short window.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun PairScreen(
    own: PairOwnDevice,
    nearby: List<DeviceRow>,
    status: String,
    contentPadding: PaddingValues,
    onBack: () -> Unit,
    onPair: (String) -> Unit,
    onPairDevice: (DeviceRow) -> Unit,
    onScan: () -> Unit,
    onOpenAutoConnect: () -> Unit,
    discoverability: Discoverability,
    onDiscoverabilityChange: (Discoverability) -> Unit,
    modifier: Modifier = Modifier,
) {
    var side by rememberSaveable { mutableStateOf(PairSide.Nearby) }
    var enteringAddress by rememberSaveable { mutableStateOf(false) }
    val bottom = contentPadding.calculateBottomPadding()

    val compactHeight = LocalWindowLayout.current.compactHeight
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(
            Modifier
                .fillMaxSize()
                .widthIn(max = SUB_PAGE_MAX_DP.dp)
                .padding(start = 16.dp, end = 16.dp, top = contentPadding.calculateTopPadding()),
        ) {
            if (compactHeight) {
                // A phone on its side: the switch takes the title's place in
                // the header row (the pair of choices says what the page is),
                // leaving the height to the list. Title, switch and
                // Discoverability do not fit in one row together.
                Row(
                    Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                    Spacer(Modifier.width(8.dp))
                    Box(Modifier.weight(1f)) {
                        SideSwitch(side, onChange = { side = it }, Modifier.widthIn(max = SIDE_SWITCH_MAX).fillMaxWidth())
                    }
                    Spacer(Modifier.width(8.dp))
                    DiscoverabilityDropdown(discoverability, onDiscoverabilityChange)
                }
            } else {
                PageHeader("Pair a device", onBack) {
                    DiscoverabilityDropdown(discoverability, onDiscoverabilityChange)
                }
                Spacer(Modifier.height(8.dp))
                SideSwitch(side, onChange = { side = it }, Modifier.fillMaxWidth())
            }
            Spacer(Modifier.height(8.dp))
            // Room for the floating toolbar, so the last row (or the QR code) clears it:
            // under the rows, or beside them when the toolbar stands at the end edge.
            val clearToolbar = if (compactHeight) {
                PaddingValues(end = PAIR_TOOLBAR_SIDE_CLEARANCE, bottom = bottom + 16.dp)
            } else {
                PaddingValues(bottom = bottom + PAIR_TOOLBAR_CLEARANCE)
            }
            when (side) {
                PairSide.Nearby -> NearbyList(nearby, clearToolbar, onPair = onPairDevice)
                PairSide.ThisDevice -> Column(
                    Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(clearToolbar),
                ) {
                    PairingQrPanel(own.payload, own.name, own.deviceId, sideBySide = compactHeight)
                }
            }
        }

        if (compactHeight) {
            // A phone on its side: at the foot the toolbar would cover most of
            // the little height left under the header (the QR code), so it
            // stands at the end edge, its foot level with where it sits upright.
            PairToolbar(
                vertical = true,
                onScan = onScan,
                onEnterAddress = { enteringAddress = true },
                onOpenAutoConnect = onOpenAutoConnect,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(end = 16.dp, bottom = bottom + 16.dp),
            )
        } else {
            PairToolbar(
                vertical = false,
                onScan = onScan,
                onEnterAddress = { enteringAddress = true },
                onOpenAutoConnect = onOpenAutoConnect,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = bottom + 16.dp),
            )
        }
    }

    if (enteringAddress) {
        AddressDialog(
            connecting = status == PairViewModel.CONNECTING,
            onConnect = onPair,
            onDismiss = { enteringAddress = false },
        )
    }
}

@Composable
private fun SideSwitch(
    side: PairSide,
    onChange: (PairSide) -> Unit,
    modifier: Modifier = Modifier,
) {
    SingleChoiceSegmentedButtonRow(modifier) {
        PairSide.entries.forEachIndexed { index, entry ->
            SegmentedButton(
                selected = side == entry,
                onClick = { onChange(entry) },
                shape = SegmentedButtonDefaults.itemShape(index, PairSide.entries.size),
                icon = {
                    Icon(entry.icon, contentDescription = null, modifier = Modifier.size(SegmentedButtonDefaults.IconSize))
                },
            ) {
                Text(entry.label, maxLines = 1)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun PairToolbar(
    vertical: Boolean,
    onScan: () -> Unit,
    onEnterAddress: () -> Unit,
    onOpenAutoConnect: () -> Unit,
    modifier: Modifier = Modifier,
) {
    // Labels of about the same length, as on HarmonyOS: "Scan" beside
    // "Auto connect" left one slot mostly air and the other full, which
    // read as lopsided even with equal slots. Each slot is as wide as the
    // widest label needs (never under PAIR_ACTION_WIDTH), so none is cut.
    if (vertical) {
        VerticalFloatingToolbar(expanded = true, modifier = modifier) {
            Column(Modifier.width(IntrinsicSize.Max)) {
                val slot = Modifier.fillMaxWidth()
                ToolbarAction(Icons.Outlined.QrCodeScanner, "Scan QR code", onScan, slot)
                ToolbarAction(Icons.Outlined.Keyboard, "Enter address", onEnterAddress, slot)
                ToolbarAction(Icons.Outlined.Autorenew, "Auto connect", onOpenAutoConnect, slot)
            }
        }
    } else {
        HorizontalFloatingToolbar(expanded = true, modifier = modifier) {
            Row(Modifier.width(IntrinsicSize.Max)) {
                ToolbarAction(Icons.Outlined.QrCodeScanner, "Scan QR code", onScan, Modifier.weight(1f))
                ToolbarAction(Icons.Outlined.Keyboard, "Enter address", onEnterAddress, Modifier.weight(1f))
                ToolbarAction(Icons.Outlined.Autorenew, "Auto connect", onOpenAutoConnect, Modifier.weight(1f))
            }
        }
    }
}

/**
 * One toolbar button: its icon over a short label, centred in a slot the same
 * width as its neighbours' (HarmonyOS's pairing pill gives each 96vp), so the
 * row reads as three equal buttons whatever their labels' lengths.
 */
@Composable
private fun ToolbarAction(icon: ImageVector, label: String, onClick: () -> Unit, modifier: Modifier) {
    TextButton(
        onClick = onClick,
        modifier = modifier.widthIn(min = PAIR_ACTION_WIDTH),
        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(22.dp))
            Text(label, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

private val PAIR_ACTION_WIDTH = 96.dp

/** The Nearby / This device switch's widest, up in the header row of a short window. */
private val SIDE_SWITCH_MAX = 360.dp

/** The floating toolbar's height and the gap under it, which a list's last row and the snackbar have to clear. */
internal val PAIR_TOOLBAR_CLEARANCE = 96.dp

/** The upright toolbar's width (a slot and the toolbar's own padding) and a gap, which the page beside it clears. */
private val PAIR_TOOLBAR_SIDE_CLEARANCE = 136.dp
