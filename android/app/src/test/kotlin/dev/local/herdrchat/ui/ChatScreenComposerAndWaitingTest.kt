package dev.local.herdrchat.ui

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.PaletteCommand
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.Question
import dev.local.herdrchat.net.QuestionOption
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
 * 会话页输入栏交互与统一等待状态行为测试（2026-12-02）：
 * 1. 发送（含失败重试）后输入框失焦（blur）；
 * 2. 点击消息区或顶栏后输入框失焦，同时不拦截返回按钮点击；
 * 3. 左侧 `+` 呼出/收起与 `/` 相同的命令面板（空草稿与已有草稿两种形态）；
 * 4. 统一等待状态：列表末尾「等待回复…」承接发送在途与处理空档、确认卡提交中禁用防连点、
 *    页面/面板加载统一呈现（会话加载、命令清单加载、Inbox 连接中空态）。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenComposerAndWaitingTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val sampleCommands = listOf(
        PaletteCommand("code-review", "两轴代码评审", scope = "project"),
        PaletteCommand("tdd", "红绿切片驱动", scope = "user"),
    )

    private fun baseSnapshot(
        state: String = "idle",
        messages: List<UiMessage> = listOf(
            UiMessage("u1", "user", "", listOf(Part.Text("你好"))),
            UiMessage("a1", "assistant", "", listOf(Part.Text("有什么可以帮你？"))),
        ),
        liveBlocks: List<LiveBlock> = emptyList(),
        commands: CommandCatalogUi = CommandCatalogUi.Ready(sampleCommands),
        prompt: Prompt? = null,
        promptAnswering: Boolean = false,
        loading: Boolean = false,
    ) = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "测试会话", state = state)),
        openTerminal = "t1",
        messages = messages,
        liveBlocks = liveBlocks,
        commands = commands,
        prompt = prompt,
        promptAnswering = promptAnswering,
        loading = loading,
    )

    private class Harness(
        val snapshot: MutableState<Snapshot>,
        val draft: MutableState<String>,
        val sent: MutableList<String> = mutableListOf(),
        var retries: Int = 0,
        var backs: Int = 0,
        var answers: Int = 0,
    )

    private fun show(initial: Snapshot, initialDraft: String = ""): Harness {
        val snapshotState = mutableStateOf(initial)
        val draftState = mutableStateOf(initialDraft)
        val harness = Harness(snapshotState, draftState)
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshotState.value,
                    draft = draftState.value,
                    onDraftChange = { draftState.value = it },
                    onBack = { harness.backs += 1 },
                    onSend = { text ->
                        harness.sent += text
                        draftState.value = ""
                    },
                    onRetry = { harness.retries += 1 },
                    onReopen = {},
                    onInterrupt = {},
                    onAnswer = { _, _ -> harness.answers += 1 },
                    onAnswerQuestion = { _, _ -> harness.answers += 1 },
                    onAnswerScreen = { _, _ -> harness.answers += 1 },
                    onLoadEarlier = {},
                )
            }
        }
        compose.waitForIdle()
        return harness
    }

    @Test
    fun `点发送后输入框失去焦点`() {
        val h = show(baseSnapshot(), initialDraft = "帮我看下")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithContentDescription("发送").performClick()
        compose.waitForIdle()

        assertEquals(listOf("帮我看下"), h.sent)
        input.assertIsNotFocused()
    }

    @Test
    fun `发送失败时点发送重试也会失去焦点`() {
        val failedMsg = UiMessage("local:1", "user", "", listOf(Part.Text("失败一句")), sendState = SendState.Failed)
        val h = show(baseSnapshot(messages = listOf(failedMsg)), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithContentDescription("发送").performClick()
        compose.waitForIdle()

        assertEquals(1, h.retries)
        input.assertIsNotFocused()
    }

    @Test
    fun `点击消息区或顶栏后输入框失去焦点 且不拦截返回点击`() {
        val h = show(baseSnapshot(), initialDraft = "草稿")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        // 点击消息区失焦
        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithText("有什么可以帮你？").performClick()
        compose.waitForIdle()
        input.assertIsNotFocused()

        // 再次聚焦后点击顶栏标题也失焦
        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithText("测试会话").performClick()
        compose.waitForIdle()
        input.assertIsNotFocused()

        // 点返回按钮同时触发 onBack（手势不被吞）
        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithContentDescription("返回").performClick()
        compose.waitForIdle()
        assertEquals(1, h.backs)
        input.assertIsNotFocused()
    }

    @Test
    fun `消息区点击失焦不干扰列表滑动与长消息展开`() {
        val longText = (1..18).joinToString("\n") { "长消息第 $it 行用于测试折叠与展开" }
        val messages = (1..20).map { i ->
            UiMessage("m$i", "assistant", "", listOf(Part.Text("第 $i 条消息")))
        } + UiMessage("long", "user", "", listOf(Part.Text(longText)))
        show(baseSnapshot(messages = messages), initialDraft = "草稿")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        // 展开长消息按钮正常响应，且顺带失焦
        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithText("展开全文").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("展开全文").assertDoesNotExist()
        compose.onNodeWithText("收起").assertExists()
        input.assertIsNotFocused()

        // 聚焦后在消息列表上下滑动：列表正常滚动
        input.performClick()
        compose.waitForIdle()
        compose.onNode(hasScrollAction()).performTouchInput { swipeDown() }
        compose.waitForIdle()
        compose.onNodeWithText("第 1 条消息").assertIsDisplayed()
    }

    @Test
    fun `聚焦态空草稿点左侧加号填入斜杠后继续打字落在斜杠后实时过滤`() {
        val h = show(baseSnapshot(), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()
        assertEquals("/", h.draft.value)
        compose.onNodeWithText("code-review").assertIsDisplayed()
        compose.onNodeWithText("tdd").assertIsDisplayed()

        // 继续输入过滤词：必须落在 `/` 后成为 `/td`，不是 `td/`
        input.performTextInput("td")
        compose.waitForIdle()
        assertEquals("/td", h.draft.value)
        compose.onNodeWithText("tdd").assertIsDisplayed()
        compose.onNodeWithText("code-review").assertDoesNotExist()
    }

    @Test
    fun `点左侧加号在空草稿时填入斜杠呼出命令面板 再点收起并清回空`() {
        val h = show(baseSnapshot(), initialDraft = "")

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()

        assertEquals("/", h.draft.value)
        compose.onNodeWithText("code-review").assertIsDisplayed()
        compose.onNodeWithText("tdd").assertIsDisplayed()

        // 再次点击 `+` 收起面板并清掉单独的 `/`
        compose.onNodeWithContentDescription("关闭命令面板").performClick()
        compose.waitForIdle()

        assertEquals("", h.draft.value)
        compose.onNodeWithText("code-review").assertDoesNotExist()
    }

    @Test
    fun `已有草稿时点左侧加号也呼出面板 点选技能后保留原草稿为参数并收起`() {
        val h = show(baseSnapshot(), initialDraft = "帮我看下这个报错")

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()

        // 面板打开且草稿原样保留
        assertEquals("帮我看下这个报错", h.draft.value)
        compose.onNodeWithText("code-review").assertIsDisplayed()

        // 点选技能后拼在前面并收起面板
        compose.onNodeWithText("code-review").performClick()
        compose.waitForIdle()

        assertEquals("/code-review 帮我看下这个报错", h.draft.value)
        compose.onNodeWithText("tdd").assertDoesNotExist()
    }

    @Test
    fun `强制展开命令面板后手动编辑闭合命令会自动收起不粘连`() {
        val h = show(baseSnapshot(), initialDraft = "帮我看下")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("code-review").assertIsDisplayed()

        // 手动改写成已闭合的命令（带空格）：强制展开自动复位，面板收起
        input.performTextReplacement("/tdd 参数")
        compose.waitForIdle()
        assertEquals("/tdd 参数", h.draft.value)
        compose.onNodeWithText("code-review").assertDoesNotExist()
    }

    @Test
    fun `发送在途气泡不再显静态发送中 由列表末尾等待回复行统一承接 思考出现后自动让位`() {
        val sending = UiMessage("local:1", "user", "", listOf(Part.Text("新请求")), sendState = SendState.Sending)
        val h = show(baseSnapshot(state = "idle", messages = listOf(sending)))

        compose.onNodeWithText("发送中…").assertDoesNotExist()
        compose.onNodeWithText("等待回复…").assertIsDisplayed()

        // 进入思考块后，等待回复行自动让位给思考中
        h.snapshot.value = h.snapshot.value.copy(
            agents = listOf(Agent(terminal = "t1", title = "测试会话", state = "working")),
            liveBlocks = listOf(LiveBlock("b1", BlockKind.THINKING, "")),
        )
        compose.waitForIdle()

        compose.onNodeWithText("思考中").assertIsDisplayed()
        compose.onNodeWithText("等待回复…").assertDoesNotExist()
    }

    @Test
    fun `确认卡提交中禁用交互并显示提交中 防连点`() {
        val prompt = Prompt(
            terminal = "t1",
            requestId = "r1",
            content = PromptContent.Permission("Bash", "rm -rf build"),
        )
        val h = show(baseSnapshot(prompt = prompt, promptAnswering = true))

        compose.onNodeWithText("提交中…").assertIsDisplayed()
        compose.onNodeWithText("提交中…").assertIsNotEnabled()
        compose.onNodeWithText("提交中…").performClick()
        compose.onNodeWithText("批准").assertDoesNotExist()
        compose.onNodeWithText("拒绝").assertDoesNotExist()
        assertEquals(0, h.answers)

        // 选择题卡同样在提交中禁用选项与提交键
        h.snapshot.value = h.snapshot.value.copy(
            prompt = Prompt(
                terminal = "t1",
                requestId = "r2",
                content = PromptContent.Questions(
                    listOf(Question("先做哪一步？", "范围", listOf(QuestionOption("A", "")), multiSelect = false)),
                ),
            ),
            promptAnswering = true,
        )
        compose.waitForIdle()

        compose.onNodeWithText("提交中…").assertIsDisplayed()
        compose.onNodeWithText("提交中…").assertIsNotEnabled()
        compose.onNodeWithText("提交中…").performClick()
        compose.onNodeWithText("提交").assertDoesNotExist()
        compose.onNodeWithText("A").performClick()
        compose.waitForIdle()
        assertEquals(0, h.answers)

        // 读屏兜底卡同样在提交中显示提交中并禁用全部选项
        h.snapshot.value = h.snapshot.value.copy(
            prompt = Prompt(
                terminal = "t1",
                requestId = "r3",
                content = PromptContent.Screen(
                    text = "Quick safety check",
                    options = listOf("No, exit", "Yes, trust"),
                ),
            ),
            promptAnswering = true,
        )
        compose.waitForIdle()

        compose.onNodeWithText("提交中…").assertIsDisplayed()
        compose.onNodeWithText("No, exit").assertIsNotEnabled()
        compose.onNodeWithText("Yes, trust").assertIsNotEnabled()
        compose.onNodeWithText("Yes, trust").performClick()
        compose.waitForIdle()
        assertEquals(0, h.answers)
    }

    @Test
    fun `页面与面板加载态统一文案展示`() {
        // 1. 会话快照加载态
        val h = show(baseSnapshot(loading = true))
        compose.onNodeWithText("会话加载中…").assertIsDisplayed()

        // 2. 命令面板加载态
        h.snapshot.value = baseSnapshot(commands = CommandCatalogUi.Loading)
        h.draft.value = "/"
        compose.waitForIdle()
        compose.onNodeWithText("命令清单加载中…").assertIsDisplayed()
    }

    @Test
    fun `Inbox 连接中空态显示连接中而非未连接`() {
        compose.setContent {
            HerdrTheme {
                InboxScreen(
                    snapshot = Snapshot(connState = BridgeState.Connecting),
                    onOpen = {},
                )
            }
        }
        compose.waitForIdle()

        compose.onNodeWithText("连接中…").assertIsDisplayed()
        compose.onNodeWithText("未连接").assertDoesNotExist()
    }
}
