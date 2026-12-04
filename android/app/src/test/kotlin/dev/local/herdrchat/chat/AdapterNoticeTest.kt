package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * 会话页空列表时中间那一句（agent-adapters 01 / 02）：哪种情况出、按谁出。这里只钉「出不出、是不是同一句」，
 * 不钉具体文字（样式 / 文案不配测试，用户 2026-12-04 规定）。
 */
class AdapterNoticeTest {

    @Test
    fun `没有适配器 或有适配器但这条会话没接上 都有一句占位`() {
        // 2026-12-04 真机反馈：opencode 正在干活，空列表却被说成「空会话」
        for (state in listOf(null, "not_reported", "unavailable")) {
            for (app in listOf("omp", "opencode")) {
                assertNotNull(adapterNotice(app = app, adapterState = state))
            }
        }
    }

    @Test
    fun `内容有人提供 认不出种类 或是 Claude Code 都不出这一句`() {
        assertNull(adapterNotice(app = "opencode", adapterState = "ok"))
        assertNull(adapterNotice(app = "omp", adapterState = "ok"))
        assertNull(adapterNotice(app = "", adapterState = null))
        assertNull(adapterNotice(app = null, adapterState = null))
        // Claude Code 的内容不靠适配器状态：旧 bridge 不带这个字段（= 缺省），不能把它说成没接入
        assertNull(adapterNotice(app = "claude-code", adapterState = null))
    }

    @Test
    fun `没接上时要说的事按 agent 种类分 与还没接入不是同一句`() {
        val omp = adapterNotice(app = "omp", adapterState = "not_reported")
        val opencode = adapterNotice(app = "opencode", adapterState = "not_reported")
        assertNotEquals(omp, opencode)
        assertNotEquals(omp, adapterNotice(app = "omp", adapterState = null))
        // 同一种 agent：没报到与不可用要做的事一样
        assertEquals(opencode, adapterNotice(app = "opencode", adapterState = "unavailable"))
    }
}
