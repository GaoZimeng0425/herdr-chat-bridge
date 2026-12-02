package dev.local.herdrchat

import android.content.Context
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.datastore.preferences.core.edit
import androidx.test.core.app.ApplicationProvider
import dev.local.herdrchat.ui.textDensityFontScale
import dev.local.herdrchat.ui.theme.FontScale
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import kotlin.math.abs

/**
 * 端到端接线：落盘的档位 → AppViewModel 读回 → MainActivity 喂给顶层 HerdrTheme → 全局文字按该档排版，
 * 以及 MainShell 把同一档位传进设置页。拆层的单测删掉任何一处接线都仍会绿，这条不会。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w411dp-h891dp-xhdpi")
class FontScaleWiringTest {

    private val compose = createAndroidComposeRule<MainActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(object : ExternalResource() {
            // 偏好要在宿主 Activity 起来之前落盘：app 一启动就该读到「特大」；结束清掉别漏给别人
            override fun before() {
                // 已配对才进主界面：地址指向本机一个不通的端口，连接被拒但不影响这条测试
                runBlocking {
                    prefs().edit {
                        it[bridgeUrlKey] = "127.0.0.1:1"
                        it[bridgeTokenKey] = "test-token"
                        it[fontScaleKey] = FontScale.ExtraLarge.name
                    }
                }
            }

            override fun after() {
                runBlocking { prefs().edit { it.clear() } }
            }
        })
        .around(compose)

    @Test
    fun `落盘的档位经 AppViewModel 与顶层 HerdrTheme 全局生效 设置页里同一档位被选中`() {
        // 底部胶囊的「设置」tab 是 app 里第一个被排版的文字之一：读它排版时的 fontScale
        awaitUntil("全局文字按特大档排版") {
            compose.waitForIdle()
            val fontScale = compose.textDensityFontScale("设置")
            fontScale != null && abs(fontScale - FontScale.ExtraLarge.scale) < 1e-4f
        }

        compose.onNode(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab) and hasText("设置")).performClick()
        compose.waitForIdle()
        compose.onNodeWithText("特大").assertIsSelected()
    }

    private fun prefs() = ApplicationProvider.getApplicationContext<Context>().bridgePrefs
}
