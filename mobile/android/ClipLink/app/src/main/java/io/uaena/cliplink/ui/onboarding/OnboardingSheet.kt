package io.uaena.cliplink.ui.onboarding

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay

/** What the sheet hands back; all the work (saving the consent, starting the app) is the caller's. */
class OnboardingActions(
    val onPolicy: () -> Unit,
    val onAgree: () -> Unit,
    val onDisagree: () -> Unit,
    val onAllowClipboard: () -> Unit,
    val onStart: () -> Unit,
)

private val SheetRadius = 34.dp
private val CenterMinWidth = 600.dp
private val CenterWidth = 420.dp
private const val OPEN_DELAY_MS = 350L
private val StepShift = 140.dp

/**
 * The first-launch sheet over the app: welcome, then the privacy consent,
 * then the permissions, its steps sliding across with the dots following
 * along. At the bottom on a phone, in the middle on anything wider. Only
 * Start or Disagree closes it: a tap outside does nothing, and back goes
 * from the consent to the welcome (see [OnboardingFlow.backFrom]).
 */
@Composable
fun OnboardingSheet(
    visible: Boolean,
    step: OnboardingStep,
    onStepChange: (OnboardingStep) -> Unit,
    clipboardAllowed: Boolean,
    actions: OnboardingActions,
) {
    // Up a moment after the page, so the sheet rises over it rather than appearing with it.
    val shown = remember { MutableTransitionState(false) }
    LaunchedEffect(visible) {
        if (visible && !shown.currentState) delay(OPEN_DELAY_MS)
        shown.targetState = visible
    }
    val back = OnboardingFlow.backFrom(step)
    BackHandler(enabled = visible && back != null) { back?.let(onStepChange) }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = maxWidth >= CenterMinWidth
        AnimatedVisibility(shown, enter = fadeIn(tween(300)), exit = fadeOut(tween(250))) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.32f))
                    // Swallows taps, so the app underneath can't be used before Agree.
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {},
            )
        }
        AnimatedVisibility(
            shown,
            // Outside the sheet: a tall sheet stops short of the system bars (the
            // centred one of both, so landscape's buttons aren't under the gesture
            // bar), and a short one doesn't carry the bars' height as empty space.
            modifier = Modifier
                .align(if (wide) Alignment.Center else Alignment.BottomCenter)
                .windowInsetsPadding(if (wide) WindowInsets.systemBars else WindowInsets.statusBars.only(WindowInsetsSides.Top)),
            enter = slideInVertically(spring(dampingRatio = 0.85f, stiffness = 300f)) { it } + fadeIn(),
            exit = slideOutVertically(tween(300, easing = OnbEase)) { it } + fadeOut(tween(300)),
        ) {
            Surface(
                shape = if (wide) RoundedCornerShape(SheetRadius) else RoundedCornerShape(topStart = SheetRadius, topEnd = SheetRadius),
                color = MaterialTheme.colorScheme.surfaceContainer,
                modifier = if (wide) Modifier.width(CenterWidth) else Modifier.fillMaxWidth(),
            ) {
                SheetContent(step, onStepChange, clipboardAllowed, actions, wide)
            }
        }
    }
}

@Composable
private fun SheetContent(
    step: OnboardingStep,
    onStepChange: (OnboardingStep) -> Unit,
    clipboardAllowed: Boolean,
    actions: OnboardingActions,
    wide: Boolean,
) {
    val shiftPx = with(LocalDensity.current) { StepShift.roundToPx() }
    Column(
        Modifier
            .then(if (wide) Modifier else Modifier.windowInsetsPadding(WindowInsets.navigationBars))
            .verticalScroll(rememberScrollState())
            .padding(start = 20.dp, end = 20.dp, top = 14.dp, bottom = 22.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        StepDots(step)
        AnimatedContent(
            targetState = step,
            // A new step comes in from the right while the old one leaves to the left.
            transitionSpec = {
                (slideInHorizontally(tween(450, easing = OnbEase)) { shiftPx } + fadeIn(tween(450)))
                    .togetherWith(slideOutHorizontally(tween(450, easing = OnbEase)) { -shiftPx } + fadeOut(tween(300)))
                    .using(SizeTransform(clip = false))
            },
            modifier = Modifier.fillMaxWidth().padding(top = 18.dp),
            label = "onboardingStep",
        ) { shownStep ->
            when (shownStep) {
                OnboardingStep.Welcome -> WelcomeStep(onNext = { onStepChange(OnboardingStep.Consent) })
                OnboardingStep.Consent -> ConsentStep(actions.onPolicy, actions.onAgree, actions.onDisagree)
                OnboardingStep.Permissions -> PermissionsStep(
                    clipboard = PermissionAsk(clipboardAllowed, actions.onAllowClipboard),
                    onStart = actions.onStart,
                )
            }
        }
    }
}

/** The three dots at the top; the current step's is a longer pill in the accent colour. */
@Composable
private fun StepDots(step: OnboardingStep) {
    val count = OnboardingStep.entries.size
    Row(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier.semantics { contentDescription = "${step.ordinal + 1}/$count" },
    ) {
        OnboardingStep.entries.forEach { dot ->
            val current = dot == step
            val width by animateDpAsState(
                if (current) 18.dp else 6.dp,
                spring(dampingRatio = 0.75f, stiffness = 400f),
                label = "dot",
            )
            Box(
                Modifier
                    .width(width)
                    .height(6.dp)
                    .background(
                        if (current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                        RoundedCornerShape(3.dp),
                    ),
            )
        }
    }
}
