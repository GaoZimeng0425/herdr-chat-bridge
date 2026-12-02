package dev.local.herdrchat.ui.chat

import dev.local.herdrchat.chat.DisplayBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 顶部自动加载更早与跨页合并锚点补偿的纯逻辑测试。 */
class HistoryPagerTest {

    private fun user(id: String) = DisplayBlock.User(UiMessage(id = id, role = "user", ts = "", parts = listOf(Part.Text(id))))
    private fun tool(id: String) = Part.Tool(toolUseId = id, name = "Read", summary = id, result = null)
    private fun tools(vararg ids: String, lastMsg: String = ids.last()) =
        DisplayBlock.Tools(key = "tools:" + ids.joinToString(","), tools = ids.map(::tool), lastMessageId = lastMsg)

    private fun reasoning(firstMsg: String, lastMsg: String = firstMsg, seg: Int = 0) =
        DisplayBlock.Reasoning(key = "reasoning:$firstMsg:$seg", messageId = firstMsg, text = "t", lastMessageId = lastMsg)

    @Test
    fun `滚到顶部阈值内且有更早且未尝试过当前游标时触发加载`() {
        assertTrue(
            shouldAutoLoadEarlier(
                AutoLoadInput(
                    moreHistory = true,
                    loadingEarlier = false,
                    totalItems = 30,
                    firstVisibleIndex = 2,
                    pageToken = "c1",
                    lastAttemptedToken = null,
                ),
            ),
        )
        assertTrue(
            shouldAutoLoadEarlier(
                AutoLoadInput(
                    moreHistory = true,
                    loadingEarlier = false,
                    totalItems = 30,
                    firstVisibleIndex = 0,
                    pageToken = "c2",
                    lastAttemptedToken = "c1",
                ),
            ),
        )
    }

    @Test
    fun `没有更早或在途或远离顶部或同游标失败未复位时不触发`() {
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(false, false, 30, 0, "c1", null)))
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, true, 30, 0, "c1", null)))
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, false, 0, 0, "c1", null)))
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, false, 30, 3, "c1", null)))
        // 同一个游标已经尝试过（如网络失败）时不死循环重发
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, false, 30, 0, "c1", "c1")))
    }

    @Test
    fun `普通头部前插原锚点 key 仍存在 交由 Compose 原生追踪不额外干预`() {
        val prev = listOf(user("m10"), user("m11"), user("m12"))
        val next = listOf(user("m1"), user("m2")) + prev
        assertNull(findPrependRecovery(prev, next, firstVisibleIndex = 0, firstVisibleOffset = 16))
    }

    @Test
    fun `尾部追加或列表未前插时不触发锚点补偿`() {
        val prev = listOf(user("m1"), user("m2"))
        val appended = prev + user("m3")
        assertNull(findPrependRecovery(prev, appended, firstVisibleIndex = 0, firstVisibleOffset = 0))
        assertNull(findPrependRecovery(prev, prev, firstVisibleIndex = 0, firstVisibleOffset = 0))
    }

    @Test
    fun `跨页合并工具组导致旧首块 key 消失时 精准找回合并后的新块下标`() {
        val prev = listOf(tools("t10", "t11"), user("m12"))
        val next = listOf(user("m1"), tools("t8", "t9", "t10", "t11"), user("m12"))
        val recovery = findPrependRecovery(prev, next, firstVisibleIndex = 0, firstVisibleOffset = 12)
        assertEquals(PrependAnchorRecovery(index = 1, scrollOffset = 12), recovery)
    }

    @Test
    fun `旧页仅有单个工具块且与前插页合并时 依然精准找回合并块下标不跳顶`() {
        // 整页只有 1 个 Tools 块，前插后旧 key 彻底消失且没有其余旧块可做尾段匹配
        val prev = listOf(tools("t10", "t11"))
        val next = listOf(user("m1"), user("m2"), tools("t8", "t9", "t10", "t11"))
        val recovery = findPrependRecovery(prev, next, firstVisibleIndex = 0, firstVisibleOffset = 14)
        assertEquals(PrependAnchorRecovery(index = 2, scrollOffset = 14), recovery)
    }

    @Test
    fun `跨页合并思考块导致旧首块 key 消失时 精准找回合并后的新块下标`() {
        val prev = listOf(reasoning(firstMsg = "m10", lastMsg = "m10"), user("m11"))
        val next = listOf(user("m1"), reasoning(firstMsg = "m9", lastMsg = "m10"), user("m11"))
        val recovery = findPrependRecovery(prev, next, firstVisibleIndex = 0, firstVisibleOffset = 8)
        assertEquals(PrependAnchorRecovery(index = 1, scrollOffset = 8), recovery)
    }

    @Test
    fun `旧首块被过滤消失时 回退到下一个仍存在的可见块`() {
        val prev = listOf(tools("t10"), user("m11"), user("m12"))
        val next = listOf(user("m1"), user("m2"), user("m11"), user("m12"))
        val recovery = findPrependRecovery(prev, next, firstVisibleIndex = 0, firstVisibleOffset = 20)
        assertEquals(PrependAnchorRecovery(index = 2, scrollOffset = 0), recovery)
    }
}
