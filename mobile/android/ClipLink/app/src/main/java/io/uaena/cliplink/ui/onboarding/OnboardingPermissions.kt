package io.uaena.cliplink.ui.onboarding

import android.Manifest
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import io.uaena.cliplink.ui.openAppSettings
import io.uaena.cliplink.ui.rememberPermissionGranted

/** One permissions-step row's state: whether it is allowed, and what Allow does. */
internal class PermissionAsk(val allowed: Boolean, val ask: () -> Unit)

/**
 * Notifications: the pairing requests and the background-sync notice. From
 * Android 13 the system's own prompt; before that they are on unless turned
 * off in the system settings, which is where Allow then goes. A prompt the
 * system no longer shows (denied twice) sends the second tap there too.
 */
@Composable
internal fun rememberNotificationsAsk(): PermissionAsk {
    val context = LocalContext.current
    val allowed = rememberOnResume { NotificationManagerCompat.from(context).areNotificationsEnabled() }
    var refused by rememberSaveable { mutableStateOf(false) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        refused = !granted
    }
    return PermissionAsk(allowed) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !refused) {
            launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            openNotificationSettings(context)
        }
    }
}

/**
 * Local network access (Android 17 on, see [OnboardingFlow.permissionRows]):
 * without it nothing on the LAN works. A refused prompt sends the next tap to
 * the app's system settings.
 */
@Composable
internal fun rememberLocalNetworkAsk(): PermissionAsk {
    val context = LocalContext.current
    val allowed = rememberPermissionGranted(Manifest.permission.ACCESS_LOCAL_NETWORK)
    var refused by rememberSaveable { mutableStateOf(false) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        refused = !granted
    }
    return PermissionAsk(allowed) {
        if (!refused) launcher.launch(Manifest.permission.ACCESS_LOCAL_NETWORK) else openAppSettings(context)
    }
}

/** [read], read again every time the app comes back to the front - from a system prompt or the settings. */
@Composable
private fun rememberOnResume(read: () -> Boolean): Boolean {
    val owner = LocalLifecycleOwner.current
    var value by remember { mutableStateOf(read()) }
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) value = read()
        }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }
    return value
}

/** This app's notification settings. Never throws. */
private fun openNotificationSettings(context: Context) {
    runCatching {
        context.startActivity(
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }.onFailure { openAppSettings(context) }
}
