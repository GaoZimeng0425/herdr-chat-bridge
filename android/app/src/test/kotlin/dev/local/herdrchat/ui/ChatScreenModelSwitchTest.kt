package dev.local.herdrchat.ui

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import dev.local.herdrchat.chat.ModelSwitchController
import dev.local.herdrchat.chat.ModelSwitching
import dev.local.herdrchat.chat.SettingChange
import dev.local.herdrchat.chat.SwitchResult
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.ModelChoice
import dev.local.herdrchat.ui.chat.COMPOSER_INFO_TAG
import dev.local.herdrchat.ui.chat.COMPOSER_MODEL_TAG
import dev.local.herdrchat.ui.chat.EFFORT_SLIDER_TAG
import dev.local.herdrchat.ui.chat.EFFORT_SWITCHING_TAG
import dev.local.herdrchat.ui.chat.EffortSlider
import dev.local.herdrchat.ui.chat.MODEL_SWITCHING_TAG
import dev.local.herdrchat.ui.chat.MODEL_SWITCH_TAG
import dev.local.herdrchat.ui.chat.SESSION_INFO_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import io.grpc.Status
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.MainScope
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

private val LEVELS = listOf("low", "medium", "high", "xhigh", "max")

/** 切换模型与 effort（model-effort-picker 03 / 04）：状态行的两个点击区、点一下就切、在切时转圈、没换成退回原值写原因。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w400dp-h800dp-xhdpi")
class ChatScreenModelSwitchTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private val agent = Agent(
        terminal = "t1",
        title = "会话",
        state = "done",
        app = "claude-code",
        model = "opus-5-6",
        effort = "high",
        contextUsedTokens = 30_000,
        contextWindowTokens = 1_000_000,
    )

    private val snapshot = mutableStateOf(Snapshot(agents = listOf(agent), openTerminal = "t1"))

    private class FakeModels : ModelSwitching {
        val asked = mutableListOf<String>()
        var reply = CompletableDeferred<Unit>()

        override suspend fun options(terminal: String) = listOf(
            ModelChoice("opus", "opus-5-6", "Opus 5.6", LEVELS, "high", ""),
            ModelChoice("sonnet", "sonnet-5-6", "Sonnet 5.6", LEVELS, "", "medium"),
        )

        var confirmed = true
        var cancelled = false

        override suspend fun switch(terminal: String, change: SettingChange): SwitchResult {
            asked += when (change) {
                is SettingChange.Model -> change.alias
                is SettingChange.Effort -> change.level
            }
            try {
                reply.await()
            } catch (e: CancellationException) {
                cancelled = true
                throw e
            }
            return SwitchResult(confirmed, sentAtMs = 1_000)
        }
    }

    private val models = FakeModels()
    private val controller = ModelSwitchController(models, MainScope())
    private val onChat = mutableStateOf(true)

    private fun slider() = compose.onNodeWithTag(EFFORT_SLIDER_TAG, useUnmergedTree = true)

    private fun sliderAt() =
        slider().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo].current.toInt()

    private fun slideTo(level: String) {
        slider().performSemanticsAction(SemanticsActions.SetProgress) { it(LEVELS.indexOf(level).toFloat()) }
        compose.waitForIdle()
    }

    private fun agentNow(model: String = "opus-5-6", effort: String, reportedAt: Long = 0) {
        val now = agent.copy(model = model, effort = effort, effortReportedAt = reportedAt)
        snapshot.value = snapshot.value.copy(agents = listOf(now))
        compose.waitForIdle()
    }

    @Test
    fun releasingOnTheOriginalLevelSendsNothing() {
        show()
        openModels()
        assertEquals(2, sliderAt())
        slideTo("high")
        assertEquals(emptyList<String>(), models.asked)
        slideTo("xhigh")
        assertEquals(listOf("xhigh"), models.asked)
        compose.onNodeWithTag(EFFORT_SWITCHING_TAG, useUnmergedTree = true).assertExists()
    }

    @Test
    fun theSliderFollowsTheModelAndIsLockedWhileItSwitches() {
        show()
        openModels()
        pick("Sonnet 5.6")
        slider().assertIsNotEnabled()
        agentNow(model = "sonnet-5-6", effort = "medium")
        models.reply.complete(Unit)
        compose.waitForIdle()
        assertEquals(1, sliderAt())
    }

    @Test
    fun effortFailureFallsBackWithTheReason() {
        show()
        openModels()
        slideTo("low")
        models.reply.completeExceptionally(
            Status.FAILED_PRECONDITION.withDescription("effort_refused: Not applied: 档位被锁住").asException(),
        )
        compose.waitForIdle()
        compose.onNodeWithText("档位被锁住", substring = true, useUnmergedTree = true).assertExists()
        assertEquals(2, sliderAt())
    }

    @Test
    fun unconfirmedMaxSaysSoUntilTheAgentCatchesUp() {
        show()
        openModels()
        models.confirmed = false
        slideTo("max")
        models.reply.complete(Unit)
        compose.waitForIdle()
        compose.onNodeWithText("已发送，未确认", substring = true, useUnmergedTree = true).assertExists()
        compose.onNodeWithText("只对当前会话有效", substring = true, useUnmergedTree = true).assertExists()
        assertEquals(4, sliderAt())
        agentNow(effort = "max")
        compose.onNodeWithText("已发送，未确认", substring = true, useUnmergedTree = true).assertDoesNotExist()
        assertEquals(4, sliderAt())
    }

    /** 之后那次请求实际用的不是要换的那一档：不能一直挂着「未确认」。发出之前的上报不算。 */
    @Test
    fun anotherLevelInALaterRequestTurnsUnconfirmedIntoAFailure() {
        show()
        openModels()
        models.confirmed = false
        slideTo("max")
        models.reply.complete(Unit)
        compose.waitForIdle()
        agentNow(effort = "high", reportedAt = 900)
        compose.onNodeWithText("已发送，未确认", substring = true, useUnmergedTree = true).assertExists()
        agentNow(effort = "high", reportedAt = 2_000)
        compose.onNodeWithText("已发送，未确认", substring = true, useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithText("实际是 high", substring = true, useUnmergedTree = true).assertExists()
        assertEquals(2, sliderAt())
    }

    /** 离开会话页不取消切换请求，回来还看得到它在切。 */
    @Test
    fun leavingTheChatDoesNotCancelTheSwitch() {
        show()
        openModels()
        pick("Sonnet 5.6")
        onChat.value = false
        compose.waitForIdle()
        assertFalse(models.cancelled)
        onChat.value = true
        compose.waitForIdle()
        openModels()
        compose.onNodeWithTag(MODEL_SWITCHING_TAG, useUnmergedTree = true).assertExists()
        models.reply.complete(Unit)
        compose.waitForIdle()
        compose.onNodeWithTag(MODEL_SWITCHING_TAG, useUnmergedTree = true).assertDoesNotExist()
    }

    /** 拖动途中不发，松手才发。直接测滑动条本身：抽屉在 Robolectric 里落点不准。 */
    @Test
    fun draggingSendsOnlyOnRelease() {
        val picked = mutableListOf<String>()
        compose.setContent {
            HerdrTheme { EffortSlider(LEVELS, level = "low", enabled = true, onPick = { picked += it }) }
        }
        slider().performTouchInput {
            down(percentOffset(0.05f, 0.5f))
            for (step in 2..19) moveTo(percentOffset(step * 0.05f, 0.5f))
        }
        compose.waitForIdle()
        assertEquals(emptyList<String>(), picked)
        slider().performTouchInput { up() }
        compose.waitForIdle()
        assertEquals(listOf("max"), picked)
    }

    private fun show() {
        compose.setContent {
            HerdrTheme {
                if (onChat.value) {
                    ChatScreen(
                        snapshot = snapshot.value,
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
                        modelSwitching = controller,
                        loadImage = null,
                        loadToolDetail = null,
                    )
                }
            }
        }
    }

    // 状态行写的是短名（opus-5-6），给人看的名字只在弹窗里
    private fun row(name: String) = compose.onNodeWithText(name)

    // 抽屉在 Robolectric 里落点不准，走语义点击
    private fun pick(name: String) {
        row(name).performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
    }

    private fun openModels() {
        compose.onNodeWithTag(COMPOSER_MODEL_TAG).performClick()
        compose.waitForIdle()
    }

    @Test
    fun leftSideOpensModelSheetAndRightSideOpensSessionInfo() {
        show()
        compose.onNodeWithTag(COMPOSER_INFO_TAG).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag(SESSION_INFO_TAG, useUnmergedTree = true).assertExists()
        compose.onNodeWithTag(MODEL_SWITCH_TAG).assertDoesNotExist()
    }

    @Test
    fun switchingSpinsThenFollowsTheAgentAndKeepsTheSheetOpen() {
        show()
        openModels()
        row("Opus 5.6").assertIsSelected()
        pick("Sonnet 5.6")
        assertEquals(listOf("sonnet"), models.asked)
        compose.onNodeWithTag(MODEL_SWITCHING_TAG, useUnmergedTree = true).assertExists()
        snapshot.value = snapshot.value.copy(agents = listOf(agent.copy(model = "sonnet-5-6")))
        models.reply.complete(Unit)
        compose.waitForIdle()
        compose.onNodeWithTag(MODEL_SWITCHING_TAG, useUnmergedTree = true).assertDoesNotExist()
        row("Sonnet 5.6").assertIsSelected()
    }

    @Test
    fun failureFallsBackToTheOldValueWithTheReason() {
        show()
        openModels()
        pick("Sonnet 5.6")
        models.reply.completeExceptionally(
            Status.DEADLINE_EXCEEDED.withDescription("switch_unconfirmed: 没能确认换成没有").asException(),
        )
        compose.waitForIdle()
        compose.onNodeWithText("没能确认换成没有", substring = true, useUnmergedTree = true).assertExists()
        row("Opus 5.6").assertIsSelected()
        row("Sonnet 5.6").assertIsNotSelected()
    }

    @Test
    fun aConfirmCardDisablesTheSheet() {
        show()
        openModels()
        snapshot.value = snapshot.value.copy(
            prompt = dev.local.herdrchat.net.Prompt(
                terminal = "t1",
                requestId = "r1",
                content = dev.local.herdrchat.net.PromptContent.Permission("Bash", "ls"),
            ),
        )
        compose.waitForIdle()
        compose.onNodeWithText("有确认卡等着", substring = true).assertExists()
        row("Sonnet 5.6").assertIsNotEnabled()
    }

    @Test
    fun aSessionWithNeitherValueStillOffersToPickAModel() {
        snapshot.value = Snapshot(agents = listOf(Agent(terminal = "t1", app = "claude-code")), openTerminal = "t1")
        show()
        compose.onNodeWithText("选择模型").assertExists()
    }

    @Test
    fun otherAgentsGetNoModelSheet() {
        snapshot.value = snapshot.value.copy(agents = listOf(agent.copy(app = "omp")))
        show()
        openModels()
        compose.onNodeWithTag(MODEL_SWITCH_TAG).assertDoesNotExist()
        compose.onNodeWithTag(SESSION_INFO_TAG, useUnmergedTree = true).assertExists()
    }
}
