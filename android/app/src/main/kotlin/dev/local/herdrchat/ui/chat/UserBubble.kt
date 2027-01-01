package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.MeasurePolicy
import androidx.compose.ui.layout.MultiContentMeasurePolicy
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.Segment
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.segmentParts
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.markdown.MarkdownContent
import dev.local.herdrchat.ui.markdown.MarkdownTone
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

/**
 * 用户消息：靠右的气泡（md-user-bubble 底、四角 20 圆角），最大宽 = 可用宽的 85%，
 * 文字按 markdown 渲染（正文刻度）。过长的消息默认折叠，见 [FoldableBody]。
 * [waiting]（新消息模型 05）：回复中途说的、Claude 还没接收的那句——整只气泡调灰（[C.WaitingAlpha]）、末尾一行「等待中」
 * （DESIGN.md `user-bubble-waiting`）。
 */
@Composable
internal fun UserBubble(
    message: UiMessage,
    onRetry: () -> Unit,
    waiting: Boolean = false,
    images: ChatImages = ChatImages.Placeholder,
) {
    BoxWithConstraints(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
        // 长按气泡里的文字复制你说的原文（moshi-parity 03）：各段文字按空行接起来，图片不带；
        // 挂在 markdown 的段落上（不是气泡外层）——「展开全文」行、工具行各管各的，带链接的段落也吃得到
        val plainText = remember(message.id, message.parts) {
            message.parts.filterIsInstance<Part.Text>().joinToString("\n\n") { it.text }
        }
        Surface(
            color = C.Bubble,
            shape = S.userBubble,
            modifier = Modifier
                .widthIn(max = maxWidth * USER_BUBBLE_MAX_WIDTH)
                .alpha(if (waiting) C.WaitingAlpha else 1f),
        ) {
            Column(Modifier.padding(horizontal = S.userBubblePaddingH, vertical = S.userBubblePaddingV)) {
                for (segment in segmentParts(message.parts)) {
                    when (segment) {
                        // T3：用户消息保留换行（preserveSoftBreaks），行内代码带浅底
                        is Segment.Text -> FoldableBody(stateKey = segment.text) {
                            MarkdownContent(segment.text, tone = MarkdownTone.User, preserveSoftBreaks = true, longPressCopyText = plainText)
                        }
                        is Segment.Reasoning -> ThinkingBlock(text = segment.text, streaming = false)
                        is Segment.Tools -> ToolLogGroup(tools = segment.tools, working = false)
                        // 你粘贴的图（message-model 08）：画在文字之后
                        is Segment.Images -> ChatImageColumn(segment.refs, images, Modifier.padding(top = 6.dp))
                    }
                }
                if (waiting) {
                    Text(WAITING_LABEL, fontSize = Ty.microSize, color = C.T2, modifier = Modifier.padding(top = 3.dp))
                }
                // 发送在途的等待由列表末尾统一的 WaitingReplyRow 承接；气泡只在失败时标红提示重试
                if (message.sendState == SendState.Failed) {
                    Text(
                        "发送失败，点我重试",
                        fontSize = Ty.microSize,
                        color = C.Danger,
                        modifier = Modifier.padding(top = 3.dp).clickable { onRetry() },
                    )
                }
            }
        }
    }
}

/** 等待中占位气泡末尾的那一行（DESIGN.md `user-bubble-waiting`）。 */
internal const val WAITING_LABEL = "等待中"

/** T3：用户气泡最大宽 = 可用宽的 85%。 */
private const val USER_BUBBLE_MAX_WIDTH = 0.85f

/**
 * 可折叠的消息体（对齐 T3 的 CollapsibleUserMessageBody）：内容总高达到 [S.userFoldThreshold]
 * 才算「可折叠」，折叠时只露 [S.userFoldHeight] 那么高、底部渐隐到气泡底色，下面给一行「展开」。
 *
 * 折不折在一次布局里当场定——先问内容的固有高度（它在这个宽度下会有多高），再按最终的
 * 约束量一次：首帧就是最终形态，不会先全展开量一次、下一帧才收起。折叠时正文那层拿到
 * 的高度约束就是折叠线，裁在布局上，所以绘制、语义树、无障碍三处看到的边界一致，
 * 正文不会压到「展开」行上。
 */
@Composable
private fun FoldableBody(stateKey: Any, content: @Composable () -> Unit) {
    var expanded by rememberSaveable(stateKey) { mutableStateOf(false) }
    val bodyPolicy = remember(stateKey) {
        MeasurePolicy { measurables, constraints ->
            // 这个槽里只有一项：内容不限高量出来，这一层按外层给的约束定高并裁掉溢出
            val placeable = measurables.first().measure(constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity))
            layout(placeable.width, constraints.constrainHeight(placeable.height)) { placeable.place(0, 0) }
        }
    }
    // 「已展开」在创建时定格成普通值：度量过程不跟踪快照状态，变了就换一份策略，布局节点随之重新度量
    val outerPolicy = remember(stateKey, expanded) {
        MultiContentMeasurePolicy { measurables, constraints ->
            // 每个内容槽给的是一个列表（一个槽可能产出多项），这里每个槽各只有一项
            val (body, fade, showMore) = measurables.map { it.first() }
            val loose = constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity)
            val fullHeight = body.maxIntrinsicHeight(constraints.maxWidth)
            val tall = fullHeight >= S.userFoldThreshold.roundToPx()
            val folded = !expanded && tall
            if (!folded) {
                val placeable = body.measure(loose)
                // 展开之后够高的消息下面留一行「收起」；本来就不高的消息没有这一行
                val showMorePlaceable = if (tall) showMore.measure(loose) else null
                val width = maxOf(placeable.width, showMorePlaceable?.width ?: 0)
                layout(width, placeable.height + (showMorePlaceable?.height ?: 0)) {
                    placeable.place(0, 0)
                    // 这一行靠右贴着气泡边
                    showMorePlaceable?.place(width - showMorePlaceable.width, placeable.height)
                }
            } else {
                val visible = minOf(fullHeight, S.userFoldHeight.roundToPx())
                val fadeHeight = minOf(S.userFoldFade.roundToPx(), visible)
                val bodyPlaceable = body.measure(constraints.copy(minHeight = 0, maxHeight = visible))
                val fadePlaceable = fade.measure(
                    constraints.copy(minWidth = bodyPlaceable.width, maxWidth = bodyPlaceable.width, minHeight = fadeHeight, maxHeight = fadeHeight),
                )
                val showMorePlaceable = showMore.measure(loose)
                val width = maxOf(bodyPlaceable.width, showMorePlaceable.width)
                layout(width, visible + showMorePlaceable.height) {
                    bodyPlaceable.place(0, 0)
                    fadePlaceable.place(0, visible - fadeHeight)
                    showMorePlaceable.place(width - showMorePlaceable.width, visible)
                }
            }
        }
    }
    // 这几层都不占满宽度：气泡要包住文字，最宽到 85%
    Layout(
        contents = listOf(
            {
                Layout(
                    content = { Box { content() } },
                    modifier = Modifier.clipToBounds(),
                    measurePolicy = bodyPolicy,
                )
            },
            { Box(Modifier.fillMaxWidth().background(Brush.verticalGradient(0f to C.Bubble.copy(alpha = 0f), 1f to C.Bubble))) },
            { ShowMoreRow(expanded = expanded) { expanded = !expanded } },
        ),
        measurePolicy = outerPolicy,
    )
}

/** 「展开全文 / 收起」行（T3 的 Show full message / Show less）：上距 [S.userShowMoreTop]、最小高
 *  [S.userShowMoreMin]、文字靠右、78% 白；整行可点，按下反馈裁进圆角（总规矩 7）。 */
@Composable
private fun ShowMoreRow(expanded: Boolean, onToggle: () -> Unit) {
    Box(
        Modifier
            .fillMaxWidth()
            .padding(top = S.userShowMoreTop)
            .heightIn(min = S.userShowMoreMin)
            .clip(S.toolRowPress)
            .clickable(onClick = onToggle),
        contentAlignment = Alignment.CenterEnd,
    ) {
        Text(
            if (expanded) "收起" else "展开全文",
            fontSize = Ty.labelSize,
            fontWeight = FontWeight.Medium,
            color = C.T1.copy(alpha = USER_TEXT_MUTED_ALPHA),
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
        )
    }
}

/** T3：用户气泡里的次要文字 = 78% 白（user-bubble-foreground-muted）。 */
private const val USER_TEXT_MUTED_ALPHA = 0.78f
