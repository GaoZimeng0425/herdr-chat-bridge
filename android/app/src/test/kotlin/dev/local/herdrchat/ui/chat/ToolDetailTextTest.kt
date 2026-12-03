package dev.local.herdrchat.ui.chat

import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.ToolDetailSection
import dev.local.herdrchat.ui.theme.C
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 工具调用详情页的纯文字规则（tool-detail）：长文分块、改动着色、复制用的纯文本。 */
class ToolDetailTextTest {

    @Test
    fun `短文一块 空串也给一块`() {
        assertEquals(listOf("a\nb"), detailChunks("a\nb", maxChars = 10))
        assertEquals(listOf(""), detailChunks(""))
    }

    @Test
    fun `长文按行切块 每块不超上限 拼回去一字不差`() {
        val text = (1..50).joinToString("\n") { "第 $it 行：跑一遍单测" }
        val chunks = detailChunks(text, maxChars = 40)
        assertTrue("应当切成多块，实际 ${chunks.size}", chunks.size > 1)
        assertTrue(chunks.all { it.length <= 40 })
        assertEquals(text, chunks.joinToString("\n"))
    }

    @Test
    fun `一行比一块还长 从块首硬切 不丢字`() {
        val text = "x".repeat(45) + "\n尾行"
        assertEquals(listOf("x".repeat(20), "x".repeat(20), "x".repeat(5) + "\n尾行"), detailChunks(text, maxChars = 20))
    }

    @Test
    fun `改动段逐行着色 行头点缀色 加的成功色 删的失败色 其余不着色`() {
        val chunk = "@@ -1,2 +1,3 @@\n context\n+added\n-removed"
        val colored = diffText(chunk)
        assertEquals(chunk, colored.text)
        assertEquals(
            listOf("@@ -1,2 +1,3 @@" to C.Tint, "+added" to C.Success, "-removed" to C.Danger),
            colored.spanStyles.map { chunk.substring(it.start, it.end) to it.item.color },
        )
    }

    @Test
    fun `复制的纯文本是每段标题加正文 段间空一行`() {
        val detail = ToolDetail(
            name = "Bash",
            summary = "跑一遍单测",
            ok = true,
            sections = listOf(
                ToolDetailSection(ToolDetailSection.Kind.Text, "命令", "npm test"),
                ToolDetailSection(ToolDetailSection.Kind.Text, "输出", "ok"),
            ),
        )
        assertEquals("命令\nnpm test\n\n输出\nok", detailText(detail))
    }
}
