package dev.local.herdrchat.ui

import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.displayBlocks
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.junit.runners.model.Statement
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows
import org.robolectric.annotation.Config

/** 会话页进入与滚动行为（2026-11-28 pad 真机反馈）：只读语义树，不比像素。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w800dp-h1280dp-xhdpi")
class ChatScreenBehaviorTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        // 宿主注册必须先于 compose rule 起 Activity（@Before 晚于 @Rule，不行）
        .outerRule(
            TestRule { base, _ ->
                object : Statement() {
                    override fun evaluate() {
                        registerHostActivity()
                        base.evaluate()
                    }
                }
            },
        )
        .around(compose)

    private fun registerHostActivity() {
        // createComposeRule() 启动 ComponentActivity 需要清单里有它，而单测读的是 debug
        // 合并清单（不含测试依赖）——照 Roborazzi 预览测试的手法（RegisterActivityToRobolectric）
        // 补注册；它用的 MAIN+LAUNCHER intent 还要配一个 intent-filter
        val app = RuntimeEnvironment.getApplication()
        val host = ComponentName(app, ComponentActivity::class.java)
        val pm = Shadows.shadowOf(app.packageManager)
        pm.addActivityIfNotPresent(host)
        pm.addIntentFilterForActivity(
            host,
            IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) },
        )
    }

    /** [tallLast]：末块高过视口——矮末块时下标差一位也会被列表的贴底回补掩盖，钉不住下标。
     *  用 AI 消息充当：用户消息超过 12 行会折叠，当不了高末块。 */
    private fun snapshot(count: Int, moreHistory: Boolean = false, tallLast: Boolean = false): Snapshot {
        // 每行独立成段（空行分隔）：单换行在 markdown 里是软换行，会折成一段、不够高
        val tallTail = if (tallLast) "\n\n" + (1..120).joinToString("\n\n") { "填充行 $it" } else ""
        return Snapshot(
            agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
            openTerminal = "t1",
            moreHistory = moreHistory,
            messages = (1..count).map { i ->
                val tall = tallLast && i == count
                UiMessage(
                    id = "m$i",
                    role = if (tall) "assistant" else "user",
                    ts = "",
                    parts = listOf(Part.Text("第 $i 条消息" + if (tall) tallTail else "")),
                )
            },
        )
    }

    private fun show(snapshot: Snapshot) {
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshot,
                    draft = "",
                    onDraftChange = {},
                    onBack = {},
                    onSend = {},
                    onRetry = {},
                    onReopen = {},
                    onInterrupt = {},
                    onAnswer = { _, _ -> },
                    onAnswerQuestion = { _, _ -> },
                    onAnswerScreen = { _, _ -> },
                    onLoadEarlier = {},
                )
            }
        }
    }

    @Test
    fun `进入会话首帧就落在最新一条`() {
        compose.mainClock.autoAdvance = false
        show(snapshot(count = 30))
        compose.mainClock.advanceTimeByFrame()

        compose.onNodeWithText("第 30 条消息").assertIsDisplayed()
    }

    @Test
    fun `有加载更早入口时首帧也落在最新一块`() {
        // 「加载更早」占列表首项：末块下标要跟着后移一位。下标对 = 视口顶就是末块（它高过
        // 视口，上一块被顶出去）；下标差一位 = 上一块露在视口顶
        compose.mainClock.autoAdvance = false
        show(snapshot(count = 30, moreHistory = true, tallLast = true))
        compose.mainClock.advanceTimeByFrame()

        compose.onNode(hasText("第 30 条消息", substring = true)).assertIsDisplayed()
        compose.onNodeWithText("第 29 条消息").assertIsNotDisplayed()
    }

    @Test
    fun `滚到底时最新一块完整露出在底部渐隐之上`() {
        val snapshot = snapshot(count = 30)
        show(snapshot)
        compose.waitForIdle()

        // 按整块底缘算（含气泡内边距与耗时小签），不是按里面的文字——文字高出块底一截，
        // 拿文字量会放过「块底压进渐隐」
        val lastBlockKey = displayBlocks(snapshot.messages).last().key
        val listBottom = compose.onNode(hasScrollAction() and hasAnyDescendant(hasText("第 30 条消息")))
            .fetchSemanticsNode().boundsInRoot.bottom
        val blockBottom = compose.onNodeWithTag(blockTestTag(lastBlockKey)).fetchSemanticsNode().boundsInRoot.bottom
        val fade = with(compose.density) { S.fadeListBottom.toPx() } // 落在这段高度里的内容会被淡出
        assertTrue("末块底距列表底 ${listBottom - blockBottom}px，不足渐隐高度 $fade px", listBottom - blockBottom >= fade)
    }

    @Test
    fun `消息都渲染不出块时页面照常`() {
        // 块全渲染不出来时（如 assistant 消息 parts 为空）：末块下标会是 -1，列表不该因此崩
        show(
            Snapshot(
                openTerminal = "t1",
                messages = listOf(UiMessage(id = "m1", role = "assistant", ts = "", parts = emptyList())),
            ),
        )
        compose.waitForIdle()

        compose.onNodeWithText("发一句话 · 输入 / 选命令").assertIsDisplayed()
    }

    @Test
    fun `没有收藏命令时输入栏上方不摆引导胶囊，入口提示进占位符`() {
        show(snapshot(count = 4))
        compose.waitForIdle()

        compose.onNodeWithText("输入 / 选命令 · 长按收藏成快捷").assertDoesNotExist()
        compose.onNodeWithText("发一句话 · 输入 / 选命令").assertIsDisplayed()
    }
}
