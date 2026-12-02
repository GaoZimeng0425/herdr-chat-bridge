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
}
