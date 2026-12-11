package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign

/**
 * "Name: value" for a control squeezed into a header row: one line where it
 * fits, otherwise the name over the value - never broken inside a word - and
 * only then a smaller size, down to the smallest label size.
 */
@Composable
fun HeaderLabel(name: String, value: String, modifier: Modifier = Modifier) {
    val style = LocalTextStyle.current
    val measurer = rememberTextMeasurer()
    BoxWithConstraints(modifier) {
        val oneLine = "$name: $value"
        val fits = measurer.measure(oneLine, style, softWrap = false, maxLines = 1).size.width <= constraints.maxWidth
        Text(
            if (fits) oneLine else "$name:\n$value",
            textAlign = TextAlign.End,
            softWrap = false,
            maxLines = 2,
            autoSize = TextAutoSize.StepBased(
                minFontSize = MaterialTheme.typography.labelSmall.fontSize,
                maxFontSize = style.fontSize,
            ),
        )
    }
}
