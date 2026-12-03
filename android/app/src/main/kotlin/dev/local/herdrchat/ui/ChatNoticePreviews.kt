package dev.local.herdrchat.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.tooling.preview.Preview
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.net.Part

private fun previewNotice(id: String, kind: Notice.Kind, text: String = "") =
    UiMessage(id = id, role = "notice", ts = "", parts = emptyList(), notice = Notice(kind, text))

private fun previewReply(id: String, text: String) =
    UiMessage(id = id, role = "assistant", ts = "", parts = listOf(Part.Text(text)))

/**
 * 提示行（message-model 06，DESIGN.md `notice-row`）：三种——已压缩上下文（发丝线夹住的分界）、打断、API 出错（原文红字）。
 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatNoticeRowsPreview() {
    chatScreenPreview(
        previewAgent("idle"),
        previewUser("先把导出按钮做完"),
        previewReply("a1", "导出按钮做完了。"),
        previewNotice("n1", Notice.Kind.Compacted),
        previewUser("写一份总结"),
        previewReply("a2", "总结如下：第一"),
        previewNotice("n2", Notice.Kind.Interrupted),
        previewUser("继续"),
        previewNotice("n3", Notice.Kind.ApiError, "API Error: Connection lost mid-response. The response above may be incomplete."),
    )
}
