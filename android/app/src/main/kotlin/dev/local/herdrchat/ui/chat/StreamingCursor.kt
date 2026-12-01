package dev.local.herdrchat.ui.chat

import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.unit.em
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

/** 语义树里光标节点的标记（行为测试按它数个数）。 */
internal const val STREAMING_CURSOR_TAG = "streaming-cursor"

/** 一闪的周期：亮一半、灭一半，硬切（DESIGN.md `streaming-cursor`）。 */
private const val BLINK_MS = 1000

private const val CURSOR_INLINE_ID = "streaming-cursor"

/**
 * 打字光标（mods-live-channel 07，DESIGN.md `components.streaming-cursor`）：tint 色竖条（与输入框光标同色），
 * 1 秒一闪。透明度只在绘制阶段读，闪烁不引起重组。高度由调用方定（行内 = 1em，单独一行 = 正文字号）。
 */
@Composable
internal fun StreamingCursor(modifier: Modifier = Modifier) {
    val alpha = rememberInfiniteTransition(label = "cursor").animateFloat(
        initialValue = 1f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            keyframes {
                durationMillis = BLINK_MS
                1f at 0
                1f at BLINK_MS / 2 - 1
                0f at BLINK_MS / 2
                0f at BLINK_MS - 1
            },
        ),
        label = "cursorAlpha",
    )
    Box(
        modifier
            .testTag(STREAMING_CURSOR_TAG)
            .width(S.cursorWidth)
            .graphicsLayer { this.alpha = alpha.value }
            .background(C.Tint),
    )
}

/** 正文末尾贴着光标：在最后一个字后面放一个 0.5em 宽、1em 高的行内占位，竖条靠左。 */
@Composable
internal fun TextWithCursor(text: String, style: TextStyle) {
    val annotated = buildAnnotatedString {
        append(text)
        appendInlineContent(CURSOR_INLINE_ID, "▍")
    }
    val inline = mapOf(
        CURSOR_INLINE_ID to InlineTextContent(
            Placeholder(width = 0.5.em, height = 1.em, placeholderVerticalAlign = PlaceholderVerticalAlign.TextCenter),
        ) {
            Box(contentAlignment = Alignment.CenterStart) { StreamingCursor(Modifier.fillMaxHeight()) }
        },
    )
    Text(annotated, style = style, inlineContent = inline)
}

/** 单独一行的光标（Claude 还没出字、或末块不是纯文本）：行高同正文，竖条高 = 正文字号。 */
@Composable
internal fun StreamingCursorLine() {
    val density = LocalDensity.current
    val line = with(density) { Ty.bodyLine.toDp() }
    val bar = with(density) { Ty.bodySize.toDp() }
    Box(Modifier.height(line), contentAlignment = Alignment.CenterStart) { StreamingCursor(Modifier.height(bar)) }
}
