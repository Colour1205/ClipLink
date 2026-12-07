package io.uaena.cliplink.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalUriHandler
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.automirrored.outlined.OpenInNew

/** The website: the downloads for Windows, Android, HarmonyOS and iOS. */
const val WEBSITE_HOST = "cliplink.uaena.io"
const val WEBSITE_URL = "https://$WEBSITE_HOST/"

/**
 * "Get ClipLink": a tap opens the website in the browser. On
 * the Devices tab and the pairing screen, where it comes up that the other
 * device does not have ClipLink yet.
 */
@Composable
fun GetClipLinkRow() {
    val uriHandler = LocalUriHandler.current
    SettingsGroup {
        LinkRow(
            label = "Get ClipLink",
            trailingIcon = Icons.AutoMirrored.Outlined.OpenInNew,
            // No browser to open it with: nothing to do, and no toast for it.
            onClick = { runCatching { uriHandler.openUri(WEBSITE_URL) } },
        )
    }
}
