package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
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
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.Segment
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.segmentParts
import dev.local.herdrchat.ui.Tag
import dev.local.herdrchat.ui.fadingEdges
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

/** 用户消息超过这么多行就默认折叠（T3 Code 的 CollapsibleUserMessageBody）。 */
private const val FOLD_LINES = 12
private val FOLD_FADE = 28.dp

private val UserText = TextStyle(fontSize = Ty.rowSize, lineHeight = Ty.rowLine, color = C.T1)

/**
 * 用户消息：四角 20 圆角的气泡（md.user-bubble 底），最大宽 = 可用宽的 85%，靠右。
 * 过长的消息默认只露前 [FOLD_LINES] 行、底部渐隐，下面一行「展开」。
 */
@Composable
internal fun UserBubble(message: UiMessage, showQueued: Boolean, onRetry: () -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
        Surface(color = C.Bubble, shape = S.userBubble, modifier = Modifier.widthIn(max = maxWidth * 0.85f)) {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                for (segment in segmentParts(message.parts)) {
                    when (segment) {
                        is Segment.Text -> FoldableText(segment.text)
                        is Segment.Reasoning -> ThinkingBlock(text = segment.text, streaming = false)
                        is Segment.Tools -> ToolLogGroup(tools = segment.tools, working = false)
                    }
                }
                if (showQueued) {
                    Tag("排队中 · 本轮结束后处理", modifier = Modifier.padding(top = 5.dp))
                }
                when (message.sendState) {
                    SendState.Sending -> Text("发送中…", fontSize = Ty.microSize, color = C.FgMuted, modifier = Modifier.padding(top = 3.dp))
                    SendState.Failed -> Text(
                        "发送失败，点我重试",
                        fontSize = Ty.microSize,
                        color = C.Danger,
                        modifier = Modifier.padding(top = 3.dp).clickable { onRetry() },
                    )
                    else -> {}
                }
            }
        }
    }
}

@Composable
private fun FoldableText(text: String) {
    val foldable = remember(text) { text.lines().size > FOLD_LINES }
    var expanded by rememberSaveable(text.hashCode()) { mutableStateOf(false) }
    if (foldable && !expanded) {
        Column {
            Text(
                text,
                style = UserText,
                maxLines = FOLD_LINES,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.fillMaxWidth().fadingEdges(bottom = FOLD_FADE),
            )
            Text(
                "展开",
                fontSize = Ty.labelSize,
                fontWeight = FontWeight.Medium,
                color = C.FgMuted,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 44.dp)
                    .wrapContentHeight(Alignment.CenterVertically)
                    .clickable { expanded = true },
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            )
        }
    } else {
        Text(text, style = UserText)
    }
}
