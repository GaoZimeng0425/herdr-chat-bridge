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
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

/**
 * agent-adapters 02：手机认得出 agent。演示模式（parity-1-discover 02）还没做，先在预览里看全——三种 agent 的会话卡
 * （头像右下角的小角标，认不出的种类不叠）、会话头副标题第一项的 agent 名、看不到内容时的三种提示
 * （还没接入 / 没接上 / 不可用）。真机上 omp / opencode 要到票 05 / 10 之后才会出现后两种。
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
internal fun AgentCardsPreview() {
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
internal fun AgentNoticeKindsPreview() {
    val samples = listOf("opencode" to null, "omp" to "not_reported", "opencode" to "unavailable")
    Row(Modifier.fillMaxSize()) {
        for ((app, adapterState) in samples) {
            Box(Modifier.weight(1f).fillMaxHeight()) {
                chatScreenPreview(agentOf(app), adapterState = adapterState)
            }
        }
    }
}
