package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.displayBlocks
import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.UsageWindow
import dev.local.herdrchat.ui.chat.CHAT_HEADER_TAG
import dev.local.herdrchat.ui.chat.COMPOSER_STATUS_TAG
import dev.local.herdrchat.ui.chat.SESSION_INFO_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** 会话页进入与滚动行为（2026-11-28 pad 真机反馈）：只读语义树，不比像素。 */
@RunWith(RobolectricTestRunner::class)
// 状态行托盘上下圆角不一样，命中测试要算真路径；默认的仿真图形算不了
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w800dp-h1280dp-xhdpi")
class ChatScreenBehaviorTest {

    private val compose = createComposeRule()

    @Test
    fun `刚新建的会话 骨架屏上浮着提示说正在启动`() {
        show(Snapshot(openTerminal = "t1", loading = true, startingTerminal = "t1"))
        compose.onNodeWithText("正在启动 Claude Code…").assertIsDisplayed()
        compose.onNodeWithContentDescription("会话加载中…").assertExists()
    }

    @Test
    fun `打开失败带得出原因`() {
        show(Snapshot(openTerminal = "t1", openFailed = true, openError = "停在确认框"))
        compose.onNodeWithText("停在确认框").assertIsDisplayed()
        compose.onNodeWithText("重试").assertIsDisplayed()
    }

    @get:Rule
    val rules: TestRule = RuleChain
        // 宿主注册必须先于 compose rule 起 Activity（@Before 晚于 @Rule，不行）
        .outerRule(hostActivityRule())
        .around(compose)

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
                    onLoadEarlier = {},
                    onLoadThrough = { _, _ -> false },
                    loadSessionInfo = null,
                    loadImage = null,
                    loadToolDetail = null,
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
    fun `还有更早历史时首帧也落在最新一块`() {
        // moreHistory=true 时顶部不再占虚拟头项：末块下标仍为 blocks 末项（高过视口，上一块被顶出去）
        compose.mainClock.autoAdvance = false
        show(snapshot(count = 30, moreHistory = true, tallLast = true))
        compose.mainClock.advanceTimeByFrame()

        compose.onNode(hasText("第 30 条消息", substring = true)).assertIsDisplayed()
        // 末块从消息露出来的上沿起：上一块只可能在顶栏底下透着，不占消息区
        val lastTop = compose.onNodeWithTag(blockTestTag("m30:0")).fetchSemanticsNode().positionInRoot.y
        val headerBottom = compose.onNodeWithTag(CHAT_HEADER_TAG).fetchSemanticsNode().boundsInRoot.bottom
        val slack = with(compose.density) { 40.dp.toPx() } // 顶栏的内距与渐隐
        assertTrue("末块顶 $lastTop px 离顶栏底 $headerBottom px 太远", lastTop <= headerBottom + slack)
    }

    @Test
    fun `滚到底时最新一块完整露在输入框之上`() {
        val snapshot = snapshot(count = 30)
        show(snapshot)
        compose.waitForIdle()

        // 按整块底缘算（含气泡内边距与耗时小签），不是按里面的文字——文字高出块底一截，
        // 拿文字量会放过「块底压进渐隐」
        val lastBlockKey = displayBlocks(snapshot.messages).last().key
        val blockBottom = compose.onNodeWithTag(blockTestTag(lastBlockKey)).fetchSemanticsNode().boundsInRoot.bottom
        val bottomBar = compose.messagesBottom() // 消息滚到它底下就被挡住了
        assertTrue("末块底 $blockBottom px 压进了底部区（顶边 $bottomBar px）", blockBottom <= bottomBar)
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

    // —— 会话头副标题（parity-1-discover 03；分支 session-info 01）：模型 2027-01-01 起在输入框下面的状态行里 ——

    @Test
    fun `会话头标题下只显示项目目录和分支 模型与额度在输入框下面 点那行打开会话信息`() {
        show(
            Snapshot(
                agents = listOf(
                    Agent(
                        terminal = "t1",
                        title = "重构签名",
                        cwd = "/Users/x/octok-client",
                        branch = "feature/x",
                        model = "opus-5-5",
                        app = "claude-code",
                    ),
                ),
                openTerminal = "t1",
                accountUsage = AccountUsage(listOf(UsageWindow("five_hour", 7.0, 0)), measuredAtMs = 1),
            ),
        )
        compose.onNodeWithText("重构签名").assertIsDisplayed()
        compose.onNodeWithText("octok-client · feature/x").assertIsDisplayed()
        compose.onNode(hasText("opus-5-5") and hasAnyAncestor(hasTestTag(CHAT_HEADER_TAG))).assertDoesNotExist()
        compose.onNodeWithText("5h 7%").assertIsDisplayed()
        compose.onNodeWithText("opus-5-5").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag(SESSION_INFO_TAG, useUnmergedTree = true).assertExists()
    }

    @Test
    fun `模型未知时副标题只有项目目录`() {
        show(Snapshot(agents = listOf(Agent(terminal = "t1", title = "重构签名", cwd = "/Users/x/octok-client")), openTerminal = "t1"))
        compose.onNodeWithText("octok-client").assertIsDisplayed()
    }

    /** 模型 / effort / 上下文 / 额度一项都没有：输入框下面那行整行不出；额度是 Claude 账户的，别的 agent 也不显示。 */
    @Test
    fun `别的 agent 没有模型与上下文读数时 输入框下面不出状态行 也不显示 Claude 的额度`() {
        show(
            Snapshot(
                agents = listOf(Agent(terminal = "t1", title = "重构签名", cwd = "/Users/x/octok-client", app = "omp")),
                openTerminal = "t1",
                accountUsage = AccountUsage(listOf(UsageWindow("five_hour", 7.0, 0)), measuredAtMs = 1),
            ),
        )
        compose.onNodeWithText("重构签名").assertIsDisplayed()
        compose.onNodeWithText("octok-client").assertIsDisplayed()
        compose.onNodeWithContentDescription("omp").assertIsDisplayed()
        compose.onNodeWithTag(COMPOSER_STATUS_TAG).assertDoesNotExist()
    }
}
