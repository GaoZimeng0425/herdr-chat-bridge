package dev.local.herdrchat.ui.markdown

import android.content.Context
import android.provider.Settings
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** 系统关了动画。 */
internal fun motionless(context: Context): Boolean =
    Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f

/** 微光亮带的宽度（T3 的 SHIMMER_WIDTH）。 */
private val ShimmerBand = 72.dp

/**
 * 进行中的微光：一道定宽的亮带从左扫到右，扫完停一下再扫（节奏取自 T3 Code：扫 1.35s、
 * 停 1.45s）。挂在工具行的「图标 + 标签」整体上。只重绘本节点、不触发重组——进行中的
 * 行每帧都在动，不能让它带着整行重组。
 * 文字用默认的亮度与斜带；骨架屏是一大片色块，用更淡的 [highlight]、更宽的 [band]、竖直的带（[slanted] = false）。
 */
fun Modifier.mdShimmer(highlight: Float = 0.75f, band: Dp = ShimmerBand, slanted: Boolean = true): Modifier = composed {
    val context = LocalContext.current
    // 系统关了动画：只剩静态的文字与图标
    if (remember(context) { motionless(context) }) return@composed Modifier
    val progress by rememberInfiniteTransition(label = "shimmer").animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1_350, delayMillis = 1_450, easing = LinearEasing),
        ),
        label = "progress",
    )
    // 离屏层：SrcAtop 只落在本节点已画出的像素（图标与文字）上
    graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithContent {
            drawContent()
            val width = band.toPx()
            val start = -width + progress * (size.width + width)
            drawRect(
                brush = Brush.linearGradient(
                    listOf(Color.Transparent, Color.White.copy(alpha = highlight), Color.Transparent),
                    start = Offset(start, 0f),
                    end = Offset(start + width, if (slanted) size.height else 0f),
                ),
                blendMode = BlendMode.SrcAtop,
            )
        }
}
