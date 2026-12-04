package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.SessionCardItem
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.Question
import dev.local.herdrchat.net.QuestionOption
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

/**
 * agent-adapters 02「手机认得出 agent」的预览，Android Studio 里看。演示模式（parity-1-discover 02）还没做，这里先把
 * 真机上暂时看不到的形态备齐：三种 agent 的会话卡（认不出的种类不叠角标）、会话头副标题的 agent 名、看不到内容时的三种提示
 * （还没接入 / 没接上 / 不可用）、带 omp / opencode 名字的确认卡与提问卡。
 *
 * 这几个预览是 private：仓里每个非 private 的 @Preview 都会被 Roborazzi 自动收成截图用例（要配基线），
 * 用户 2026-12-04 规定样式 / 文案不加测试，所以不进用例。
 */

private fun agentOf(app: String, state: String = "idle", title: String = "架构问题排查") = previewAgent(state).copy(
    terminal = "t-$app-$state",
    app = app,
    title = title,
    where = "herdr-chat-bridge / 1",
    cwd = "/Users/x/herdr-chat-bridge",
    branch = "main",
)

/** 三种 agent 的会话卡 + 一个认不出的种类（不叠角标）。 */
@Preview
@Composable
private fun AgentCardsPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf(
                agentOf("claude-code", "working", "应用商店上架缺项"),
                agentOf("omp", "idle", "TICKET: Report completed tasks summary"),
                agentOf("opencode", "blocked", "Herdr skillshare layout"),
                agentOf("codex", "idle", "认不出的种类不叠角标"),
            ).forEach { agent ->
                SessionCard(item = SessionCardItem(agent), onOpen = {})
            }
        }
    }
}

/** 会话头副标题的 agent 名 + 看不到内容的三种提示：还没接入（opencode）/ 没接上（omp）/ 不可用（opencode）。 */
@Preview(widthDp = 1080, heightDp = 720)
@Composable
private fun AgentNoticeKindsPreview() {
    val samples = listOf("opencode" to null, "omp" to "not_reported", "opencode" to "unavailable")
    Row(Modifier.fillMaxSize()) {
        for ((app, adapterState) in samples) {
            Box(Modifier.weight(1f).fillMaxHeight()) {
                chatScreenPreview(agentOf(app), adapterState = adapterState)
            }
        }
    }
}

/** 标题按 agent 显示名的确认卡（omp 的工具权限）与提问卡（opencode 的选择题）。 */
@Preview
@Composable
private fun AgentPanelsPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            ConfirmPanel(
                prompt = Prompt(terminal = "t", requestId = "r1", content = PromptContent.Permission("Bash", "rm -rf build && make")),
                agentName = "omp",
                error = null,
                onAnswer = { _, _ -> },
                onAnswerQuestion = { _, _ -> },
            )
            ConfirmPanel(
                prompt = Prompt(
                    terminal = "t",
                    requestId = "r2",
                    content = PromptContent.Questions(
                        listOf(
                            Question(
                                "先改哪一层？",
                                "范围",
                                listOf(QuestionOption("投影层", ""), QuestionOption("词典", "")),
                                multiSelect = false,
                            ),
                        ),
                    ),
                ),
                agentName = "opencode",
                error = null,
                onAnswer = { _, _ -> },
                onAnswerQuestion = { _, _ -> },
            )
        }
    }
}
