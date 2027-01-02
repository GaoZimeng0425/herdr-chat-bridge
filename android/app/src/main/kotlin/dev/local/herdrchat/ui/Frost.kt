package dev.local.herdrchat.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.LinearGradientShader
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shader
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/**
 * 磨砂玻璃标准件（DESIGN.md `frost`）：模糊它背后滚过的内容，挂在浮于 [state] 那块内容之上的件上。
 * 整条通栏（[shape] 缺省的矩形）只用作顶栏：下沿多出 `frost-fade` 一段渐隐，件里的东西压在渐隐之上。
 * 通栏不描边（描了像分割线）；浮起的胶囊给 [outline]。
 */
@Composable
fun Modifier.frosted(state: HazeState, shape: Shape = RectangleShape, outline: Boolean = false): Modifier {
    val bar = shape == RectangleShape
    val fade = with(LocalDensity.current) { S.frostFade.toPx() }
    return clip(shape)
        .hazeEffect(
            state,
            HazeStyle(
                backgroundColor = C.Bg,
                tints = listOf(HazeTint(Color.Black.copy(alpha = 0.45f)), HazeTint(Color.White.copy(alpha = 0.06f))),
                blurRadius = S.frostBlur,
                noiseFactor = 0f,
            ),
        ) {
            // Android 11 及以下 Haze 默认只盖一层半透明底，开了才真模糊
            blurEnabled = true
            if (bar) mask = BottomFade(fade)
        }
        .then(if (bar) Modifier.padding(bottom = S.frostFade) else Modifier)
        .then(if (outline) Modifier.border(1.dp, C.PillStroke, shape) else Modifier)
}

/** 蒙版：整块不透明，最下面 [height] 像素渐变到透明。 */
private data class BottomFade(val height: Float) : ShaderBrush() {
    override fun createShader(size: Size): Shader = LinearGradientShader(
        from = Offset(0f, size.height - height),
        to = Offset(0f, size.height),
        colors = listOf(Color.Black, Color.Transparent),
    )
}
