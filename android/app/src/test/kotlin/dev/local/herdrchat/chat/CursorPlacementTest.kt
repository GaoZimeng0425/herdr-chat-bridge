package dev.local.herdrchat.chat

import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 光标落在哪（message-model 04）：完全照投影层给的锚定，手机只把目标编号对应到屏幕上的渲染项——
 * 锚定已落盘条目贴在它的末段正文、锚定进行中的块贴在那块、单独一行、不画；目标不在屏幕上时不画。
 */
class CursorPlacementTest {

    private fun user(id: String) = DisplayBlock.User(UiMessage(id, "user", "", listOf(Part.Text("问"))))
    private val tools = DisplayBlock.Tools(key = "tools:x", tools = listOf(Part.Tool("x", "Bash", "ls", ToolResult(ok = true))))

    private fun live(id: String, kind: LiveBlockKind, text: String = "字") = LiveBlock(id, kind, text)

    @Test
    fun `光标完全照投影层锚定 同一条目多段正文贴末段`() {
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
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.LiveBlock("b1")), multi, listOf(live("b1", LiveBlockKind.TEXT))),
        )
        assertEquals(
            CursorAt.Alone,
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.Standalone), multi, emptyList()),
        )
        assertEquals(
            CursorAt.None,
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.None), multi, listOf(live("b1", LiveBlockKind.TEXT))),
        )
        assertEquals(
            CursorAt.None,
            projectedCursorAt(ProjectedCursor(false, ProjectedCursor.Anchor.LiveBlock("b1")), multi, listOf(live("b1", LiveBlockKind.TEXT))),
        )
        // 目标不在屏幕上时安全退回 None
        assertEquals(
            CursorAt.None,
            projectedCursorAt(ProjectedCursor(true, ProjectedCursor.Anchor.Entry("missing")), multi, emptyList()),
        )
    }
}
