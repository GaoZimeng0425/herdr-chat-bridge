package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import dev.local.herdrchat.chat.Banner
import dev.local.herdrchat.chat.BannerKind
import dev.local.herdrchat.chat.TopSlot
import dev.local.herdrchat.chat.dismiss
import dev.local.herdrchat.chat.show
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
 * 横幅与胶囊角标（parity-1-discover 05）的界面行为：横幅显示内容、点击打开并消失、5 秒自动消失、
 * 新来的替换旧的；胶囊 Inbox 格角标为 0 不出、有数时显示，选中态与 Tab 语义不变。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w400dp-h800dp-xhdpi")
class TopBannerBehaviorTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val b1 = Banner(terminal = "t1", title = "修登录页", space = "WORK", kind = BannerKind.NeedsYou)
    private val b2 = Banner(terminal = "t2", title = "跑回归", space = "LAB", kind = BannerKind.Done)

    private var slot by mutableStateOf(TopSlot())
    private val opened = mutableListOf<String>()

    private fun host() {
        compose.setContent {
            HerdrTheme {
                TopSlotHost(
                    slot = slot,
                    onOpenBanner = { opened += it.terminal },
                    onDismissBanner = { id -> slot = slot.dismiss(id) },
                )
            }
        }
    }

    @Test
    fun `横幅显示标题与事件文案`() {
        slot = TopSlot().show(b1, id = 1)
        host()
        compose.onNodeWithText("修登录页").assertIsDisplayed()
        compose.onNodeWithText("需要你").assertIsDisplayed()
    }

    @Test
    fun `点击横幅打开该会话并消失`() {
        slot = TopSlot().show(b1, id = 1)
        host()
        compose.onNodeWithText("修登录页").performClick()
        compose.waitForIdle()
        assertEquals(listOf("t1"), opened)
        compose.onNodeWithText("修登录页").assertDoesNotExist()
    }

    @Test
    fun `5 秒后自动消失`() {
        compose.mainClock.autoAdvance = false
        slot = TopSlot().show(b1, id = 1)
        host()
        compose.mainClock.advanceTimeBy(4_900)
        compose.onNodeWithText("修登录页").assertExists()
        compose.mainClock.advanceTimeBy(200)
        compose.onNodeWithText("修登录页").assertDoesNotExist()
        assertEquals(emptyList<String>(), opened) // 自己消失不算打开
    }

    @Test
    fun `新来的替换旧的 并重新计时`() {
        compose.mainClock.autoAdvance = false
        slot = TopSlot().show(b1, id = 1)
        host()
        compose.mainClock.advanceTimeBy(3_000)
        compose.runOnIdle {
            slot = slot.show(b2, id = 2)
            Snapshot.sendApplyNotifications() // 时钟手动推进时，测试线程外的状态写入要显式通知
        }
        compose.mainClock.advanceTimeBy(100)
        compose.onNodeWithText("修登录页").assertDoesNotExist()
        compose.onNodeWithText("完成了").assertExists()
        compose.mainClock.advanceTimeBy(3_000) // 旧的那 5 秒到了：新横幅不受影响
        compose.onNodeWithText("跑回归").assertExists()
        compose.mainClock.advanceTimeBy(2_100)
        compose.onNodeWithText("跑回归").assertDoesNotExist()
    }

    // —— 胶囊角标 ——

    private fun tabBar(badge: Int, selected: Int = 0) {
        compose.setContent {
            HerdrTheme {
                FloatingTabBar(
                    tabs = listOf(
                        TabSpec("Inbox", HerdrIcons.Inbox, badge = badge, badgeDescription = "$badge 个需要你"),
                        TabSpec("Spaces", HerdrIcons.Spaces),
                    ),
                    selected = selected,
                    onSelect = {},
                )
            }
        }
    }

    private val isTab = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)

    @Test
    fun `角标为 0 不显示`() {
        tabBar(badge = 0)
        compose.onNodeWithText("0").assertDoesNotExist()
        compose.onNodeWithContentDescription("0 个需要你").assertDoesNotExist()
    }

    @Test
    fun `角标显示需要你的数量 选中态与 Tab 语义不变`() {
        tabBar(badge = 3, selected = 1)
        compose.onNodeWithContentDescription("3 个需要你", useUnmergedTree = true).assertIsDisplayed()
        compose.onNode(isTab and androidx.compose.ui.test.hasText("Inbox")).assertIsOff()
        compose.onNode(isTab and androidx.compose.ui.test.hasText("Spaces")).assertIsOn()
    }

    @Test
    fun `角标超过 99 显示 99+`() {
        tabBar(badge = 120)
        compose.onNodeWithText("99+", useUnmergedTree = true).assertIsDisplayed()
    }
}
