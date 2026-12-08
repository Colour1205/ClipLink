package io.uaena.cliplink.ui

import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import kotlinx.coroutines.delay

/** How long work runs before it is shown as slow: quick work never flashes an indicator. */
const val SLOW_WORK_DELAY_MS = 500L

/** False until [SLOW_WORK_DELAY_MS] after this first composes, then true for as long as it stays composed. */
@Composable
fun rememberSlowWork(): Boolean {
    var slow by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(SLOW_WORK_DELAY_MS)
        slow = true
    }
    return slow
}

/** A progress indicator that appears only once the work it stands for has proved slow. */
@Composable
fun DelayedProgressIndicator(modifier: Modifier = Modifier) {
    if (rememberSlowWork()) CircularProgressIndicator(modifier)
}
