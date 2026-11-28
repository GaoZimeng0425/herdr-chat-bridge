package dev.local.herdrchat.ui.markdown

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color

/**
 * 进行中的微光：一道亮带扫过文字，扫完停一下再扫（节奏取自 T3 Code：扫 1.35s、停 1.45s）。
 * 只重绘本节点、不触发重组——进行中的工具行每帧都在动，不能让它带着整行重组。
 */
fun Modifier.mdShimmer(): Modifier = composed {
    val progress by rememberInfiniteTransition(label = "shimmer").animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1_350, delayMillis = 1_450, easing = LinearEasing),
        ),
        label = "progress",
    )
    drawWithContent {
        drawContent()
        val band = size.width * 0.4f
        val start = -band + progress * (size.width + 2 * band)
        drawRect(
            brush = Brush.linearGradient(
                listOf(Color.Transparent, Color.White.copy(alpha = 0.75f), Color.Transparent),
                start = Offset(start, 0f),
                end = Offset(start + band, size.height),
            ),
            blendMode = BlendMode.SrcAtop,
        )
    }
}
