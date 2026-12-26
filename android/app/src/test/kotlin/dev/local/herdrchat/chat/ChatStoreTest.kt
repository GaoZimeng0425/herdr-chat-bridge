package dev.local.herdrchat.chat

import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.BridgeStatus
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.net.UsageWindow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * ChatStore 归约测试（06 票 gRPC 事件模型版，message-model 09 起会话流只剩 OpenProjected）：agents/spaces 列表、
 * 会话流按终端归属、确认卡、发送占位（unary 回执）、翻页闸门、loading/failed/reopen 状态机——后者是 WS 时代
 * 空白 bug 修出的 UX 语义，必须钉住。整串与四种操作的归约见 [ChatStoreProjectedTest]。
 */
class ChatStoreTest {

    private fun agent(t: String, state: String? = "idle") =
        Agent(terminal = t, title = "标题$t", where = "UI / 1", state = state, turn = 1)

    private fun msg(id: String, role: String, text: String, terminal: String = "tA") = ChatMessage(
        id = id,
        terminal = terminal,
        role = role,
        ts = "2026-11-20T12:00:00Z",
        parts = listOf(Part.Text(text)),
    )

    private fun list(
        vararg entries: ChatMessage,
        terminal: String = "tA",
        more: Boolean = false,
    ) = BridgeEvent.ProjectedList(terminal = terminal, entries = entries.toList(), more = more)

    @Test
    fun `watch 快照全量替换 agents 与 spaces`() {
        val store = ChatStore()
        store.onEvent(BridgeEvent.AgentsSnapshot(listOf(agent("tA"), agent("tB")), listOf(Space("UI"))))
        assertEquals(listOf("tA", "tB"), store.agents.map { it.terminal })
        assertEquals(listOf("UI"), store.spaces.map { it.name })
        store.onEvent(BridgeEvent.AgentsSnapshot(listOf(agent("tC")), emptyList()))
        assertEquals(listOf("tC"), store.agents.map { it.terminal })
        assertTrue(store.spaces.isEmpty())
    }

    @Test
    fun `agent_updated 覆盖单条 gone 移除`() {
        val store = ChatStore()
        store.onEvent(BridgeEvent.AgentsSnapshot(listOf(agent("tA"), agent("tB")), emptyList()))
        store.onEvent(BridgeEvent.AgentUpdated(agent("tA", state = "working")))
        assertEquals("working", store.agents.first { it.terminal == "tA" }.state)
        store.onEvent(BridgeEvent.AgentGone(terminal = "tB"))
        assertEquals(listOf("tA"), store.agents.map { it.terminal })
    }

    @Test
    fun `bridge status 未到为 null 到达后跟随最新一条`() {
        val store = ChatStore()
        assertNull(store.bridgeStatus)
        store.onEvent(BridgeEvent.BridgeStatusChanged(BridgeStatus(false, "0.2.0", "")))
        assertEquals(false, store.bridgeStatus?.hcConnected)
        store.onEvent(BridgeEvent.BridgeStatusChanged(BridgeStatus(true, "0.2.0", "0.1.21")))
        assertEquals("0.1.21", store.bridgeStatus?.hcVersion)
    }

    @Test
    fun `账户用量未到为 null 到达后整份替换`() {
        val store = ChatStore()
        assertNull(store.accountUsage)
        val first = AccountUsage(listOf(UsageWindow("five_hour", 40.0, 0)), measuredAtMs = 1)
        store.onEvent(BridgeEvent.AccountUsageChanged(first))
        assertEquals(first, store.accountUsage)
        val next = AccountUsage(listOf(UsageWindow("seven_day", 64.0, 0)), measuredAtMs = 2)
        store.onEvent(BridgeEvent.AccountUsageChanged(next))
        assertEquals(next, store.accountUsage)
    }

    @Test
    fun `新 Watch 流的快照清掉上一条流的用量读数`() {
        // bridge 重启后内存里没有读数：新流不会补发 usage，手机不能还挂着旧小条
        val store = ChatStore()
        store.onEvent(BridgeEvent.AccountUsageChanged(AccountUsage(listOf(UsageWindow("five_hour", 40.0, 0)), measuredAtMs = 1)))
        store.onEvent(BridgeEvent.AgentsSnapshot(emptyList(), emptyList()))
        assertNull(store.accountUsage)
    }

    @Test
    fun `打开后 loading 转圈 整串落地解除 markOpenFailed 后可重开`() {
        val store = ChatStore()
        store.open("tA")
        assertTrue(store.loading)
        assertFalse(store.openFailed)
        // 整串没回来（超时/断流）：错误态 + 重试入口
        store.markOpenFailed()
        assertFalse(store.loading)
        assertTrue(store.openFailed)
        // 重开：再次转圈、清失败态
        store.open("tA")
        assertTrue(store.loading)
        assertFalse(store.openFailed)
        store.onEvent(list(msg("m1", "user", "问")))
        assertFalse(store.loading)
        assertEquals(1, store.messages.size)
        // 晚到的失败清除在整串之后不再生效（markOpenFailed 只在 loading 中生效）
        store.markOpenFailed()
        assertFalse(store.openFailed)
    }

    @Test
    fun `会话流事件按 terminal 归属 其他终端不串台`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(list(msg("m1", "user", "问")))
        store.onEvent(list(msg("x1", "user", "别的终端"), terminal = "tB"))
        assertEquals(1, store.messages.size)
        store.onEvent(BridgeEvent.ProjectedAppended("tB", msg("x2", "assistant", "回")))
        assertEquals(1, store.messages.size)
        store.onEvent(BridgeEvent.ProjectedAppended("tA", msg("m2", "assistant", "答")))
        assertEquals(2, store.messages.size)
    }

    @Test
    fun `同流再来一次整串 消息整体替换 挂起的确认只由 resolved 撤`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(list(msg("m1", "user", "问"), msg("m2", "assistant", "答")))
        store.onEvent(BridgeEvent.PromptShown(permission("r1", "ls")))
        store.onEvent(list(msg("n1", "user", "新会话")))
        assertEquals(listOf("n1"), store.messages.map { it.id })
        assertEquals("r1", store.prompt?.requestId)
    }

    private fun permission(id: String, summary: String, terminal: String = "tA") =
        Prompt(terminal = terminal, requestId = id, content = PromptContent.Permission("Bash", summary))

    @Test
    fun `确认按 requestId 归档 各自 resolved 撤卡`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(BridgeEvent.PromptShown(permission("r1", "ls")))
        store.onEvent(BridgeEvent.PromptShown(permission("r2", "rm x")))
        store.onEvent(BridgeEvent.PromptShown(permission("r1", "ls"))) // 重推不重复
        store.onEvent(BridgeEvent.PromptShown(permission("r9", "别的终端", terminal = "tB")))
        assertEquals(listOf("r2", "r1"), store.prompts.map { it.requestId })
        store.onEvent(BridgeEvent.PromptResolved("tA", "r2"))
        assertEquals("r1", store.prompt?.requestId)
        store.onEvent(BridgeEvent.PromptResolved("tA", "r1"))
        assertNull(store.prompt)
    }

    @Test
    fun `作答失败 已处理则撤卡提示 其他失败留卡可重试`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(BridgeEvent.PromptShown(permission("r1", "ls")))
        store.markAnswerFailed("r1", alreadyHandled = false)
        assertEquals("r1", store.prompt?.requestId)
        assertNotNull(store.promptError)
        store.markAnswering("r1")
        assertNull(store.promptError)
        assertTrue(store.promptAnswering)
        store.markAnswerFailed("r1", alreadyHandled = true)
        assertNull(store.prompt)
        assertTrue(!store.promptAnswering)
        assertEquals("这个确认已在别处处理", store.promptError)
        store.open("tA")
        assertNull(store.promptError)
    }

    @Test
    fun `作答失败 服务端说清了原因的照说 其余是固定的一句 已处理的另说`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(BridgeEvent.PromptShown(permission("r1", "ls")))

        store.markAnswerFailed(
            "r1",
            alreadyHandled = false,
            error = io.grpc.StatusException(
                io.grpc.Status.INVALID_ARGUMENT.withDescription("bad_request: 这道题答不了：「北」打不进去"),
            ),
        )
        assertEquals("这道题答不了：「北」打不进去", store.promptError)

        store.markAnswerFailed(
            "r1",
            alreadyHandled = false,
            error = io.grpc.StatusException(
                io.grpc.Status.UNAVAILABLE.withDescription("answer_unconfirmed: 没等到 omp 收下的确认"),
            ),
        )
        assertEquals("没等到 omp 收下的确认", store.promptError)

        store.markAnswerFailed(
            "r1",
            alreadyHandled = false,
            error = io.grpc.StatusException(io.grpc.Status.UNAVAILABLE.withDescription("hc keys: hc request timeout")),
        )
        assertEquals("作答没送达，请重试", store.promptError)

        store.markAnswerFailed(
            "r1",
            alreadyHandled = false,
            error = java.io.IOException("boom"),
        )
        assertEquals("作答没送达，请重试", store.promptError)

        store.markAnswerFailed(
            "r1",
            alreadyHandled = true,
            error = io.grpc.StatusException(io.grpc.Status.ABORTED.withDescription("prompt_resolved: 该确认已被处理")),
        )
        assertEquals("这个确认已在别处处理", store.promptError)
    }

    @Test
    fun `同一张卡重推（内容换了）不清作答失败的提示 新卡才清`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(BridgeEvent.PromptShown(permission("r1", "ls")))
        store.markAnswerFailed("r1", alreadyHandled = false, error = null)
        assertNotNull(store.promptError)

        // omp 的提问答不了了：服务端把同一张卡换成「去 Mac」的重推（同一个 requestId）
        store.onEvent(BridgeEvent.PromptShown(Prompt("tA", "r1", PromptContent.MacOnly("Color?"))))
        assertNotNull("刚报的失败原因还要看得到", store.promptError)
        assertEquals(PromptContent.MacOnly("Color?"), store.prompt?.content)

        store.onEvent(BridgeEvent.PromptShown(permission("r2", "pwd")))
        assertNull(store.promptError)
    }

    @Test
    fun `确认卡提交中状态按 requestId 精确追踪 撤卡失败切新卡换会话均复位`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(BridgeEvent.PromptShown(permission("r1", "ls")))
        assertTrue(!store.promptAnswering)

        store.markAnswering("r1")
        assertTrue(store.promptAnswering)

        // 推来一张新卡 r2：不误锁 r2
        store.onEvent(BridgeEvent.PromptShown(permission("r2", "pwd")))
        assertEquals("r2", store.prompt?.requestId)
        assertTrue(!store.promptAnswering)

        // r2 提交失败后可重试
        store.markAnswering("r2")
        assertTrue(store.promptAnswering)
        store.markAnswerFailed("r2", alreadyHandled = false)
        assertTrue(!store.promptAnswering)

        // 再次提交并被服务端 resolved 撤卡：提交态清空
        store.markAnswering("r2")
        store.onEvent(BridgeEvent.PromptResolved("tA", "r2"))
        assertEquals("r1", store.prompt?.requestId)
        store.onEvent(BridgeEvent.PromptResolved("tA", "r1"))
        assertTrue(!store.promptAnswering)
        assertNull(store.answeringPromptId)
    }

    @Test
    fun `发送失败出 failed 占位 retry 重新进入 sending`() {
        val store = ChatStore()
        store.open("tA")
        store.send("会失败")
        store.markSendResult("会失败", ok = false)
        assertEquals(SendState.Failed, store.messages.last().sendState)
        store.retry("会失败")
        assertEquals(SendState.Sending, store.messages.last().sendState)
        assertEquals(1, store.messages.size) // failed 占位被清掉重开，不叠加
    }

    @Test
    fun `同文本双发 回执只撤最早一条占位`() {
        val store = ChatStore()
        store.open("tA")
        store.send("一样的话")
        store.send("一样的话")
        // 第一条的 unary 回执：只撤最早占位，第二条保持 Sending
        store.markSendResult("一样的话", ok = true)
        assertEquals(listOf("local:2"), store.messages.map { it.id })
        assertEquals(SendState.Sending, store.messages.single().sendState)
    }

    @Test
    fun `重新打开清掉旧会话的翻页编号`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(list(msg("m2", "user", "2"), more = true))
        assertEquals("m2", store.historyCursor())
        store.open("tA")
        assertNull(store.historyCursor())
        assertFalse(store.moreHistory)
    }

    @Test
    fun `加载更早失败结束复位后可拿同一编号重试 切会话清掉在途`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(list(msg("m3", "user", "3"), more = true))
        assertEquals("m3", store.beginLoadEarlier())
        assertTrue(store.loadingEarlier)
        // 失败结束复位后仍可拿同一编号重试
        store.endLoadEarlier()
        assertFalse(store.loadingEarlier)
        assertEquals("m3", store.beginLoadEarlier())
        // 切会话也会清掉加载中态
        store.open("tB")
        assertFalse(store.loadingEarlier)
        assertNull(store.beginLoadEarlier())
    }
}
