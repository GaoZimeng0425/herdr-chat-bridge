package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** 单选分段钮的行为：点未选中的段回调该选项；每段是单选钮，只有当前段带「已选」语义。 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w400dp-h640dp-xhdpi")
class SegmentedChoiceTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    @Test
    fun `点未选中的段回调该选项 每段是单选钮且只有当前段带已选语义`() {
        var selected by mutableStateOf("标准")
        val picked = mutableListOf<String>()

        compose.setContent {
            HerdrTheme {
                SegmentedChoice(
                    options = listOf("小", "标准", "大", "特大"),
                    selected = selected,
                    onSelect = {
                        picked += it
                        selected = it
                    },
                    label = { it },
                )
            }
        }
        compose.waitForIdle()

        val radio = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.RadioButton)
        listOf("小", "标准", "大", "特大").forEach { compose.onNodeWithText(it).assert(radio) }
        compose.onNodeWithText("标准").assertIsSelected()
        compose.onNodeWithText("大").assertIsNotSelected()

        compose.onNodeWithText("大").performClick()
        compose.waitForIdle()

        assertEquals(listOf("大"), picked)
        compose.onNodeWithText("大").assertIsSelected()
        compose.onNodeWithText("标准").assertIsNotSelected()
    }
}
