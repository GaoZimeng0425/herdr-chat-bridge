package dev.local.herdrchat.ui

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import dev.local.herdrchat.chat.ModelSwitching
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.ModelChoice
import dev.local.herdrchat.ui.chat.COMPOSER_INFO_TAG
import dev.local.herdrchat.ui.chat.COMPOSER_MODEL_TAG
import dev.local.herdrchat.ui.chat.MODEL_SWITCHING_TAG
import dev.local.herdrchat.ui.chat.MODEL_SWITCH_TAG
import dev.local.herdrchat.ui.chat.SESSION_INFO_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import io.grpc.Status
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 切换模型（model-effort-picker 03）：状态行的两个点击区、点一下就切、在切时转圈、没换成退回原值写原因。 */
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
            ModelChoice("opus", "opus-5-6", "Opus 5.6"),
            ModelChoice("sonnet", "sonnet-5-6", "Sonnet 5.6"),
        )

        override suspend fun switchModel(terminal: String, alias: String) {
            asked += alias
            reply.await()
        }
    }

    private val models = FakeModels()

    private fun show() {
        compose.setContent {
            HerdrTheme {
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
                    modelSwitching = models,
                    loadImage = null,
                    loadToolDetail = null,
                )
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
