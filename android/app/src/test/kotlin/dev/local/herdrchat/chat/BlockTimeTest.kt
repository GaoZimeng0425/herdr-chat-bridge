package dev.local.herdrchat.chat

import dev.local.herdrchat.net.ImageRef
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.ZoneId

/**
 * 会话页每块的时间签（message-time，规格 `.scratch/message-time/spec.md`）：块靠到它那条消息的 ts（这一条第一行的
 * 时间戳），写法按今天 / 昨天 / 今年更早 / 不是今年分档；没有 ts 的块不出签。
 */
class BlockTimeTest {

    private fun user(id: String, ts: String) = UiMessage(id = id, role = "user", ts = ts, parts = listOf(Part.Text("问")))
    private fun ai(id: String, ts: String, vararg parts: Part = arrayOf(Part.Text("答"))) =
        UiMessage(id = id, role = "assistant", ts = ts, parts = parts.toList())
    private fun notice(id: String, ts: String) =
        UiMessage(id = id, role = "notice", ts = ts, parts = emptyList(), notice = Notice(Notice.Kind.Interrupted))

    // 「现在」= 东八区 2026-12-20 02:30；UTC 那头还是 19 号——「今天」按哪个时区算在这里分叉。时区写死，断言不随机器与时刻变
    private val zone = ZoneId.of("Asia/Shanghai")
    private val nowMs = Instant.parse("2026-12-19T18:30:00Z").toEpochMilli()

    @Test
    fun `今天的每块写时刻 按手机所在时区`() {
        val labels = blockTimeLabels(
            listOf(
                user("u1", "2026-12-20T02:02:11.000Z"),
                ai("a1", "2026-12-20T02:02:40.000Z"),
                ai("a2", "2026-12-20T02:05:00.000Z"),
            ),
            nowMs,
            zone,
        )
        assertEquals("10:02", labels["u1"])
        assertEquals("10:02", labels["a1:0"])
        assertEquals("10:05", labels["a2:0"])
    }

    @Test
    fun `写法按今天 昨天 今年更早 不是今年分档`() {
        // 东八区 12-20 凌晨：按 UTC 算还是 19 号，按手机所在时区算已是今天
        assertEquals("02:30", timeLabel("2026-12-19T18:30:00Z", nowMs, zone))
        assertEquals("昨天 18:00", timeLabel("2026-12-19T10:00:00Z", nowMs, zone))
        assertEquals("12月1日 10:12", timeLabel("2026-12-01T02:12:00Z", nowMs, zone))
        assertEquals("2025年12月18日 10:00", timeLabel("2025-12-18T02:00:00Z", nowMs, zone))
    }

    @Test
    fun `工具组取组里第一个工具所在那条消息的时间`() {
        val labels = blockTimeLabels(
            listOf(
                user("u1", "2026-12-20T02:02:00.000Z"),
                ai("a1", "2026-12-20T02:02:30.000Z", Part.Tool(toolUseId = "t1", name = "Bash", summary = "跑")),
                ai("a2", "2026-12-20T02:04:50.000Z", Part.Tool(toolUseId = "t2", name = "Read", summary = "看")),
            ),
            nowMs,
            zone,
        )
        // 两条消息的工具合成一组；时间是开始的那条（10:02），不是末条（10:04）
        assertEquals("10:02", labels["tools:t1,t2"])
    }

    @Test
    fun `思考块 图片块 提示行也有时间`() {
        val labels = blockTimeLabels(
            listOf(
                ai("a1", "2026-12-20T02:06:00.000Z", Part.Reasoning("想")),
                ai("a2", "2026-12-20T02:07:00.000Z", Part.Image(ImageRef("r1", 0, 1, "image/png", 72))),
                notice("n1", "2026-12-20T02:08:00.000Z"),
            ),
            nowMs,
            zone,
        )
        assertEquals("10:06", labels["reasoning:a1:0"])
        assertEquals("10:07", labels["a2:0"])
        assertEquals("10:08", labels["n1"])
    }

    @Test
    fun `没有 ts 或解析不了的不出签`() {
        val labels = blockTimeLabels(
            listOf(
                // 手机发送请求返回前临时显示的那句：没有 ts
                user("local:1", "").copy(sendState = SendState.Sending),
                user("bad", "not-a-ts"),
                // 组里第一条没有 ts：整组不出（只认第一条）
                ai("e1", "", Part.Tool(toolUseId = "t1", name = "Bash", summary = "跑")),
                ai("a2", "2026-12-20T02:02:00.000Z", Part.Tool(toolUseId = "t2", name = "Read", summary = "看")),
            ),
            nowMs,
            zone,
        )
        assertTrue(labels.isEmpty())
        assertNull(timeLabel("", nowMs, zone))
    }
}
