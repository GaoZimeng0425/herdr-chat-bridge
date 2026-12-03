package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 消息内分段：text 独立成段，连续 tool parts 聚成簇（UI 聚合显示的纯逻辑）。 */
class SegmentsTest {

    private fun text(t: String) = Part.Text(t)
    private fun think(t: String) = Part.Reasoning(t)
    private fun tool(id: String, name: String = "Bash", ok: Boolean? = null) = Part.Tool(
        toolUseId = id,
        name = name,
        summary = "s-$id",
        result = ok?.let { dev.local.herdrchat.net.ToolResult(ok = it, preview = "p-$id") },
    )

    @Test
    fun `只有图的 AI 消息成一块图片 把前后的工具组断开`() {
        val image = Part.Image(dev.local.herdrchat.net.ImageRef("r1", 0, 1, "image/png", 72))
        fun ai(id: String, vararg parts: Part) = UiMessage(id = id, role = "assistant", ts = "", parts = parts.toList())
        val blocks = displayBlocks(listOf(ai("a1", tool("t1")), ai("r1", image), ai("a2", tool("t2"))))
        assertEquals(
            listOf("tools:t1", "r1:0", "tools:t2"),
            blocks.map { it.key },
        )
        assertEquals(listOf(image.ref), (blocks[1] as DisplayBlock.Images).refs)
    }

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

    @Test
    fun `空消息无段 纯文本单段`() {
        assertTrue(segmentParts(emptyList()).isEmpty())
        assertEquals(1, segmentParts(listOf(text("hi"))).size)
    }

    // —— reasoning 思考段（05 票）：连续合并 ——

    @Test
    fun `连续 reasoning 合并一段`() {
        val parts = listOf(think("想想"), think("再想想"), text("结论"))
        val segments = segmentParts(parts)
        assertEquals(2, segments.size)
        val seg = segments[0] as Segment.Reasoning
        assertEquals("想想\n\n再想想", seg.text)
    }

    @Test
    fun `text 与 tool 打断 reasoning 各自成段`() {
        val parts = listOf(think("第一段"), text("插话"), think("第二段"))
        assertEquals(3, segmentParts(parts).size)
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
                ai("m1", think("我想想")),
                ai("m2", think("继续想")),
                ai("m3", text("结论")),
                ai("m4", think("m4 独立")),
            ),
        )
        assertEquals(3, blocks.size)
        val card = blocks[0] as DisplayBlock.Reasoning
        assertEquals("我想想\n\n继续想", card.text)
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

    @Test
    fun `前插更早思考消息后 既有思考块的 key 保持不变且同消息多段不撞 key`() {
        val tail = listOf(ai("m10", think("思路 A"), text("正文"), think("思路 B")))
        val before = displayBlocks(tail)
        val keysBefore = before.filterIsInstance<DisplayBlock.Reasoning>().map { it.key }
        assertEquals(2, keysBefore.toSet().size)

        val prepended = listOf(ai("m1", think("更早思考"), text("更早正文"))) + tail
        val after = displayBlocks(prepended)
        val keysAfter = after.filterIsInstance<DisplayBlock.Reasoning>().takeLast(2).map { it.key }
        assertEquals(keysBefore, keysAfter)
    }
}
