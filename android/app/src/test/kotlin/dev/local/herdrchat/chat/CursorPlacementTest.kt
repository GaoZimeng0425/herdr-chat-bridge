package dev.local.herdrchat.chat

import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 光标落在哪（mods-live-channel 07，用户 2026-12-02 定「贴正文末尾」）：回复进行中，列表末项是 AI 正文（进行中的、
 * 或这一轮刚落盘的）→ 贴在它最后一个字后面；末项是你的话（Claude 还没出字）→ 在 AI 的位置单独一行；
 * 末项是工具卡、思考块 → 不画（它们自带微光）；不在回复 → 不画。
 */
class CursorPlacementTest {

    private fun user(id: String) = DisplayBlock.User(UiMessage(id, "user", "", listOf(Part.Text("问"))))
    private fun rich(key: String) = DisplayBlock.Rich(key = key, messageId = key, text = "答")
    private val tools = DisplayBlock.Tools(key = "tools:x", tools = listOf(Part.Tool("x", "Bash", "ls", ToolResult(ok = true))))
    private val thinking = DisplayBlock.Reasoning(key = "r", messageId = "m", text = "")

    private fun live(id: String, kind: BlockKind, text: String = "字") = LiveBlock(id, kind, text)

    @Test
    fun `不在回复 不画`() {
        assertEquals(CursorAt.None, cursorPlacement(replying = false, blocks = listOf(rich("a1")), live = emptyList()))
        assertEquals(
            CursorAt.None,
            cursorPlacement(replying = false, blocks = emptyList(), live = listOf(live("b1", BlockKind.TEXT))),
        )
    }

    @Test
    fun `末项是进行中的正文 贴在它后面`() {
        assertEquals(
            CursorAt.LiveText("b2"),
            cursorPlacement(true, listOf(user("u1")), listOf(live("b1", BlockKind.USER_INPUT), live("b2", BlockKind.TEXT))),
        )
    }

    @Test
    fun `末项是刚落盘的 AI 正文 贴在它后面`() {
        assertEquals(CursorAt.Message("a1"), cursorPlacement(true, listOf(user("u1"), rich("a1")), emptyList()))
    }

    @Test
    fun `末项是你的话 单独一行`() {
        assertEquals(CursorAt.Alone, cursorPlacement(true, listOf(rich("a0"), user("u1")), emptyList()))
        assertEquals(CursorAt.Alone, cursorPlacement(true, listOf(rich("a0")), listOf(live("b1", BlockKind.USER_INPUT))))
        assertEquals(CursorAt.Alone, cursorPlacement(true, emptyList(), emptyList()))
    }

    @Test
    fun `末项是工具卡或思考块 不画`() {
        assertEquals(CursorAt.None, cursorPlacement(true, listOf(user("u1"), tools), emptyList()))
        assertEquals(CursorAt.None, cursorPlacement(true, listOf(user("u1"), thinking), emptyList()))
        assertEquals(CursorAt.None, cursorPlacement(true, listOf(rich("a1")), listOf(live("b1", BlockKind.THINKING, ""))))
    }

    @Test
    fun `新消息模型下光标完全照投影层锚定 同一条目多段正文贴末段`() {
        val multi = listOf(
            DisplayBlock.Rich(key = "a1:0", messageId = "a1", text = "前段"),
            tools,
            DisplayBlock.Rich(key = "a1:2", messageId = "a1", text = "后段"),
            user("u2"),
        )
        // 即使列表末尾是 user，锚定在 a1 仍贴在 a1 末段正文（不自行猜末尾）
        assertEquals(
            CursorAt.Message("a1:2"),
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.Entry("a1")), multi, emptyList()),
        )
        assertEquals(
            CursorAt.LiveText("b1"),
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.LiveBlock("b1")), multi, listOf(live("b1", BlockKind.TEXT))),
        )
        assertEquals(
            CursorAt.Alone,
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.Standalone), multi, emptyList()),
        )
        assertEquals(
            CursorAt.None,
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.None), multi, listOf(live("b1", BlockKind.TEXT))),
        )
        assertEquals(
            CursorAt.None,
            projectedCursorAt(ProjectedCursor(false, ProjectedCursor.Anchor.LiveBlock("b1")), multi, listOf(live("b1", BlockKind.TEXT))),
        )
        // 目标不在屏幕上时安全退回 None
        assertEquals(
            CursorAt.None,
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.Entry("missing")), multi, emptyList()),
        )
    }
}
