package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.Ty

/** 提示行文案（message-model 06 票面原文）。 */
internal const val NOTICE_COMPACTED = "已压缩上下文"
internal const val NOTICE_INTERRUPTED = "已打断"

/** API 出错原文最多露几行（原文通常一句；异常长时截断，不撑开列表）。 */
private const val NOTICE_MAX_LINES = 3

/**
 * 提示行（DESIGN.md `notice-row`）：会话里发生过的事，不是谁说的话——居中一行 micro-label，不抢正文。
 * 不加分割线、不用状态色（总规矩 3 / 5）：已压缩上下文、已打断照票面文案，API 出错照原文。
 */
@Composable
fun NoticeRow(notice: Notice, modifier: Modifier = Modifier) {
    val text = when (notice.kind) {
        Notice.Kind.Compacted -> NOTICE_COMPACTED
        Notice.Kind.Interrupted -> NOTICE_INTERRUPTED
        Notice.Kind.ApiError, Notice.Kind.Switched -> notice.text
        Notice.Kind.PeerMessage -> "${notice.text} 发来消息"
    }
    Text(
        text,
        fontSize = Ty.microSize,
        lineHeight = Ty.captionLine,
        color = C.T3,
        textAlign = TextAlign.Center,
        maxLines = NOTICE_MAX_LINES,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier.fillMaxWidth(),
    )
}
