package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.net.UsageWindow
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 账户用量（session-info 03）行为测试：Inbox 标题行小条（有读数才出、点开进用量页）、
 * 用量页两行与重置时间、用完警告、提醒开关。只读语义树，不比像素。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class AccountUsageBehaviorTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val now = System.currentTimeMillis()
    private val hour = 3_600_000L

    private fun usage(fiveHour: Double) = AccountUsage(
        windows = listOf(
            UsageWindow("five_hour", fiveHour, now + hour + 8 * 60_000 + 30_000),
            UsageWindow("seven_day", 64.0, now + 58 * hour + 5 * 60_000),
        ),
        measuredAtMs = now,
    )

    @Test
    fun `有读数时 Inbox 标题行出小条 点开进用量页`() {
        var opened = 0
        compose.setContent {
            HerdrTheme { InboxScreen(Snapshot(accountUsage = usage(47.0)), onOpen = {}, onOpenUsage = { opened++ }) }
        }
        compose.onNodeWithText("5h 47%").performClick()
        assertEquals(1, opened)
    }

    @Test
    fun `小条过了重置时刻自己翻成 0`() {
        var t = now
        compose.mainClock.autoAdvance = false
        val exhausted = AccountUsage(listOf(UsageWindow("five_hour", 100.0, now + 60_000)), measuredAtMs = now)
        compose.setContent {
            HerdrTheme { InboxScreen(Snapshot(accountUsage = exhausted), onOpen = {}, usageRefreshMs = 30_000, clock = { t }) }
        }
        compose.onNodeWithText("5h 100%").assertExists()
        t = now + 2 * 60_000
        compose.mainClock.advanceTimeBy(31_000)
        compose.onNodeWithText("5h 0%").assertExists()
    }

    @Test
    fun `没有读数时不出小条`() {
        compose.setContent { HerdrTheme { InboxScreen(Snapshot(), onOpen = {}) } }
        compose.onAllNodesWithText("5h", substring = true).assertCountEquals(0)
    }

    @Test
    fun `用量页两行带重置时间 未用完不出警告`() {
        compose.setContent {
            HerdrTheme { UsageScreen(usage = usage(47.0), reminder = false, onReminderChange = {}, onBack = {}, refreshEveryMs = 0) }
        }
        compose.onNodeWithText("5 小时").assertExists()
        compose.onNodeWithText("47% · 1 小时 8 分后重置").assertExists()
        compose.onNodeWithText("7 天").assertExists()
        compose.onNodeWithText("64% · 2 天 10 小时后重置").assertExists()
        compose.onAllNodesWithText("额度已用完", substring = true).assertCountEquals(0)
    }

    @Test
    fun `额度用完时页面顶部出警告`() {
        compose.setContent {
            HerdrTheme { UsageScreen(usage = usage(100.0), reminder = false, onReminderChange = {}, onBack = {}, refreshEveryMs = 0) }
        }
        compose.onNodeWithText("5 小时额度已用完", substring = true).assertExists()
    }

    @Test
    fun `提醒开关只回报新值`() {
        val changes = mutableListOf<Boolean>()
        compose.setContent {
            HerdrTheme {
                UsageScreen(usage = usage(47.0), reminder = false, onReminderChange = { changes += it }, onBack = {}, refreshEveryMs = 0)
            }
        }
        compose.onNodeWithText("额度恢复时提醒我").performClick()
        assertEquals(listOf(true), changes)
    }

    @Test
    fun `没有读数时用量页说明取不到`() {
        compose.setContent {
            HerdrTheme { UsageScreen(usage = null, reminder = false, onReminderChange = {}, onBack = {}, refreshEveryMs = 0) }
        }
        compose.onNodeWithText("还没有用量数据", substring = true).assertExists()
    }
}
