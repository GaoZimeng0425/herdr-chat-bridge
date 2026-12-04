package dev.local.herdrchat.net

import bridge.v1.Bridge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 新消息模型（message-model 02）的 OpenProjected 事件 → 渲染模型：照描述换形状，不认识的条目跳过。 */
class ProjectedMappingTest {

    private fun entry(id: String, build: Bridge.ProjectedEntry.Builder.() -> Unit) =
        Bridge.ProjectedEntry.newBuilder().setId(id).setTs("2026-12-02T09:00:00Z").apply(build).build()

    @Test
    fun `整串的用户与 AI 条目换成同形状的消息 未知条目跳过`() {
        val ev = Bridge.ProjectedEvent.newBuilder().setList(
            Bridge.ProjectedList.newBuilder()
                .addEntries(entry("u1") { setUser(Bridge.ProjectedUser.newBuilder().setText("改成圆角")) })
                .addEntries(
                    entry("a1") {
                        setAssistant(
                            Bridge.ProjectedAssistant.newBuilder()
                                .addParts(Bridge.Part.newBuilder().setReasoning(Bridge.Reasoning.newBuilder().setText("想")))
                                .addParts(Bridge.Part.newBuilder().setText("好的"))
                                .addParts(
                                    Bridge.Part.newBuilder().setTool(
                                        Bridge.ToolCall.newBuilder().setToolUseId("t1").setName("Edit").setSummary("A.kt")
                                            .setResult(Bridge.ToolResult.newBuilder().setOk(true).setPreview("done")),
                                    ),
                                ),
                        )
                    },
                )
                .addEntries(entry("x1") {}) // 没有种类（对端以后新增的）
                .setMore(true),
        ).build()

        val mapped = ProtoMapping.projectedEvent(ev, "tA") as BridgeEvent.ProjectedList
        assertEquals("tA", mapped.terminal)
        assertEquals(true, mapped.more)
        assertEquals(
            listOf(
                ChatMessage("u1", "tA", "user", "2026-12-02T09:00:00Z", listOf(Part.Text("改成圆角"))),
                ChatMessage(
                    "a1",
                    "tA",
                    "assistant",
                    "2026-12-02T09:00:00Z",
                    listOf(Part.Reasoning("想"), Part.Text("好的"), Part.Tool("t1", "Edit", "A.kt", ToolResult(true, "done"))),
                ),
            ),
            mapped.entries,
        )
    }

    @Test
    fun `图片引用 粘贴的图挂在用户消息文字之后 工具看的图是 AI 消息里的图片块`() {
        fun ref(row: String, block: Int, inner: Int?) = Bridge.ImageRef.newBuilder()
            .setRowId(row).setBlock(block).setMediaType("image/png").setBytes(72)
            .apply { if (inner != null) setInner(inner) }
        val ev = Bridge.ProjectedEvent.newBuilder().setList(
            Bridge.ProjectedList.newBuilder()
                .addEntries(entry("u1") { setUser(Bridge.ProjectedUser.newBuilder().setText("[Image #1] 看这张").addImages(ref("u1", 1, null))) })
                .addEntries(entry("r1") { setAssistant(Bridge.ProjectedAssistant.newBuilder().addParts(Bridge.Part.newBuilder().setImage(ref("r1", 0, 1)))) }),
        ).build()

        val mapped = ProtoMapping.projectedEvent(ev, "tA") as BridgeEvent.ProjectedList
        assertEquals(
            listOf(
                listOf(Part.Text("[Image #1] 看这张"), Part.Image(ImageRef("u1", 1, null, "image/png", 72))),
                listOf(Part.Image(ImageRef("r1", 0, 1, "image/png", 72))),
            ),
            mapped.entries.map { it.parts },
        )
    }

    @Test
    fun `确认卡事件同旧流 不认识的事件归 null`() {
        val shown = Bridge.ProjectedEvent.newBuilder().setPrompt(
            Bridge.ChatPrompt.newBuilder().setRequestId("r1")
                .setPermission(Bridge.ToolPermission.newBuilder().setToolName("Bash")),
        ).build()
        assertEquals("r1", (ProtoMapping.projectedEvent(shown, "tA") as BridgeEvent.PromptShown).prompt.requestId)
        val resolved = Bridge.ProjectedEvent.newBuilder().setResolved(Bridge.PromptResolved.newBuilder().setRequestId("r1")).build()
        assertEquals(BridgeEvent.PromptResolved("tA", "r1"), ProtoMapping.projectedEvent(resolved, "tA"))
        assertNull(ProtoMapping.projectedEvent(Bridge.ProjectedEvent.getDefaultInstance(), "tA"))
    }

    @Test
    fun `历史追加一条与按编号改一条 照描述换成同形状的消息 未知条目归 null`() {
        val user = entry("u2") { setUser(Bridge.ProjectedUser.newBuilder().setText("顺便换颜色")) }
        val appended = ProtoMapping.projectedEvent(Bridge.ProjectedEvent.newBuilder().setAppended(user).build(), "tA")
        assertEquals(
            BridgeEvent.ProjectedAppended("tA", ChatMessage("u2", "tA", "user", "2026-12-02T09:00:00Z", listOf(Part.Text("顺便换颜色")))),
            appended,
        )
        val ai = entry("a1") { setAssistant(Bridge.ProjectedAssistant.newBuilder().addParts(Bridge.Part.newBuilder().setText("好"))) }
        val updated = ProtoMapping.projectedEvent(Bridge.ProjectedEvent.newBuilder().setUpdated(ai).build(), "tA")
        assertEquals(
            BridgeEvent.ProjectedUpdated("tA", ChatMessage("a1", "tA", "assistant", "2026-12-02T09:00:00Z", listOf(Part.Text("好")))),
            updated,
        )
        assertNull(ProtoMapping.projectedEvent(Bridge.ProjectedEvent.newBuilder().setAppended(entry("x1") {}).build(), "tA"))
    }

    @Test
    fun `整串里的进行中块与光标 接字与整段重设 照描述映射 未知块跳过`() {
        val liveState = Bridge.ProjectedLiveState.newBuilder()
            .addBlocks(Bridge.ProjectedLiveBlock.newBuilder().setId("b1").setThinking("先想"))
            .addBlocks(Bridge.ProjectedLiveBlock.newBuilder().setId("b2").setText("正在说"))
            .addBlocks(
                Bridge.ProjectedLiveBlock.newBuilder().setId("b3").setTool(
                    Bridge.ProjectedLiveTool.newBuilder().setName("Bash").setSummary("ls"),
                ),
            )
            .addBlocks(Bridge.ProjectedLiveBlock.newBuilder().setId("b4")) // 未知种类跳过
            .setCursor(Bridge.ProjectedCursor.newBuilder().setReplying(true).setLiveBlockId("b2"))
            .build()

        val listEv = Bridge.ProjectedEvent.newBuilder().setList(
            Bridge.ProjectedList.newBuilder().setLive(liveState),
        ).build()
        val mappedList = ProtoMapping.projectedEvent(listEv, "tA") as BridgeEvent.ProjectedList
        val expectedBlocks = listOf(
            ProjectedLiveBlock("b1", LiveBlockKind.THINKING, text = "先想"),
            ProjectedLiveBlock("b2", LiveBlockKind.TEXT, text = "正在说"),
            ProjectedLiveBlock("b3", LiveBlockKind.TOOL, toolName = "Bash", summary = "ls"),
        )
        assertEquals(expectedBlocks, mappedList.liveBlocks)
        assertEquals(ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.LiveBlock("b2")), mappedList.cursor)

        val deltaEv = Bridge.ProjectedEvent.newBuilder().setLiveDelta(
            Bridge.ProjectedLiveDelta.newBuilder().setId("b2").setText("，继续"),
        ).build()
        assertEquals(BridgeEvent.ProjectedLiveDelta("tA", "b2", "，继续"), ProtoMapping.projectedEvent(deltaEv, "tA"))

        val resetEntry = Bridge.ProjectedEvent.newBuilder().setLiveReset(
            Bridge.ProjectedLiveState.newBuilder().setCursor(
                Bridge.ProjectedCursor.newBuilder().setReplying(true).setEntryId("a1"),
            ),
        ).build()
        assertEquals(
            BridgeEvent.ProjectedLiveReset("tA", emptyList(), ProjectedCursor(true, ProjectedCursor.Anchor.Entry("a1"))),
            ProtoMapping.projectedEvent(resetEntry, "tA"),
        )

        val resetStandalone = Bridge.ProjectedEvent.newBuilder().setLiveReset(
            Bridge.ProjectedLiveState.newBuilder().setCursor(
                Bridge.ProjectedCursor.newBuilder().setReplying(true).setStandalone(true),
            ),
        ).build()
        assertEquals(
            BridgeEvent.ProjectedLiveReset("tA", emptyList(), ProjectedCursor(true, ProjectedCursor.Anchor.Standalone)),
            ProtoMapping.projectedEvent(resetStandalone, "tA"),
        )
    }

    @Test
    fun `你说的话的占位 发送中与等待中 映射成用户输入块`() {
        val ev = Bridge.ProjectedEvent.newBuilder().setLiveReset(
            Bridge.ProjectedLiveState.newBuilder()
                .addBlocks(Bridge.ProjectedLiveBlock.newBuilder().setId("b1").setText("在跑"))
                .addBlocks(
                    Bridge.ProjectedLiveBlock.newBuilder().setId("b2")
                        .setUser(Bridge.ProjectedLiveUser.newBuilder().setText("跑完告诉我").setWaiting(true)),
                )
                .addBlocks(
                    Bridge.ProjectedLiveBlock.newBuilder().setId("b3")
                        .setUser(Bridge.ProjectedLiveUser.newBuilder().setText("帮我看看")),
                ),
        ).build()
        assertEquals(
            BridgeEvent.ProjectedLiveReset(
                "tA",
                listOf(
                    ProjectedLiveBlock("b1", LiveBlockKind.TEXT, text = "在跑"),
                    ProjectedLiveBlock("b2", LiveBlockKind.USER_INPUT, text = "跑完告诉我", waiting = true),
                    ProjectedLiveBlock("b3", LiveBlockKind.USER_INPUT, text = "帮我看看"),
                ),
                ProjectedCursor(),
            ),
            ProtoMapping.projectedEvent(ev, "tA"),
        )
    }

    @Test
    fun `提示行条目 三种映射成提示消息`() {
        fun notice(kind: Bridge.NoticeKind, text: String = "") =
            entry("n1") { setNotice(Bridge.ProjectedNotice.newBuilder().setKind(kind).setText(text)) }
        fun mapped(e: Bridge.ProjectedEntry) =
            (ProtoMapping.projectedEvent(Bridge.ProjectedEvent.newBuilder().setAppended(e).build(), "tA") as BridgeEvent.ProjectedAppended).entry
        assertEquals(
            ChatMessage("n1", "tA", "notice", "2026-12-02T09:00:00Z", notice = Notice(Notice.Kind.Compacted)),
            mapped(notice(Bridge.NoticeKind.NOTICE_KIND_COMPACTED)),
        )
        assertEquals(Notice(Notice.Kind.Interrupted), mapped(notice(Bridge.NoticeKind.NOTICE_KIND_INTERRUPTED)).notice)
        assertEquals(
            Notice(Notice.Kind.ApiError, "API Error: Connection lost"),
            mapped(notice(Bridge.NoticeKind.NOTICE_KIND_API_ERROR, "API Error: Connection lost")).notice,
        )
        // 对端以后新增的提示种类：整条跳过
        assertNull(
            ProtoMapping.projectedEvent(
                Bridge.ProjectedEvent.newBuilder().setAppended(notice(Bridge.NoticeKind.NOTICE_KIND_UNSPECIFIED)).build(),
                "tA",
            ),
        )
    }

    @Test
    fun `翻页回复换成前插页 未知条目跳过`() {
        val reply = Bridge.ProjectedHistoryReply.newBuilder()
            .addEntries(entry("u1") { setUser(Bridge.ProjectedUser.newBuilder().setText("更早的一句")) })
            .addEntries(entry("x1") {})
            .setMore(true)
            .build()
        val mapped = ProtoMapping.projectedPage(reply, "tA")
        assertEquals("tA", mapped.terminal)
        assertEquals(true, mapped.more)
        assertEquals(listOf(ChatMessage("u1", "tA", "user", "2026-12-02T09:00:00Z", listOf(Part.Text("更早的一句")))), mapped.entries)
    }

    @Test
    fun `确认卡内容 权限与选择题逐项映射 认不出的内容归 Unsupported`() {
        fun shown(prompt: Bridge.ChatPrompt.Builder) =
            (ProtoMapping.projectedEvent(Bridge.ProjectedEvent.newBuilder().setPrompt(prompt).build(), "tA") as BridgeEvent.PromptShown).prompt

        assertEquals(
            Prompt("tA", "r1", PromptContent.Permission("Bash", "ls -la", "列目录"), createdAt = 42),
            shown(
                Bridge.ChatPrompt.newBuilder().setRequestId("r1").setCreatedAt(42)
                    .setPermission(Bridge.ToolPermission.newBuilder().setToolName("Bash").setSummary("ls -la").setDescription("列目录")),
            ),
        )
        assertEquals(
            PromptContent.Questions(listOf(Question("选哪种颜色？", "颜色", listOf(QuestionOption("红", "热烈")), multiSelect = true))),
            shown(
                Bridge.ChatPrompt.newBuilder().setRequestId("r2").setQuestion(
                    Bridge.QuestionPrompt.newBuilder().addQuestions(
                        Bridge.Question.newBuilder().setQuestion("选哪种颜色？").setHeader("颜色").setMultiSelect(true)
                            .addOptions(Bridge.QuestionOption.newBuilder().setLabel("红").setDescription("热烈")),
                    ),
                ),
            ).content,
        )
        // 认不出的内容（无 content）归 Unsupported，不崩
        assertEquals(PromptContent.Unsupported, shown(Bridge.ChatPrompt.newBuilder().setRequestId("r3")).content)
    }

    @Test
    fun `AI 条目里工具调用的任务变更 两种都映射 普通工具为 null`() {
        fun toolPart(call: Bridge.ToolCall.Builder): Part.Tool {
            val ev = Bridge.ProjectedEvent.newBuilder().setAppended(
                entry("a1") { setAssistant(Bridge.ProjectedAssistant.newBuilder().addParts(Bridge.Part.newBuilder().setTool(call))) },
            ).build()
            return (ProtoMapping.projectedEvent(ev, "tA") as BridgeEvent.ProjectedAppended).entry.parts.single() as Part.Tool
        }

        val created = toolPart(
            Bridge.ToolCall.newBuilder().setToolUseId("tu1").setName("TaskCreate")
                .setTaskCreated(Bridge.TaskCreated.newBuilder().setId(4).setTitle("换掉硬编码颜色").setDescription("把 #fff 换成 token")),
        )
        assertEquals(TaskChange.Created(4, "换掉硬编码颜色", "把 #fff 换成 token"), created.task)

        val status = toolPart(
            Bridge.ToolCall.newBuilder().setToolUseId("tu2").setName("TaskUpdate")
                .setTaskStatus(Bridge.TaskStatusUpdated.newBuilder().setId(1).setStatus("in_progress")),
        )
        assertEquals(TaskChange.Status(1, "in_progress"), status.task)

        val plain = toolPart(Bridge.ToolCall.newBuilder().setToolUseId("tu3").setName("Bash").setSummary("ls"))
        assertNull(plain.task)
        assertEquals("ls", plain.summary)
    }

    @Test
    fun `整串带适配器状态 转小写串 缺省归空`() {
        fun mapped(state: Bridge.AdapterState?): BridgeEvent.ProjectedList {
            val ev = Bridge.ProjectedEvent.newBuilder().setList(
                Bridge.ProjectedList.newBuilder().apply { if (state != null) setAdapterState(state) },
            ).build()
            return ProtoMapping.projectedEvent(ev, "tA") as BridgeEvent.ProjectedList
        }

        assertEquals("ok", mapped(Bridge.AdapterState.ADAPTER_STATE_OK).adapterState)
        assertEquals("not_reported", mapped(Bridge.AdapterState.ADAPTER_STATE_NOT_REPORTED).adapterState)
        assertEquals("unavailable", mapped(Bridge.AdapterState.ADAPTER_STATE_UNAVAILABLE).adapterState)
        // 缺省（这种 agent 没有适配器；旧 bridge 也不带）与认不出的值归空
        assertNull(mapped(null).adapterState)
        assertNull(mapped(Bridge.AdapterState.ADAPTER_STATE_UNSPECIFIED).adapterState)
    }
}
