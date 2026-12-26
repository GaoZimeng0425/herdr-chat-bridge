package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 提示行（message-model 06：已压缩上下文、打断、API 出错）在展示块里的位置：一条提示消息独占一块，
 * 打断前后工具的跨消息合并；「仅最终回答」也照样留着它；它是末块且 Claude 又在回复时，光标单独一行。
 */
class NoticeBlocksTest {

    private fun ai(id: String, vararg parts: Part) = UiMessage(id, "assistant", "", parts.toList())
    private fun notice(id: String, kind: Notice.Kind, text: String = "") =
        UiMessage(id, "notice", "", emptyList(), notice = Notice(kind, text))
    private fun tool(id: String) = Part.Tool(id, "Bash", "ls", ToolResult(ok = true))

    @Test
    fun `提示消息独占一块 打断前后工具的合并`() {
        val blocks = displayBlocks(
            listOf(
                ai("a1", tool("t1")),
                notice("n1", Notice.Kind.Interrupted),
                ai("a2", tool("t2")),
                notice("n2", Notice.Kind.ApiError, "API Error: Connection lost"),
            ),
        )
        assertEquals(
            listOf(
                "tools:t1",
                "notice n1 Interrupted ",
                "tools:t2",
                "notice n2 ApiError API Error: Connection lost",
            ),
            blocks.map { b ->
                when (b) {
                    is DisplayBlock.Notice -> "notice ${b.key} ${b.notice.kind} ${b.notice.text}"
                    else -> b.key
                }
            },
        )
    }

    @Test
    fun `队友消息开一个新的轮次 前一轮的最后回复与耗时照留`() {
        val messages = listOf(
            UiMessage("u1", "user", "2026-12-01T00:00:00Z", listOf(Part.Text("做"))),
            UiMessage("a1", "assistant", "2026-12-01T00:00:10Z", listOf(Part.Text("第一轮做完"))),
            UiMessage("p1", "notice", "2026-12-01T01:00:00Z", emptyList(), notice = Notice(Notice.Kind.PeerMessage, "builder-a")),
            UiMessage("a2", "assistant", "2026-12-01T01:00:05Z", listOf(tool("t1"), Part.Text("第二轮做完"))),
        )
        assertEquals(
            listOf("u1", "a1:0", "p1", "a2:1"),
            visibleBlocks(displayBlocks(messages), ToolVisibility.Zen).map { it.key },
        )
        assertEquals(mapOf("a1:0" to "⏱ 10s", "a2:1" to "⏱ 5s"), turnLabels(messages))
    }

    @Test
    fun `仅最终回答也留着提示行`() {
        val blocks = displayBlocks(
            listOf(
                UiMessage("u1", "user", "", listOf(Part.Text("做"))),
                ai("a1", tool("t1")),
                notice("n1", Notice.Kind.Compacted),
                ai("a2", Part.Text("好了")),
            ),
        )
        assertEquals(listOf("u1", "n1", "a2:0"), visibleBlocks(blocks, ToolVisibility.Zen).map { it.key })
    }
}
