package dev.local.herdrchat.widget

import dev.local.herdrchat.net.Agent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime

/** widget 快照：排序复用 Inbox 分组序（需要你置顶）、序列化 round-trip、数据年龄。 */
class WidgetStateTest {

    private fun a(
        t: String,
        state: String? = "idle",
        pinned: Boolean = false,
        where: String = "MEETING / 1",
        title: String = t,
        stateSince: Long = 0,
        turn: Long = 0,
        seen: Long = 0,
    ) = Agent(
        terminal = t,
        title = title,
        where = where,
        state = state,
        pinned = pinned,
        stateSince = stateSince,
        turn = turn,
        seen = seen,
    )

    @Test
    fun `widgetRows 同样未读在前 排序出自分组函数`() {
        // 小部件不单独改代码（parity-1-discover 01）：与 Inbox / 空间详情同一口径
        val agents = listOf(
            a("d1", state = "done", turn = 3, seen = 3),
            a("d2", state = "done", turn = 2, seen = 1),
        )
        assertEquals(listOf("d2", "d1"), widgetRows(agents).map { it.terminal })
    }

    @Test
    fun `widgetRows 复用 Inbox 序 需要你置顶 title 空回退 where`() {
        val agents = listOf(
            a("t1", state = "idle"),
            a("t2", state = "working"),
            a("t3", state = "idle", pinned = true),
            a("t4", state = "done"),
            a("t5", state = "blocked"),
            a("t6", state = "error"),
            a("t7", state = "working", title = "", where = "SPACE7 / 2"),
        )
        val rows = widgetRows(agents)
        assertEquals(listOf("t5", "t6", "t3", "t2", "t7", "t1", "t4"), rows.map { it.terminal })
        assertEquals("SPACE7 / 2", rows.first { it.terminal == "t7" }.title) // title 空回退 where
        assertEquals("SPACE7 / 2", rows.first { it.terminal == "t7" }.where)
        assertEquals(42L, widgetRows(listOf(a("t", stateSince = 42)))[0].stateSince)

        // null state 不进 Inbox 序（同 app：未知状态不上屏）；上屏行的 state 保持原样
        assertTrue(widgetRows(listOf(a("t", state = null))).isEmpty())
        assertEquals("blocked", widgetRows(listOf(a("t", state = "blocked")))[0].state)
    }

    @Test
    fun `快照序列化 round-trip 坏 JSON 返回 null 不抛`() {
        val state = WidgetState(online = true, snapshotAt = 1732_100_000_000, rows = listOf(WidgetRow("t1", "标题", "M / 1", "blocked", 7)))
        assertEquals(state, decodeWidgetState(encodeWidgetState(state)))
        assertNull(decodeWidgetState("not json"))
    }

    @Test
    fun `数据时刻 当天只给时分 跨天带日期`() {
        val zone = ZoneId.of("UTC")
        fun at(day: Int, hour: Int, minute: Int): Long =
            ZonedDateTime.of(2026, 12, day, hour, minute, 0, 0, zone).toInstant().toEpochMilli()
        assertEquals("20:58", snapshotTimeLabel(nowMs = at(3, 21, 4), snapshotAtMs = at(3, 20, 58), zone))
        // 跨了午夜：只给「23:50」会被读成「20 分钟前」，其实是 24 小时 20 分钟前
        assertEquals("12-02 23:50", snapshotTimeLabel(nowMs = at(3, 0, 10), snapshotAtMs = at(2, 23, 50), zone))
    }
}
