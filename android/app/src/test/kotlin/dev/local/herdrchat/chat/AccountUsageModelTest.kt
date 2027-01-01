package dev.local.herdrchat.chat

import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.net.UsageWindow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime

/** 账户用量（session-info 03）纯逻辑：标题行小条、用量页两行、用完警告、更新时间。 */
class AccountUsageModelTest {

    private val zone = ZoneId.of("Asia/Shanghai")
    private val now = ZonedDateTime.of(2026, 12, 3, 14, 0, 0, 0, zone).toInstant().toEpochMilli()
    private val minute = 60_000L
    private val hour = 60 * minute

    private fun usage(vararg windows: UsageWindow, measuredAt: Long = now) = AccountUsage(windows.toList(), measuredAt)

    @Test
    fun `小条取 5 小时窗口 百分比四舍五入 按上下文同一套分档上色`() {
        val chip = usageChipFor(usage(UsageWindow("five_hour", 47.5, now + hour), UsageWindow("seven_day", 90.0, now + 50 * hour)), now)!!
        assertEquals("5h 48%", chip.label)
        assertEquals(ContextTone.Low, chip.tone)
        assertEquals(0.475f, chip.ratio, 0.0001f)
        assertEquals(ContextTone.Medium, usageChipFor(usage(UsageWindow("five_hour", 50.0, now + hour)), now)!!.tone)
        assertEquals(ContextTone.High, usageChipFor(usage(UsageWindow("five_hour", 80.0, now + hour)), now)!!.tone)
    }

    @Test
    fun `没有 5 小时窗口时退到 7 天 都没有或取不到时不显示小条`() {
        assertEquals("7d 64%", usageChipFor(usage(UsageWindow("seven_day", 64.0, 0)), now)!!.label)
        assertNull(usageChipFor(usage(UsageWindow("spend_limit", 30.0, 0)), now))
        assertNull(usageChipFor(null, now))
    }

    @Test
    fun `重置时刻已过的窗口按已重置算 0%`() {
        val chip = usageChipFor(usage(UsageWindow("five_hour", 100.0, now - minute)), now)!!
        assertEquals("5h 0%", chip.label)
        val row = usagePageFor(usage(UsageWindow("five_hour", 100.0, now - minute)), now, zone).rows.single()
        assertEquals(0, row.percent)
        assertEquals("已重置", row.resetText)
        assertEquals(false, row.exhausted)
    }

    @Test
    fun `用量页 5 小时在前 7 天在后 不认得的窗口不显示 重置剩余时间分档`() {
        val page = usagePageFor(
            usage(
                UsageWindow("seven_day", 64.0, now + 2 * 24 * hour + 10 * hour + 5 * minute),
                UsageWindow("spend_limit", 10.0, 0),
                UsageWindow("five_hour", 47.0, now + hour + 8 * minute + 30_000),
            ),
            now,
            zone,
        )
        assertEquals(listOf("5 小时", "7 天"), page.rows.map { it.title })
        assertEquals(listOf(47, 64), page.rows.map { it.percent })
        assertEquals(listOf("1 小时 8 分后重置", "2 天 10 小时后重置"), page.rows.map { it.resetText })
        assertNull(page.warning)
        assertEquals("8 分钟后重置", usagePageFor(usage(UsageWindow("five_hour", 1.0, now + 8 * minute)), now, zone).rows[0].resetText)
        assertEquals("不到 1 分钟后重置", usagePageFor(usage(UsageWindow("five_hour", 1.0, now + 20_000)), now, zone).rows[0].resetText)
        assertEquals("重置时间未知", usagePageFor(usage(UsageWindow("five_hour", 1.0, 0)), now, zone).rows[0].resetText)
    }

    @Test
    fun `额度用完时警告写恢复时刻 当天只写钟点 隔天带日期`() {
        val today = usagePageFor(usage(UsageWindow("five_hour", 100.0, now + hour + 10 * minute)), now, zone)
        assertEquals(true, today.rows.single().exhausted)
        assertEquals("5 小时额度已用完，15:10 恢复", today.warning)
        val later = usagePageFor(
            usage(UsageWindow("five_hour", 20.0, now + hour), UsageWindow("seven_day", 100.0, now + 2 * 24 * hour + 11 * hour)),
            now,
            zone,
        )
        assertEquals("7 天额度已用完，12月6日 01:00 恢复", later.warning)
        assertEquals("5 小时额度已用完", usagePageFor(usage(UsageWindow("five_hour", 100.0, 0)), now, zone).warning)
    }

    @Test
    fun `更新时间按测得时刻离现在多久`() {
        val one = UsageWindow("five_hour", 1.0, now + hour)
        assertEquals("刚刚更新", usagePageFor(usage(one, measuredAt = now - 30_000), now, zone).updatedText)
        assertEquals("12 分钟前更新", usagePageFor(usage(one, measuredAt = now - 12 * minute), now, zone).updatedText)
        assertEquals("3 小时前更新", usagePageFor(usage(one, measuredAt = now - 3 * hour - minute), now, zone).updatedText)
        assertEquals("12月1日 09:30 更新", usagePageFor(usage(one, measuredAt = now - 2 * 24 * hour - 4 * hour - 30 * minute), now, zone).updatedText)
    }

    @Test
    fun `输入框下面那行 两个窗口都列 到 80% 才标红 重置过的按 0% 算`() {
        val both = usage(
            UsageWindow("seven_day", 79.4, now + 50 * hour),
            UsageWindow("spend_limit", 99.0, 0),
            UsageWindow("five_hour", 79.6, now + hour),
        )
        // 标红跟着显示的整数走：79.6 显示成 80%，就是红的
        assertEquals(listOf(UsageBrief("5h 80%", hot = true), UsageBrief("7d 79%", hot = false)), usageBriefsFor(both, now))
        assertEquals(listOf(UsageBrief("5h 0%", hot = false)), usageBriefsFor(usage(UsageWindow("five_hour", 95.0, now - minute)), now))
        assertEquals(emptyList<UsageBrief>(), usageBriefsFor(null, now))
    }
}
