package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.Ty

/** 提示行文案（message-model 06 票面原文）。 */
internal const val NOTICE_COMPACTED = "已压缩上下文"
internal const val NOTICE_INTERRUPTED = "已打断"

/** API 出错原文最多露几行（原文通常一句；异常长时截断，不撑开列表）。 */
private const val API_ERROR_MAX_LINES = 3

/**
 * 提示行（DESIGN.md `notice-row`）：会话里发生过的事，不是谁说的话——居中一行 micro-label，不抢正文。
 * 已压缩上下文两侧各一道发丝线（是一道分界：之前的内容 Claude 只记得摘要）；打断是 tertiary 小字；
 * API 出错照原文、md-danger 色。
 */
@Composable
fun NoticeRow(notice: Notice, modifier: Modifier = Modifier) {
    when (notice.kind) {
        Notice.Kind.Compacted -> Row(
            modifier.fillMaxWidth().padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HorizontalDivider(Modifier.weight(1f), thickness = 1.dp, color = C.TagBorder)
            NoticeText(NOTICE_COMPACTED, Modifier.padding(horizontal = 10.dp))
            HorizontalDivider(Modifier.weight(1f), thickness = 1.dp, color = C.TagBorder)
        }
        Notice.Kind.Interrupted -> NoticeText(NOTICE_INTERRUPTED, modifier.fillMaxWidth())
        Notice.Kind.ApiError -> Text(
            notice.text,
            fontSize = Ty.microSize,
            color = C.Danger,
            lineHeight = 16.sp,
            textAlign = TextAlign.Center,
            maxLines = API_ERROR_MAX_LINES,
            overflow = TextOverflow.Ellipsis,
            modifier = modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun NoticeText(text: String, modifier: Modifier = Modifier) {
    Text(text, fontSize = Ty.microSize, color = C.T3, textAlign = TextAlign.Center, modifier = modifier)
}
