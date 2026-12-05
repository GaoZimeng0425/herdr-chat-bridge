package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performClick
import dev.local.herdrchat.net.Space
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
 * 界面按空间身份认空间（new-space-and-session 02）：重名的两个空间各是一行、不撞列表 key，点哪行交出去哪个的身份。
 * 只读语义树，不比像素。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class SpaceIdentityBehaviorTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    /** 两个同名的空间，显示顺序按会话数稳定排序：sp1 在前。 */
    private val snapshot = Snapshot(
        spaces = listOf(
            Space(name = "app", id = "sp1", terminals = 1, agents = 1),
            Space(name = "app", id = "sp2", terminals = 1, agents = 1),
        ),
    )

    private fun names() = compose.onAllNodesWithText("app")

    @Test
    fun `Spaces 页：重名的两个空间是两行 点哪行交出去哪个的身份`() {
        val opened = mutableListOf<String>()
        compose.setContent {
            HerdrTheme { SpacesScreen(snapshot, onOpenSpace = { opened += it }) }
        }
        compose.waitForIdle()
        names().assertCountEquals(2)
        names()[0].performClick()
        names()[1].performClick()
        assertEquals(listOf("sp1", "sp2"), opened)
    }

    @Test
    fun `搜索页的空间组：重名的两个空间是两行 点哪行交出去哪个的身份`() {
        val opened = mutableListOf<String>()
        compose.setContent {
            HerdrTheme { SearchScreen(snapshot, onBack = {}, onOpen = {}, onOpenSpace = { opened += it }, autoFocus = false) }
        }
        compose.waitForIdle()
        names().assertCountEquals(2)
        names()[0].performClick()
        names()[1].performClick()
        assertEquals(listOf("sp1", "sp2"), opened)
    }
}
