package dev.local.herdrchat.ui

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextInputSelection
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.requestFocus
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.PaletteCommand
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.spaceKey
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.BridgeStatus
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.Question
import dev.local.herdrchat.net.QuestionOption
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.ui.chat.STREAMING_CURSOR_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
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
 * 3. 左侧 `+` 呼出/收起与 `/` 相同的命令面板（空草稿与已有草稿两种形态），面板开着时与输入栏
 *    合成同一个胶囊（等宽、只向上长、中间一条发丝线）；
 * 4. 统一等待状态：列表末尾「等待回复…」承接发送在途与处理空档、确认卡提交中禁用防连点、
 *    页面/面板加载统一呈现（会话加载、命令清单加载、Inbox 连接中空态）；
 * 5. 「优先光标」：打字光标（mods-live-channel 07）在画时不叠「等待回复…」；没装 Mods 的会话光标不亮，
 *    等待行兜底。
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
        PaletteCommand("code-review", "两轴代码评审", scope = "builtin"),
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
        projectedCursor: ProjectedCursor = ProjectedCursor(),
    ) = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "测试会话", state = state)),
        openTerminal = "t1",
        messages = messages,
        liveBlocks = liveBlocks,
        projectedCursor = projectedCursor,
        commands = commands,
        prompt = prompt,
        promptAnswering = promptAnswering,
        loading = loading,
    )

    /**
     * 模拟真实链路的时序：生产里 `draft` 经 VM 的 StateFlow → `collectAsStateWithLifecycle` 异步回流，
     * 键入时输入框先更新、`draft` 要到之后的帧才追上。这里把回流**挂在测试手上**：`onDraftChange`
     * 只把新文本记进 `pendingDraft`，不写快照状态；测试显式调 [Harness.flushDraft]（中间可先重组一帧）
     * 才让 `draft` 追上。这样「`draft` 还是旧值、但输入框已经变了」的那一帧才真的存在——
     * 同步写回的测试夹具复现不了输入框被回滚、光标跳尾的问题。
     */
    private class Harness(
        val snapshot: MutableState<Snapshot>,
        val draft: MutableState<String>,
        val sent: MutableList<String> = mutableListOf(),
        var retries: Int = 0,
        var commandRetries: Int = 0,
        var backs: Int = 0,
        var answers: Int = 0,
    ) {
        /** 输入框已上报、但 `draft` 还没追上的文本；null = 已同步。 */
        var pendingDraft: String? = null

        /** 让 `draft` 追上输入框（模拟 VM 回流到达）。 */
        fun flushDraft() {
            pendingDraft?.let { draft.value = it }
            pendingDraft = null
        }
    }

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
                    onLoadEarlier = {},
                    onLoadThrough = { _, _ -> false },
                    loadSessionInfo = null,
                    modelSwitching = null,
                    loadImage = null,
                    loadToolDetail = null,
                    onRetryCommands = { harness.commandRetries += 1 },
                )
            }
        }
        compose.waitForIdle()
        return harness
    }

    /** 草稿异步回流的夹具：`onDraftChange` 不立刻写 `draft`，要等 [Harness.flushDraft]。 */
    private fun showAsyncDraft(initial: Snapshot, initialDraft: String = ""): Harness {
        val snapshotState = mutableStateOf(initial)
        val draftState = mutableStateOf(initialDraft)
        val harness = Harness(snapshotState, draftState)
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshotState.value,
                    draft = draftState.value,
                    onDraftChange = { harness.pendingDraft = it },
                    onBack = { harness.backs += 1 },
                    onSend = { text ->
                        harness.sent += text
                        harness.pendingDraft = null
                        draftState.value = ""
                    },
                    onRetry = { harness.retries += 1 },
                    onReopen = {},
                    onInterrupt = {},
                    onAnswer = { _, _ -> harness.answers += 1 },
                    onAnswerQuestion = { _, _ -> harness.answers += 1 },
                    onLoadEarlier = {},
                    onLoadThrough = { _, _ -> false },
                    loadSessionInfo = null,
                    modelSwitching = null,
                    loadImage = null,
                    loadToolDetail = null,
                    onRetryCommands = { harness.commandRetries += 1 },
                )
            }
        }
        compose.waitForIdle()
        return harness
    }

    private fun inputText(): String =
        compose.onNodeWithTag(COMPOSER_INPUT_TAG).fetchSemanticsNode()
            .config[SemanticsProperties.EditableText].text

    private fun inputSelection(): TextRange =
        compose.onNodeWithTag(COMPOSER_INPUT_TAG).fetchSemanticsNode()
            .config[SemanticsProperties.TextSelectionRange]

    @Test
    fun `草稿回流晚于键入时中段键入光标不跳尾`() {
        val h = showAsyncDraft(baseSnapshot(), initialDraft = "abcd")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performClick()
        compose.waitForIdle()

        // 光标移到中段（ab|cd）后键入一个字符：此刻 draft 还是旧的 abcd
        input.performTextInputSelection(TextRange(2))
        input.performTextInput("X")
        compose.waitForIdle()
        assertEquals("abXcd", inputText())
        assertEquals("草稿还没回流", "abcd", h.draft.value)

        // 回流到达前的重组（真实链路里 draft 晚一到数帧）：输入框文本与光标都不能被动
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeByFrame()
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        assertEquals("abXcd", inputText())
        assertEquals("回流前光标停在原地，不跳尾", 3, inputSelection().end)

        // 再键入一个字符、然后 draft 才追上
        input.performTextInput("Y")
        compose.waitForIdle()
        h.flushDraft()
        compose.waitForIdle()
        assertEquals("abXYcd", inputText())
        assertEquals("回流后光标仍只跟着键入前进", 4, inputSelection().end)
        assertEquals("abXYcd", h.draft.value)
    }

    @Test
    fun `草稿回流晚于键入时 IME 组合输入不被打断`() {
        val h = showAsyncDraft(baseSnapshot(), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performClick()
        compose.waitForIdle()

        // 拼音组合态：组合文本已在输入框里、尚未提交为正式文本（draft 还是空的）
        input.performTextInput("ni")
        compose.waitForIdle()
        assertEquals("ni", inputText())
        assertEquals("", h.draft.value)

        // 组合尚未提交时发生重组：组合文本不能被旧 draft 清掉
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeByFrame()
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        assertEquals("组合态文本不能被回流清掉", "ni", inputText())
        assertEquals(2, inputSelection().end)

        // 选字上屏：组合文本换成「你」，draft 此时才一起追上
        input.performTextReplacement("你")
        compose.waitForIdle()
        h.flushDraft()
        compose.waitForIdle()
        assertEquals("你", inputText())
        assertEquals("你", h.draft.value)
    }

    @Test
    fun `草稿回流前同帧键入再退格回原值 上报的是最终文本而不是漏掉回调`() {
        val h = showAsyncDraft(baseSnapshot(), initialDraft = "ab")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performClick()
        compose.waitForIdle()

        // 回流到达前：键入一个字符、立刻退格——文本回到 ab，与还没回流的 draft 相同。
        // 这次变化仍要上报，否则 VM 的草稿会停在中间那版（abX）
        input.performTextInput("X")
        compose.waitForIdle()
        assertEquals("abX", h.pendingDraft)
        input.performTextReplacement("ab")
        compose.waitForIdle()
        assertEquals("ab", inputText())
        assertEquals("退格回原值也要上报最终文本", "ab", h.pendingDraft)

        h.flushDraft()
        compose.waitForIdle()
        assertEquals("ab", h.draft.value)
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

        // 再次聚焦后点击顶栏标题也失焦（不用点的：再点会唤起系统放大镜，测试环境里它会空指针）
        input.requestFocus()
        compose.waitForIdle()
        input.assertIsFocused()

        compose.onNodeWithText("测试会话").performClick()
        compose.waitForIdle()
        input.assertIsNotFocused()

        // 点返回按钮同时触发 onBack（手势不被吞）
        input.requestFocus()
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
        input.requestFocus()
        compose.waitForIdle()
        compose.onNode(hasScrollAction()).performTouchInput { swipeDown() }
        compose.waitForIdle()
        compose.onNodeWithText("第 1 条消息").assertIsDisplayed()
    }

    // —— `+` 开关命令面板（用户 2026-12-02 定：`+` 只切面板，不往草稿里写 `/`；
    //    2026-12-03 定：点 `+` 输入框进入聚焦态，输入框失焦面板即关，`+` 不用蓝色）——

    @Test
    fun `点加号输入框进入聚焦态并开面板 草稿一个字不动 列全量 再点收起`() {
        val h = show(baseSnapshot(), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()

        // 点 `+` 是输入栏里的操作：输入框聚焦，面板开着、列全量；输入框仍是空的（没有偷偷塞进去一个 `/`）
        input.assertIsFocused()
        compose.onNodeWithText("code-review").assertIsDisplayed()
        compose.onNodeWithText("tdd").assertIsDisplayed()
        assertEquals("", h.draft.value)
        compose.onNodeWithText("/").assertDoesNotExist()

        // 再点 `+`：面板收起，输入框还聚焦着
        compose.onNodeWithContentDescription("关闭命令面板").performClick()
        compose.waitForIdle()

        compose.onNodeWithText("code-review").assertDoesNotExist()
        assertEquals("", h.draft.value)
        input.assertIsFocused()
    }

    @Test
    fun `加号开的面板 点输入框外面就随失焦关掉 再点输入框也不自己回来`() {
        show(baseSnapshot(), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("code-review").assertIsDisplayed()

        // 点消息区（输入框外面）：输入框失焦，面板跟着关
        compose.onNodeWithText("有什么可以帮你？").performClick()
        compose.waitForIdle()
        input.assertIsNotFocused()
        compose.onNodeWithText("code-review").assertDoesNotExist()

        // 重新聚焦：`+` 开的那次不自己回来，`+` 回到「命令面板」
        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()
        compose.onNodeWithText("code-review").assertDoesNotExist()
        compose.onNodeWithContentDescription("命令面板").assertExists()
    }

    @Test
    fun `手打斜杠开的面板 失焦即关 重新聚焦又出现`() {
        show(baseSnapshot(), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performTextInput("/")
        compose.waitForIdle()
        compose.onNodeWithText("code-review").assertIsDisplayed()

        // 点顶栏：输入框失焦，面板跟着关（草稿里的 `/` 还在）
        compose.onNodeWithText("测试会话").performClick()
        compose.waitForIdle()
        input.assertIsNotFocused()
        compose.onNodeWithText("code-review").assertDoesNotExist()

        // 再点输入框：草稿还是 `/` 开头，面板回来
        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()
        compose.onNodeWithText("code-review").assertIsDisplayed()
    }

    @Test
    fun `有草稿时点加号 面板照样开 草稿原样保留且不拿它当过滤词`() {
        val h = show(baseSnapshot(), initialDraft = "帮我看下这个报错")

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()

        // 草稿是写给 Claude 的话，不是过滤词：不匹配的 skill 也都列出来
        assertEquals("帮我看下这个报错", h.draft.value)
        compose.onNodeWithText("code-review").assertIsDisplayed()
        compose.onNodeWithText("tdd").assertIsDisplayed()
    }

    @Test
    fun `加号开着的面板不跟草稿联动 打字或改成闭合命令都不收起`() {
        val h = show(baseSnapshot(), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("code-review").assertIsDisplayed()

        // 面板开着时在输入框里打字：是写给 Claude 的内容，面板不因此收起
        input.performTextInput("tdd 参数")
        compose.waitForIdle()
        assertEquals("tdd 参数", h.draft.value)
        compose.onNodeWithText("code-review").assertIsDisplayed()

        // 点 `+` 才收起，草稿不动
        compose.onNodeWithContentDescription("关闭命令面板").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("code-review").assertDoesNotExist()
        assertEquals("tdd 参数", h.draft.value)
    }

    @Test
    fun `加号开的面板里点选 命令拼在草稿最前面 原文跟在后面`() {
        val h = show(baseSnapshot(), initialDraft = "帮我看下这个报错")

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("code-review").performClick()
        compose.waitForIdle()

        assertEquals("/code-review 帮我看下这个报错", h.draft.value)
        compose.onNodeWithText("tdd").assertDoesNotExist()
    }

    // —— 面板与 Composer 是同一个胶囊（用户 2026-12-02 定：必须等宽，不能像两个毫无关系的组件）——

    @Test
    fun `面板打开时与 Composer 合成同一个胶囊 只向上长 面板与输入行同宽 中间一条发丝线`() {
        show(baseSnapshot(), initialDraft = "")
        val closed = compose.onNodeWithTag(COMPOSER_DOCK_TAG).fetchSemanticsNode().boundsInRoot

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()

        val dock = compose.onNodeWithTag(COMPOSER_DOCK_TAG).fetchSemanticsNode().boundsInRoot
        val panel = compose.onNodeWithTag(COMMAND_PALETTE_TAG).fetchSemanticsNode().boundsInRoot
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG).fetchSemanticsNode().boundsInRoot
        fun px(value: Int): Float = with(compose.density) { value.dp.toPx() }

        // 同一个胶囊：左右与底边不动，只向上长出面板（不再是贴屏幕边的独立 Sheet）
        assertEquals(closed.left, dock.left, 0.5f)
        assertEquals(closed.right, dock.right, 0.5f)
        assertEquals(closed.bottom, dock.bottom, 0.5f)
        assertTrue(dock.top < closed.top)
        // 等宽：面板内容左右收在坞的内距里（5dp，与输入行同款）
        assertEquals(dock.left + px(5), panel.left, 0.5f)
        assertEquals(dock.right - px(5), panel.right, 0.5f)
        assertEquals(dock.top + px(5), panel.top, 0.5f)
        // 面板在上、输入行在下：面板内容的 5dp 内距 + 1dp 发丝线 + 输入行的 5dp 内距
        assertEquals(panel.bottom + px(11), input.top, 0.5f)
    }

    @Test
    fun `命令面板行左端来源图标徽 右端来源胶囊小签`() {
        val commands = listOf(
            PaletteCommand("compact", "压缩上下文", scope = "builtin"),
            PaletteCommand("slack:standup", "站会", scope = "plugin"),
            PaletteCommand("archify", "架构图", scope = "user"),
            PaletteCommand("docs:search", "查文档", scope = "mcp"),
        )
        show(baseSnapshot(commands = CommandCatalogUi.Ready(commands)), initialDraft = "/")
        // 面板只在输入框聚焦时开：先点一下输入框
        compose.onNodeWithTag(COMPOSER_INPUT_TAG).performClick()
        compose.waitForIdle()

        val nameBounds = compose.onNodeWithText("compact", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val tagBounds = compose.onNodeWithText("内置", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertTrue("来源小签应在命令名右侧", tagBounds.left > nameBounds.right)
        val badgeBounds = compose.onNodeWithContentDescription("内置", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertTrue("来源图标徽应在命令名左侧", badgeBounds.right < nameBounds.left)
        assertEquals("图标徽是圆的", badgeBounds.width, badgeBounds.height, 0.5f)
        for (label in listOf("插件", "技能", "MCP")) {
            compose.onNodeWithText(label, useUnmergedTree = true).assertIsDisplayed()
            compose.onNodeWithContentDescription(label, useUnmergedTree = true).assertIsDisplayed()
        }
    }

    @Test
    fun `点加号开面板触发一次命令清单刷新 关闭不重复触发`() {
        val h = show(baseSnapshot(), initialDraft = "")
        assertEquals(0, h.commandRetries)

        compose.onNodeWithContentDescription("命令面板").performClick()
        compose.waitForIdle()
        assertEquals(1, h.commandRetries)

        compose.onNodeWithContentDescription("关闭命令面板").performClick()
        compose.waitForIdle()
        assertEquals(1, h.commandRetries)
    }

    @Test
    fun `手打斜杠照旧开面板并过滤 闭合命令后面板退场`() {
        val h = show(baseSnapshot(), initialDraft = "")
        val input = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

        input.performClick()
        compose.waitForIdle()
        input.assertIsFocused()

        // 用户自己打的 `/`：开面板、列全量
        input.performTextInput("/")
        compose.waitForIdle()
        compose.onNodeWithText("code-review").assertIsDisplayed()
        compose.onNodeWithText("tdd").assertIsDisplayed()

        // 继续打就是过滤词
        input.performTextInput("td")
        compose.waitForIdle()
        assertEquals("/td", h.draft.value)
        compose.onNodeWithText("tdd").assertIsDisplayed()
        compose.onNodeWithText("code-review").assertDoesNotExist()

        // 命令闭合（出现空格）→ 面板退场
        input.performTextInput(" ")
        compose.waitForIdle()
        compose.onNodeWithText("tdd").assertDoesNotExist()
    }

    @Test
    fun `发送在途气泡不再显静态发送中 由列表末尾等待回复行统一承接 思考出现后自动让位`() {
        val sending = UiMessage("local:1", "user", "", listOf(Part.Text("新请求")), sendState = SendState.Sending)
        val h = show(baseSnapshot(state = "idle", messages = listOf(sending)))

        compose.onNodeWithText("发送中…").assertDoesNotExist()
        compose.onNodeWithText("等待回复…").assertIsDisplayed()

        // 投影层报了思考块（整段重设：块出现的同时光标状态 replying = true），会话状态也翻成 working：
        // 等待回复行让位给「思考中」
        h.snapshot.value = h.snapshot.value.copy(
            agents = listOf(Agent(terminal = "t1", title = "测试会话", state = "working")),
            projectedCursor = ProjectedCursor(replying = true),
            liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.THINKING, "")),
        )
        compose.waitForIdle()

        compose.onNodeWithText("思考中").assertIsDisplayed()
        compose.onNodeWithText("等待回复…").assertDoesNotExist()
    }

    // —— 「优先光标」（用户 2026-12-02 定）：打字光标是「Claude 在回复」的主表达，光标在画时不叠「等待回复…」 ——

    private fun cursors() = compose.onAllNodesWithTag(STREAMING_CURSOR_TAG, useUnmergedTree = true)

    private val standalone = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.Standalone)

    @Test
    fun `Claude 还没出字 只画光标 不叠等待回复行`() {
        // 真实链路：你说的那句已是正式消息，投影层报在回复、光标单独一行，正文还没出
        val said = UiMessage("u1", "user", "", listOf(Part.Text("新请求")))
        val h = show(baseSnapshot(state = "working", messages = listOf(said), projectedCursor = standalone))

        cursors().assertCountEquals(1)
        compose.onNodeWithText("等待回复…").assertDoesNotExist()
    }

    @Test
    fun `一轮说完了 光标灭了 也不挂等待回复行`() {
        val said = UiMessage("u1", "user", "", listOf(Part.Text("新请求")))
        // 会话状态还是 working（后台任务没跑完），但投影层已报「说完了」
        val h = show(baseSnapshot(state = "working", messages = listOf(said)))

        cursors().assertCountEquals(0)
        compose.onNodeWithText("等待回复…").assertDoesNotExist()
    }

    @Test
    fun `在回复但光标没地方贴 空档由等待回复行兜底`() {
        val said = UiMessage("u1", "user", "", listOf(Part.Text("新请求")))
        val h = show(baseSnapshot(state = "idle", messages = listOf(said), projectedCursor = ProjectedCursor(replying = true)))

        cursors().assertCountEquals(0)
        compose.onNodeWithText("等待回复…").assertIsDisplayed()
    }

    @Test
    fun `空会话里投影层报了在回复 画光标 不被空会话占位吞掉`() {
        // 刚开的新会话、列表还是空的（你说的那句也还没落盘），投影层已经报在回复、光标单独一行：
        // 要画出来，「空会话 · 从手机发第一句」占位让位
        val h = show(baseSnapshot(state = "working", messages = emptyList(), projectedCursor = standalone))

        cursors().assertCountEquals(1)
        compose.onNodeWithText("空会话").assertDoesNotExist()
        compose.onNodeWithText("等待回复…").assertDoesNotExist()
    }

    @Test
    fun `空会话且不在回复 照常显示空会话占位`() {
        // 对照：同样是空列表，但没在回复（replying=false）——没有光标可画，照常显示空会话占位
        val h = show(baseSnapshot(state = "idle", messages = emptyList()))

        cursors().assertCountEquals(0)
        compose.onNodeWithText("空会话").assertIsDisplayed()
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
    }

    @Test
    fun `页面与面板加载态统一文案展示`() {
        // 1. 会话快照加载态
        val h = show(baseSnapshot(loading = true))
        compose.onNodeWithContentDescription("会话加载中…").assertIsDisplayed()

        // 2. 命令面板加载态（面板只在输入框聚焦时开）
        h.snapshot.value = baseSnapshot(commands = CommandCatalogUi.Loading)
        compose.onNodeWithTag(COMPOSER_INPUT_TAG).performClick()
        h.draft.value = "/"
        compose.waitForIdle()
        compose.onNodeWithContentDescription("命令清单加载中…").assertIsDisplayed()
    }

    @Test
    fun `连接中的空列表先出骨架屏 等太久就写清楚 不一直闪`() {
        var snapshot by mutableStateOf(Snapshot(connState = BridgeState.Connecting))
        compose.setContent { HerdrTheme { InboxScreen(snapshot = snapshot, onOpen = {}) } }
        compose.onNodeWithContentDescription("会话列表加载中…").assertIsDisplayed()
        compose.onNodeWithText("还没连上 Mac", substring = true).assertDoesNotExist()

        snapshot = snapshot.copy(listWaitedOut = true)
        compose.waitForIdle()
        compose.onNodeWithContentDescription("会话列表加载中…").assertDoesNotExist()
        compose.onNodeWithText("还没连上 Mac", substring = true).assertIsDisplayed()
    }

    @Test
    fun `命令清单拉取失败点重试 没有命令点刷新`() {
        val h = show(baseSnapshot(commands = CommandCatalogUi.Failed))
        compose.onNodeWithTag(COMPOSER_INPUT_TAG).performClick()
        h.draft.value = "/"
        compose.waitForIdle()
        val opened = h.commandRetries
        compose.onNodeWithText("命令清单拉取失败").assertIsDisplayed()
        compose.onNodeWithText("重试").performClick()
        assertEquals(opened + 1, h.commandRetries)

        h.snapshot.value = baseSnapshot(commands = CommandCatalogUi.Ready(emptyList()))
        compose.waitForIdle()
        compose.onNodeWithText("无可用命令").assertIsDisplayed()
        compose.onNodeWithText("刷新").performClick()
        assertEquals(opened + 2, h.commandRetries)
    }

    @Test
    fun `空间内页 没有会话和空间没了各有说法 断线时不说没了`() {
        val up = BridgeStatus(hcConnected = true, bridgeVersion = "1", hcVersion = "1")
        val lab = Space(name = "LAB", terminals = 1, agents = 0, hottest = null)
        var snapshot by mutableStateOf(Snapshot(connState = BridgeState.Ready, bridgeStatus = up, spaces = listOf(lab)))
        var space by mutableStateOf(spaceKey(lab))
        compose.setContent { HerdrTheme { SpaceInnerScreen(snapshot, space, onBack = {}, onOpen = {}) } }
        compose.onNodeWithText("这个空间里没有会话").assertIsDisplayed()

        space = "name:没了"
        compose.waitForIdle()
        compose.onNodeWithText("这个空间已经不在了").assertIsDisplayed()

        snapshot = snapshot.copy(connState = BridgeState.Connecting, listWaitedOut = true)
        compose.waitForIdle()
        compose.onNodeWithText("还没连上 Mac").assertIsDisplayed()
        compose.onNodeWithText("这个空间已经不在了").assertDoesNotExist()
    }

    @Test
    fun `空列表 没连上是报错 连上了真没有才是空白 两种不混`() {
        val up = BridgeStatus(hcConnected = true, bridgeVersion = "1", hcVersion = "1")
        var snapshot by mutableStateOf(Snapshot(connState = BridgeState.Ready, bridgeStatus = up.copy(hcConnected = false)))
        compose.setContent { HerdrTheme { SpacesScreen(snapshot = snapshot, onOpenSpace = {}) } }
        compose.onNodeWithText("hc 未连接").assertIsDisplayed()
        compose.onNodeWithText("暂无空间").assertDoesNotExist()

        snapshot = snapshot.copy(connState = BridgeState.Unauthorized)
        compose.waitForIdle()
        compose.onNodeWithText("Mac 不认这台手机的令牌").assertIsDisplayed()

        snapshot = snapshot.copy(connState = BridgeState.Ready, bridgeStatus = up)
        compose.waitForIdle()
        compose.onNodeWithText("暂无空间").assertIsDisplayed()
        compose.onNodeWithText("hc 未连接").assertDoesNotExist()
    }

    @Test
    fun `空间页 连上后状态到了才说暂无空间`() {
        var snapshot by mutableStateOf(Snapshot(connState = BridgeState.Ready))
        compose.setContent { HerdrTheme { SpacesScreen(snapshot = snapshot, onOpenSpace = {}) } }
        compose.onNodeWithContentDescription("空间列表加载中…").assertIsDisplayed()
        compose.onNodeWithText("暂无空间").assertDoesNotExist()

        snapshot = snapshot.copy(bridgeStatus = BridgeStatus(hcConnected = true, bridgeVersion = "1", hcVersion = "1"))
        compose.waitForIdle()
        compose.onNodeWithContentDescription("空间列表加载中…").assertDoesNotExist()
        compose.onNodeWithText("暂无空间").assertIsDisplayed()
    }
}
