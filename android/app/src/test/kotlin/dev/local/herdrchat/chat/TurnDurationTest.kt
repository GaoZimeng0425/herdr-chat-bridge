package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** turn 耗时小签（07 票）：按 user 消息切 turn，turn 尾块 → 「⏱ Ns/Nm Ns」；
 *  纯客户端 ts 计算，协议零改动。 */
class TurnDurationTest {

    private fun user(id: String, ts: String) = UiMessage(id = id, role = "user", ts = ts, parts = listOf(Part.Text("问")))
    private fun ai(id: String, ts: String, vararg parts: Part = arrayOf(Part.Text("答"))) =
        UiMessage(id = id, role = "assistant", ts = ts, parts = parts.toList())

    private val t0 = "2026-11-22T10:00:00.000Z"
    private fun ts(sec: Int) = "2026-11-22T10:%02d:%02d.000Z".format(sec / 60, sec % 60)

    @Test
    fun `turn 尾块标注耗时 秒与分级格式`() {
        val messages = listOf(
            user("u1", t0),
            ai("a1", ts(3)),
            // turn 尾（Rich 块 a2:0）
            ai("a2", ts(42)),
            user("u2", ts(50)),
            // turn 尾，1m12s
            ai("b1", ts(60 + 62)),
        )
        val labels = turnLabels(messages)
        // displayBlocks key：a2 的 text 段 = "a2:0"；b1 = "b1:0"；仅尾块标注
        assertEquals("⏱ 42s", labels["a2:0"])
        assertEquals("⏱ 1m 12s", labels["b1:0"])
        assertTrue("u1" !in labels && "a1" !in labels)
    }

    @Test
    fun `尾块是工具日志也标注`() {
        val messages = listOf(
            user("u1", t0),
            ai("a1", ts(10), Part.Tool(toolUseId = "t1", name = "Bash", summary = "跑")),
        )
        val labels = turnLabels(messages)
        assertEquals("⏱ 10s", labels["tools:t1"]) // 尾块=工具簇块
    }

    @Test
    fun `短于一秒不显示 解析失败与空 ts 跳过`() {
        val messages = listOf(
            user("u1", t0),
            // <1s
            ai("a1", ts(0)),
            user("u2", ts(5)),
            // 解析失败
            ai("bad", "not-a-ts"),
            user("u3", ""),
            // 起点空 ts
            ai("empty", ts(9)),
        )
        val labels = turnLabels(messages)
        assertTrue(labels.values.none { it.contains("0s") })
        assertTrue("bad:0" !in labels && "empty:0" !in labels)
    }

    @Test
    fun `无 user 前导的开头块不标注`() {
        val messages = listOf(
            // 历史截断开头
            ai("a0", t0),
            user("u1", ts(4)),
            ai("a1", ts(8)),
        )
        val labels = turnLabels(messages)
        assertTrue("a0:0" !in labels)
        assertEquals("⏱ 4s", labels["a1:0"])
    }
}
