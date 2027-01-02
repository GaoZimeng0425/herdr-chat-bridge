package dev.local.herdrchat.ui

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 浮动「+」在 pad 左栏哪些页面出现（new-space-and-session 03）：列表页有；搜索占左栏时没有
 * （搜索列表没给它留位，放了会挡住末行）。只读语义树，不比像素——像素由 PadShellSearch 的截图基线钉。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w1280dp-h832dp-xhdpi")
class CreateEntryPlacementTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val snapshot = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "重构签名体系", where = "MEETING / 2", state = "idle")),
        spaces = listOf(Space(name = "MEETING", terminals = 2, agents = 1)),
    )

    private fun showPad(searchOpen: Boolean) {
        compose.setContent {
            HerdrTheme {
                PadShell(
                    snapshot = snapshot,
                    listFolders = null,
                    info = padWindowInfo(1280f, 832f),
                    selected = null,
                    onSelect = {},
                    leftTab = 0,
                    onSelectTab = {},
                    settingsOpen = false,
                    onToggleSettings = {},
                    drilledSpace = null,
                    onDrill = {},
                    detail = { _, _ -> },
                    searchOpen = searchOpen,
                    onSetSearch = {},
                    autoFocusSearch = false,
                )
            }
        }
        compose.waitForIdle()
    }

    private fun fab() = compose.onNodeWithContentDescription("新建会话")

    @Test
    fun `pad 左栏是列表页时 右下角有「加号」`() {
        showPad(searchOpen = false)
        fab().assertExists()
    }

    @Test
    fun `搜索占左栏时 没有「加号」`() {
        showPad(searchOpen = true)
        fab().assertDoesNotExist()
    }
}
