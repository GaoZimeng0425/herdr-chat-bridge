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
    fun `chat 消息 text 与 tool 双形态`() {
        val text = Bridge.ChatMessage.newBuilder()
            .setId("m1").setRole(Bridge.Role.ROLE_USER).setTs("t")
            .addParts(Bridge.Part.newBuilder().setText("你好"))
            .build()
        val mapped = ProtoMapping.chatMessage(text)
        assertEquals("user", mapped.role)
        assertEquals(listOf(Part.Text("你好")), mapped.parts)

        val tool = Bridge.ChatMessage.newBuilder()
            .setId("m2").setRole(Bridge.Role.ROLE_ASSISTANT)
            .addParts(
                Bridge.Part.newBuilder().setTool(
                    Bridge.ToolCall.newBuilder()
                        .setToolUseId("u1").setName("Bash").setSummary("ls")
                        .setResult(Bridge.ToolResult.newBuilder().setOk(true).setPreview("done")),
                ),
            )
            .build()
        val mappedTool = ProtoMapping.chatMessage(tool)
        assertEquals("assistant", mappedTool.role)
        val part = mappedTool.parts.single() as Part.Tool
        assertEquals("Bash", part.name)
        assertEquals(true, part.result?.ok)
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
    fun `chat 事件分发 terminal 由流上下文提供`() {
        val snap = Bridge.ChatEvent.newBuilder()
            .setSnapshot(
                Bridge.ChatSnapshot.newBuilder().setMore(true).setBefore("cur-1")
                    .addMessages(Bridge.ChatMessage.newBuilder().setId("m1")),
            )
            .build()
        val ev = ProtoMapping.chatEvent(snap, "tA") as BridgeEvent.ChatSnapshot
        assertEquals("tA", ev.terminal)
        assertTrue(ev.more)
        assertEquals("cur-1", ev.before)
        assertEquals(listOf("m1"), ev.messages.map { it.id })

        val reset = Bridge.ChatEvent.newBuilder().setReset(Bridge.ChatReset.getDefaultInstance()).build()
        assertEquals(BridgeEvent.ChatReset("tA"), ProtoMapping.chatEvent(reset, "tA"))

        val prompt = Bridge.ChatEvent.newBuilder()
            .setPrompt(
                Bridge.ChatPrompt.newBuilder().setRequestId("r1").setCreatedAt(42)
                    .setPermission(Bridge.ToolPermission.newBuilder().setToolName("Bash").setSummary("ls -la").setDescription("列目录")),
            )
            .build()
        val mapped = ProtoMapping.chatEvent(prompt, "tA") as BridgeEvent.PromptShown
        assertEquals(
            Prompt("tA", "r1", PromptContent.Permission("Bash", "ls -la", "列目录"), createdAt = 42),
            mapped.prompt,
        )
        val question = Bridge.ChatEvent.newBuilder()
            .setPrompt(
                Bridge.ChatPrompt.newBuilder().setRequestId("r3").setQuestion(
                    Bridge.QuestionPrompt.newBuilder().addQuestions(
                        Bridge.Question.newBuilder().setQuestion("选哪种颜色？").setHeader("颜色").setMultiSelect(true)
                            .addOptions(Bridge.QuestionOption.newBuilder().setLabel("红").setDescription("热烈")),
                    ),
                ),
            )
            .build()
        assertEquals(
            PromptContent.Questions(listOf(Question("选哪种颜色？", "颜色", listOf(QuestionOption("红", "热烈")), multiSelect = true))),
            (ProtoMapping.chatEvent(question, "tA") as BridgeEvent.PromptShown).prompt.content,
        )
        // 认不出的内容（无 content）归 Unsupported，不崩
        val empty = Bridge.ChatEvent.newBuilder().setPrompt(Bridge.ChatPrompt.newBuilder().setRequestId("r3")).build()
        assertEquals(PromptContent.Unsupported, (ProtoMapping.chatEvent(empty, "tA") as BridgeEvent.PromptShown).prompt.content)
        val resolved = Bridge.ChatEvent.newBuilder()
            .setResolved(Bridge.PromptResolved.newBuilder().setRequestId("r1").setOutcome(Bridge.PromptOutcome.PROMPT_OUTCOME_ANSWERED))
            .build()
        assertEquals(BridgeEvent.PromptResolved("tA", "r1"), ProtoMapping.chatEvent(resolved, "tA"))
    }

    @Test
    fun `未知格式跳过不报错 UNRECOGNIZED 状态与空事件归 null`() {
        // 前向兼容纪律：proto 未知枚举值（对端升过版本）不崩，按无状态处理
        val unrecognized = Bridge.Agent.newBuilder().setTerminal("tA")
            .setStateValue(99) // UNRECOGNIZED
            .build()
        assertNull(ProtoMapping.agent(unrecognized).state)

        assertNull(ProtoMapping.watchEvent(Bridge.AgentEvent.getDefaultInstance())) // 未设 oneof
        assertNull(ProtoMapping.chatEvent(Bridge.ChatEvent.getDefaultInstance(), "tA"))
    }

    @Test
    fun `chat 消息 queued 透传 缺省与显式 false 归 false`() {
        // chatv2 00/01 票：optional bool queued——jsonl promptSource=="queued" 的用户消息
        val queued = Bridge.ChatMessage.newBuilder()
            .setId("q1").setRole(Bridge.Role.ROLE_USER)
            .setQueued(true)
            .addParts(Bridge.Part.newBuilder().setText("排队消息"))
            .build()
        assertTrue(ProtoMapping.chatMessage(queued).queued)

        // 缺省（老 bridge / 普通输入）与显式 false 都归 false
        val plain = Bridge.ChatMessage.newBuilder().setId("q2").setRole(Bridge.Role.ROLE_USER).build()
        assertEquals(false, ProtoMapping.chatMessage(plain).queued)
        val explicitFalse = plain.toBuilder().setQueued(false).build()
        assertEquals(false, ProtoMapping.chatMessage(explicitFalse).queued)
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
    fun `工具调用的任务变更 两种都映射 普通工具为 null`() {
        fun toolPart(call: Bridge.ToolCall.Builder): Part =
            ProtoMapping.chatMessage(
                Bridge.ChatMessage.newBuilder().setId("m1").setRole(Bridge.Role.ROLE_ASSISTANT)
                    .addParts(Bridge.Part.newBuilder().setTool(call))
                    .build(),
            ).parts.single()

        val created = toolPart(
            Bridge.ToolCall.newBuilder().setToolUseId("tu1").setName("TaskCreate")
                .setTaskCreated(
                    Bridge.TaskCreated.newBuilder().setId(4).setTitle("换掉硬编码颜色").setDescription("把 #fff 换成 token"),
                ),
        ) as Part.Tool
        assertEquals(TaskChange.Created(4, "换掉硬编码颜色", "把 #fff 换成 token"), created.task)

        val status = toolPart(
            Bridge.ToolCall.newBuilder().setToolUseId("tu2").setName("TaskUpdate")
                .setTaskStatus(Bridge.TaskStatusUpdated.newBuilder().setId(1).setStatus("in_progress")),
        ) as Part.Tool
        assertEquals(TaskChange.Status(1, "in_progress"), status.task)

        val plain = toolPart(Bridge.ToolCall.newBuilder().setToolUseId("tu3").setName("Bash").setSummary("ls")) as Part.Tool
        assertNull(plain.task)
        assertEquals("ls", plain.summary)
    }

    @Test
    fun `history 回复带回更早一页的游标`() {
        val reply = Bridge.HistoryReply.newBuilder()
            .setMore(true).setBefore("cur-2")
            .addMessages(Bridge.ChatMessage.newBuilder().setId("m0"))
            .build()
        val page = ProtoMapping.historyPage(reply, "tA")
        assertEquals(BridgeEvent.HistoryPage("tA", page.messages, more = true, before = "cur-2"), page)
        assertEquals(listOf("m0"), page.messages.map { it.id })
    }

    @Test
    fun `游标失效 = FAILED_PRECONDITION 加 cursor_expired 前缀 其余错误不算`() {
        val expired = io.grpc.Status.FAILED_PRECONDITION.withDescription("cursor_expired: 游标失效（会话已切换）")
        assertTrue(isCursorExpired(io.grpc.StatusException(expired)))
        assertFalse(isCursorExpired(io.grpc.StatusException(io.grpc.Status.FAILED_PRECONDITION.withDescription("not_an_agent: t1"))))
        assertFalse(isCursorExpired(io.grpc.StatusException(io.grpc.Status.UNAVAILABLE)))
        assertFalse(isCursorExpired(IllegalStateException("x")))
    }

    @Test
    fun sessionInfoMapsEveryField() {
        val proto = Bridge.SessionInfoReply.newBuilder()
            .setStartedAtMs(1_763_643_601_000)
            .setInputTokens(1036)
            .setCacheReadTokens(900)
            .setPermissionMode("bypassPermissions")
            .addAllSkills(listOf("tdd", "grilling"))
            .build()
        assertEquals(
            SessionInfo(
                startedAtMs = 1_763_643_601_000,
                inputTokens = 1036,
                cacheReadTokens = 900,
                permissionMode = "bypassPermissions",
                skills = listOf("tdd", "grilling"),
            ),
            ProtoMapping.sessionInfo(proto),
        )
    }
}
