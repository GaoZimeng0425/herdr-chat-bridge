package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 消息内分段：text 独立成段，连续 tool parts 聚成簇（UI 聚合显示的纯逻辑）。 */
class SegmentsTest {

    private fun text(t: String) = Part.Text(t)
    private fun think(t: String, ms: Long? = null) = Part.Reasoning(t, ms)
    private fun tool(id: String, name: String = "Bash", ok: Boolean? = null) = Part.Tool(
        toolUseId = id,
        name = name,
        summary = "s-$id",
        result = ok?.let { dev.local.herdrchat.net.ToolResult(ok = it, preview = "p-$id") },
    )

    @Test
    fun `text 独立段 连续工具聚簇`() {
        val parts = listOf(
            text("我来看下。"),
            tool("t1"),
            tool("t2"),
            tool("t3"),
            text("找到了。"),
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

    private fun clusterTools(parts: List<Part>) = (segmentParts(parts)[0] as Segment.Tools).tools

    @Test
    fun `闭合摘要动词化统计 固定语序`() {
        val parts = listOf(
            tool("a", name = "Bash"),
            tool("b", name = "Read"),
            tool("c", name = "Bash"),
            tool("d", name = "Edit"),
            tool("e", name = "Bash"),
            tool("f", name = "Grep"),
            tool("g", name = "Write"),
            tool("h", name = "Glob"),
            tool("i", name = "NotebookEdit"),
        )
        assertEquals("浏览 3 · 执行 3 · 修改 3", clusterTools(parts).summary())
    }

    @Test
    fun `未收录工具不计入 全不认识兜底工具计数`() {
        val unknown = listOf(tool("a", name = "WebSearch"), tool("b", name = "TodoWrite"))
        assertEquals("工具 ×2", clusterTools(unknown).summary())
        // 混合时认识的照常统计，未收录静默不计
        val mixed = listOf(tool("c", name = "Read"), tool("d", name = "WebSearch"))
        assertEquals("浏览 1", clusterTools(mixed).summary())
    }

    @Test
    fun `组头运行中显示最新未闭合工具摘要`() {
        val parts = listOf(tool("t1", ok = true), tool("t2"), tool("t3"))
        assertEquals("s-t3", clusterTools(parts).headline())
    }

    @Test
    fun `组头运行中最新工具空摘要回落动词统计`() {
        val parts = listOf(tool("t1", name = "Read", ok = true), Part.Tool("t2", name = "Bash", summary = "", result = null))
        assertEquals("浏览 1 · 执行 1", clusterTools(parts).headline())
    }

    @Test
    fun `组头全闭合回落动词化统计`() {
        val tools = listOf(tool("t1", name = "Read", ok = true), tool("t2", name = "Bash", ok = true))
        assertEquals("浏览 1 · 执行 1", tools.headline())
    }

    @Test
    fun `簇进行中判定 任一工具无 result`() {
        assertTrue(clusterTools(listOf(tool("a"), tool("b", ok = true))).running)
        assertTrue(!clusterTools(listOf(tool("a", ok = true))).running)
    }

    @Test
    fun `空消息无段 纯文本单段`() {
        assertTrue(segmentParts(emptyList()).isEmpty())
        assertEquals(1, segmentParts(listOf(text("hi"))).size)
    }

    // —— reasoning 思考段（05 票）：连续合并、时长求和 ——

    @Test
    fun `连续 reasoning 合并一段 时长求和`() {
        val parts = listOf(think("想想", 3_000), think("再想想", 2_000), text("结论"))
        val segments = segmentParts(parts)
        assertEquals(2, segments.size)
        val seg = segments[0] as Segment.Reasoning
        assertEquals("想想\n\n再想想", seg.text)
        assertEquals(5_000L, seg.durationMs)
    }

    @Test
    fun `text 与 tool 打断 reasoning 各自成段`() {
        val parts = listOf(think("第一段"), text("插话"), think("第二段"))
        assertEquals(3, segmentParts(parts).size)
    }

    @Test
    fun `Claude 无时长合并仍无时长`() {
        val parts = listOf(think("a"), think("b"))
        val seg = segmentParts(parts)[0] as Segment.Reasoning
        assertEquals("a\n\nb", seg.text)
        assertNull(seg.durationMs)
    }

    // —— displayBlocks：跨消息压平 ——

    private fun ai(id: String, vararg parts: Part) = UiMessage(id = id, role = "assistant", ts = "", parts = parts.toList())
    private fun user(id: String, t: String) = UiMessage(id = id, role = "user", ts = "", parts = listOf(text(t)))

    @Test
    fun `连续纯工具消息合成一簇`() {
        val blocks = displayBlocks(
            listOf(
                ai("m1", text("我来看下")),
                ai("m2", tool("t1"), tool("t2")),
                ai("m3", tool("t3")),
            ),
        )
        assertEquals(2, blocks.size)
        assertEquals("我来看下", (blocks[0] as DisplayBlock.Rich).text)
        val group = blocks[1] as DisplayBlock.Tools
        assertEquals(listOf("t1", "t2", "t3"), group.tools.map { it.toolUseId })
    }

    @Test
    fun `消息尾部工具与下一条消息的工具相连也合并`() {
        val blocks = displayBlocks(
            listOf(
                ai("m1", text("查一下"), tool("t1")),
                ai("m2", tool("t2")),
                ai("m3", text("结果在这")),
            ),
        )
        assertEquals(3, blocks.size)
        assertEquals(listOf("t1", "t2"), (blocks[1] as DisplayBlock.Tools).tools.map { it.toolUseId })
        assertEquals("结果在这", (blocks[2] as DisplayBlock.Rich).text)
    }

    @Test
    fun `跨消息 reasoning 合并成一卡 tool 与 user 打断`() {
        val blocks = displayBlocks(
            listOf(
                ai("m1", think("我想想", 1_000)),
                ai("m2", think("继续想", 2_000)),
                ai("m3", text("结论")),
                ai("m4", think("m4 独立")),
            ),
        )
        assertEquals(3, blocks.size)
        val card = blocks[0] as DisplayBlock.Reasoning
        assertEquals("我想想\n\n继续想", card.text)
        assertEquals(3_000L, card.durationMs)
        assertTrue(blocks[1] is DisplayBlock.Rich)
        assertEquals("m4 独立", (blocks[2] as DisplayBlock.Reasoning).text)
    }

    @Test
    fun `user 消息打断工具合并`() {
        val blocks = displayBlocks(
            listOf(
                ai("m1", tool("t1")),
                user("u1", "停一下"),
                ai("m2", tool("t2")),
            ),
        )
        assertEquals(3, blocks.size)
        assertTrue(blocks[0] is DisplayBlock.Tools && blocks[1] is DisplayBlock.User && blocks[2] is DisplayBlock.Tools)
    }

    @Test
    fun `key 全局唯一 text 段带序号`() {
        val blocks = displayBlocks(
            listOf(
                ai("m1", text("a"), tool("t1"), text("b")),
                ai("m2", text("c")),
            ),
        )
        assertEquals(4, blocks.size)
        assertEquals(blocks.size, blocks.map { it.key }.toSet().size)
        assertEquals("m1:0", (blocks[0] as DisplayBlock.Rich).key)
        assertEquals("m1:2", (blocks[2] as DisplayBlock.Rich).key)
    }

    @Test
    fun `空列表与纯 user 消息`() {
        assertTrue(displayBlocks(emptyList()).isEmpty())
        val blocks = displayBlocks(listOf(user("u1", "hi")))
        assertEquals("u1", (blocks[0] as DisplayBlock.User).message.id)
    }
}
