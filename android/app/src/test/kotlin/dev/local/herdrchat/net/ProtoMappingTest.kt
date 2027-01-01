package dev.local.herdrchat.net

import bridge.v1.Bridge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** proto → 渲染模型换算（06 票）：枚举字符串化、UNSPECIFIED→null、事件形状分发。 */
class ProtoMappingTest {

    private fun protoAgent(state: Bridge.AgentState = Bridge.AgentState.AGENT_STATE_WORKING) =
        Bridge.Agent.newBuilder()
            .setTerminal("tA")
            .setWhere("UI / 1")
            .setState(state)
            .setStateSince(123)
            .setTurn(2)
            .setWithTranscript(true)
            .setPinned(true)
            .setTools(3)
            .setSeen(4)
            .setEffort("high")
            .setBranch("feature/si-01")
            .setContextUsedTokens(120_000)
            .setContextWindowTokens(1_000_000)
            .setIsAgent(true)
            .build()

    @Test
    fun `agent 字段与状态字符串逐一映射 UNSPECIFIED 归 null`() {
        val mapped = ProtoMapping.agent(protoAgent())
        assertEquals("tA", mapped.terminal)
        assertEquals("working", mapped.state)
        assertEquals(123L, mapped.stateSince)
        assertEquals(2L, mapped.turn)
        assertTrue(mapped.hasTranscript)
        assertTrue(mapped.pinned)
        assertEquals(3L, mapped.tools)
        assertEquals(4L, mapped.seen)
        assertEquals("high", mapped.effort)
        assertEquals("feature/si-01", mapped.branch)
        assertEquals(120_000L, mapped.contextUsedTokens)
        assertEquals(1_000_000L, mapped.contextWindowTokens)
        assertTrue(mapped.isAgent)
        assertNull(ProtoMapping.agent(protoAgent(Bridge.AgentState.AGENT_STATE_UNSPECIFIED)).state)
        assertEquals("blocked", ProtoMapping.agent(protoAgent(Bridge.AgentState.AGENT_STATE_BLOCKED)).state)
    }

    @Test
    fun `非 agent 子终端：isAgent 为 false 状态为 null 父会话原样带过`() {
        val mapped = ProtoMapping.agent(
            Bridge.Agent.newBuilder().setTerminal("c1").setParent("tA").setIsAgent(false).build(),
        )
        assertFalse(mapped.isAgent)
        assertNull(mapped.state)
        assertEquals("tA", mapped.parent)
    }

    @Test
    fun `watch 事件分发 快照带 agents 与 spaces`() {
        val snapshot = Bridge.AgentEvent.newBuilder()
            .setSnapshot(
                Bridge.AgentSnapshot.newBuilder()
                    .addAgents(protoAgent())
                    .addSpaces(Bridge.Space.newBuilder().setName("UI").setTerminals(2).setAgents(1)),
            )
            .build()
        val ev = ProtoMapping.watchEvent(snapshot) as BridgeEvent.AgentsSnapshot
        assertEquals(listOf("tA"), ev.agents.map { it.terminal })
        assertEquals(listOf("UI"), ev.spaces.map { it.name })
        assertEquals(1L, ev.spaces.first().agents)

        val updated = Bridge.AgentEvent.newBuilder().setUpdated(protoAgent()).build()
        assertTrue(ProtoMapping.watchEvent(updated) is BridgeEvent.AgentUpdated)
        val gone = Bridge.AgentEvent.newBuilder().setGone("tA").build()
        assertEquals(BridgeEvent.AgentGone("tA"), ProtoMapping.watchEvent(gone))
        val status = Bridge.AgentEvent.newBuilder()
            .setStatus(Bridge.BridgeStatus.newBuilder().setHcConnected(false).setBridgeVersion("0.2.0"))
            .build()
        assertEquals(
            BridgeEvent.BridgeStatusChanged(BridgeStatus(hcConnected = false, bridgeVersion = "0.2.0", hcVersion = "")),
            ProtoMapping.watchEvent(status),
        )
    }

    @Test
    fun `watch 的账户用量整份映射 重置时刻 0 原样保留`() {
        val usage = Bridge.AgentEvent.newBuilder()
            .setUsage(
                Bridge.AccountUsage.newBuilder()
                    .setMeasuredAtMs(1_796_278_000_000)
                    .addWindows(Bridge.UsageWindow.newBuilder().setKind("five_hour").setPercentUsed(47.5).setResetsAtMs(1_796_281_800_000))
                    .addWindows(Bridge.UsageWindow.newBuilder().setKind("seven_day").setPercentUsed(64.0)),
            )
            .build()
        assertEquals(
            BridgeEvent.AccountUsageChanged(
                AccountUsage(
                    windows = listOf(
                        UsageWindow(kind = "five_hour", percentUsed = 47.5, resetsAtMs = 1_796_281_800_000),
                        UsageWindow(kind = "seven_day", percentUsed = 64.0, resetsAtMs = 0),
                    ),
                    measuredAtMs = 1_796_278_000_000,
                ),
            ),
            ProtoMapping.watchEvent(usage),
        )
    }

    @Test
    fun `未知格式跳过不报错 UNRECOGNIZED 状态与空事件归 null`() {
        // 前向兼容纪律：proto 未知枚举值（对端升过版本）不崩，按无状态处理
        val unrecognized = Bridge.Agent.newBuilder().setTerminal("tA")
            .setStateValue(99) // UNRECOGNIZED
            .build()
        assertNull(ProtoMapping.agent(unrecognized).state)

        assertNull(ProtoMapping.watchEvent(Bridge.AgentEvent.getDefaultInstance())) // 未设 oneof
    }

    @Test
    fun `agent 的父会话与模型映射 缺省归空串`() {
        // parity-1-discover 00：协议里是普通 string，空串 = 没有 / 取不到
        val withBoth = protoAgent().toBuilder().setParent("t3").setModel("opus-5-5").build()
        assertEquals("t3", ProtoMapping.agent(withBoth).parent)
        assertEquals("opus-5-5", ProtoMapping.agent(withBoth).model)
        val bare = ProtoMapping.agent(protoAgent())
        assertEquals("", bare.parent)
        assertEquals("", bare.model)
    }

    @Test
    fun `确认卡：答不了的提问映射成只读的 MacOnly 答得了的带说明 空的认不出`() {
        val macOnly = Bridge.QuestionPrompt.newBuilder().setMacOnly("Color?\n○ Red").build()
        assertEquals(
            PromptContent.MacOnly("Color?\n○ Red"),
            ProtoMapping.prompt(Bridge.ChatPrompt.newBuilder().setQuestion(macOnly).build(), "tA").content,
        )

        val question = Bridge.Question.newBuilder().setQuestion("Which color?").setContext("Pick a color.").setMultiSelect(true)
            .addOptions(Bridge.QuestionOption.newBuilder().setLabel("Red"))
            .addOptions(Bridge.QuestionOption.newBuilder().setLabel("Blue"))
            .build()
        val prompt = ProtoMapping.prompt(
            Bridge.ChatPrompt.newBuilder()
                .setRequestId("toolu_ask_1").setCreatedAt(1_764_498_400_000)
                .setQuestion(Bridge.QuestionPrompt.newBuilder().addQuestions(question)).build(),
            "tA",
        )
        assertEquals(
            Prompt(
                "tA",
                "toolu_ask_1",
                PromptContent.Questions(
                    listOf(
                        Question(
                            "Which color?",
                            "",
                            listOf(QuestionOption("Red", ""), QuestionOption("Blue", "")),
                            multiSelect = true,
                            context = "Pick a color.",
                        ),
                    ),
                ),
                createdAt = 1_764_498_400_000,
            ),
            prompt,
        )

        // 既没有题、也没说答不了：认不出（老 bridge 之外的形状），不给一道空题
        val empty = Bridge.QuestionPrompt.getDefaultInstance()
        assertEquals(
            PromptContent.Unsupported,
            ProtoMapping.prompt(Bridge.ChatPrompt.newBuilder().setQuestion(empty).build(), "tA").content,
        )
    }

    @Test
    fun `翻页编号对不上 = FAILED_PRECONDITION 加 cursor_expired 前缀 其余错误不算`() {
        val expired = io.grpc.Status.FAILED_PRECONDITION.withDescription("cursor_expired: 游标失效（会话已切换）")
        assertTrue(isCursorExpired(io.grpc.StatusException(expired)))
        assertFalse(isCursorExpired(io.grpc.StatusException(io.grpc.Status.FAILED_PRECONDITION.withDescription("not_an_agent: t1"))))
        assertFalse(isCursorExpired(io.grpc.StatusException(io.grpc.Status.UNAVAILABLE)))
        assertFalse(isCursorExpired(IllegalStateException("x")))
    }

    @Test
    fun `会话流换了 = UNAVAILABLE 加 session_switched 前缀 其余错误不算`() {
        val switched = io.grpc.Status.UNAVAILABLE.withDescription("session_switched: t2")
        assertTrue(isSessionSwitched(io.grpc.StatusException(switched)))
        assertFalse(isSessionSwitched(io.grpc.StatusException(io.grpc.Status.UNAVAILABLE)))
        assertFalse(isSessionSwitched(io.grpc.StatusException(io.grpc.Status.UNAVAILABLE.withDescription("io exception"))))
        assertFalse(
            isSessionSwitched(
                io.grpc.StatusException(io.grpc.Status.FAILED_PRECONDITION.withDescription("session_switched: t2")),
            ),
        )
        assertFalse(isSessionSwitched(IllegalStateException("x")))
    }

    @Test
    fun sessionInfoMapsEveryField() {
        val proto = Bridge.SessionInfoReply.newBuilder()
            .setStartedAtMs(1_763_643_601_000)
            .setInputTokens(1036)
            .setCacheReadTokens(900)
            .setPermissionMode("bypassPermissions")
            .addAllSkills(listOf("tdd", "grilling"))
            .setOutputTokens(70)
            .setCompactions(2)
            .setCacheExpiresAtMs(1_763_647_201_000)
            .build()
        assertEquals(
            SessionInfo(
                startedAtMs = 1_763_643_601_000,
                inputTokens = 1036,
                cacheReadTokens = 900,
                permissionMode = "bypassPermissions",
                skills = listOf("tdd", "grilling"),
                outputTokens = 70,
                compactions = 2,
                cacheExpiresAtMs = 1_763_647_201_000,
            ),
            ProtoMapping.sessionInfo(proto),
        )
    }
}
