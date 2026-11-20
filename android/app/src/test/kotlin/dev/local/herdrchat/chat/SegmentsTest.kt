package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 消息内分段：text 独立成段，连续 tool parts 聚成簇（UI 聚合显示的纯逻辑）。 */
class SegmentsTest {

    private fun text(t: String) = Part.Text(t)
    private fun tool(id: String, name: String = "Bash", ok: Boolean? = null) = Part.Tool(
        toolUseId = id, name = name, summary = "s-$id",
        result = ok?.let { dev.local.herdrchat.net.ToolResult(ok = it, preview = "p-$id") },
    )

    @Test
    fun `text 独立段 连续工具聚簇`() {
        val parts = listOf(
            text("我来看下。"), tool("t1"), tool("t2"), tool("t3"), text("找到了。"),
        )
        val segments = segmentParts(parts)
        assertEquals(3, segments.size)
        assertTrue(segments[0] is Segment.Text && (segments[0] as Segment.Text).text == "我来看下。")
        val cluster = segments[1] as Segment.Tools
        assertEquals(listOf("t1", "t2", "t3"), cluster.tools.map { it.toolUseId })
        assertTrue(segments[2] is Segment.Text)
    }

    @Test
    fun `text 把工具流切成多簇`() {
        val parts = listOf(tool("a"), text("中间插话"), tool("b"))
        val segments = segmentParts(parts)
        assertEquals(3, segments.size)
        assertEquals(1, (segments[0] as Segment.Tools).tools.size)
        assertEquals(1, (segments[2] as Segment.Tools).tools.size)
    }

    @Test
    fun `簇摘要按工具名计数 从多到少`() {
        val parts = listOf(
            tool("a", name = "Bash"), tool("b", name = "Bash"), tool("c", name = "Read"), tool("d", name = "Bash"),
        )
        val summary = (segmentParts(parts)[0] as Segment.Tools).summary()
        assertEquals("Bash ×3 · Read ×1", summary)
    }

    @Test
    fun `簇进行中判定 任一工具无 result`() {
        assertTrue((segmentParts(listOf(tool("a"), tool("b", ok = true)))[0] as Segment.Tools).running)
        assertTrue(!(segmentParts(listOf(tool("a", ok = true)))[0] as Segment.Tools).running)
    }

    @Test
    fun `空消息无段 纯文本单段`() {
        assertTrue(segmentParts(emptyList()).isEmpty())
        assertEquals(1, segmentParts(listOf(text("hi"))).size)
    }
}
