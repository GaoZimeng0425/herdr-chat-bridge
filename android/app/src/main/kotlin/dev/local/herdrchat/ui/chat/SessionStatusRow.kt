package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.SessionStatus
import dev.local.herdrchat.ui.HarnessLogo
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.Tag
import dev.local.herdrchat.ui.UsageBar
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import kotlin.math.roundToInt

/**
 * 会话页状态行（DESIGN.md `session-status-row`）：chat-header 的最后一行——harness logo · 模型（高亮小胶囊）· effort ·
 * 上下文用量进度条 · 已用百分比。内容是纯函数 [dev.local.herdrchat.chat.sessionStatusFor] 算好的 [SessionStatus]
 * （缺哪项不显示哪项）；没有上下文读数时条和百分比都不出，[chevron]（这一行是标题区最后一行时的下箭头）就跟在最后一项后面。
 */
@Composable
fun SessionStatusRow(status: SessionStatus, chevron: Boolean, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier.padding(top = S.sessionStatusTop),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(S.sessionStatusGap),
    ) {
        status.kind?.let { HarnessLogo(it) }
        if (status.model.isNotEmpty()) {
            Tag(status.model, Modifier.widthIn(max = S.sessionModelMax), pill = true, highlight = true)
        }
        if (status.effort.isNotEmpty()) {
            Text(status.effort, fontSize = 11.sp, color = C.T2, maxLines = 1)
        }
        status.usage?.let { usage ->
            // 读屏在条上念「上下文已用 N%」；旁边写的百分比是同一个数——清掉它的语义，不重复念
            val percent = (usage.ratio * 100).roundToInt()
            UsageBar(
                usage.ratio,
                usage.tone,
                Modifier
                    .weight(1f)
                    .widthIn(min = S.sessionStatusBarMin)
                    .height(S.sessionStatusBarHeight)
                    .clip(S.pill)
                    .semantics { contentDescription = "上下文已用 $percent%" },
            )
            Text("$percent%", fontSize = 11.sp, color = C.T2, maxLines = 1, modifier = Modifier.clearAndSetSemantics { })
        }
        if (chevron) Icon(HerdrIcons.ExpandMore, contentDescription = null, tint = C.T3, modifier = Modifier.size(12.dp))
    }
}
